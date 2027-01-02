//! `os.Pty`: a program that runs with a pseudo terminal as its stdin, stdout and stderr (`Cmd.start_pty`).
//! `docs/decisions/project_os_pty.md`.
//!
//! The terminal is created and the program started here, because `std.process.spawn` has no way to make the child a
//! session leader with the terminal as its controlling terminal. The reads and writes are made here too, and `os.cy`
//! waits for the terminal in a fiber with `@fd_wait` on the master.

const std = @import("std");
const builtin = @import("builtin");
const stdx = @import("stdx");
const C = @import("../capi.zig");
const os = @import("os.zig");

const is_wasm = builtin.target.cpu.arch.isWasm();
/// Only these systems have the POSIX terminal here. Windows has ConPTY (`os_pty_windows.zig`).
const posix_pty = builtin.os.tag == .linux or builtin.os.tag.isDarwin();
const is_windows = builtin.os.tag == .windows;
const win = if (is_windows) @import("os_pty_windows.zig") else struct {};
const gpa = std.heap.c_allocator;
const posix = std.posix;

/// One read returns at most this many bytes.
const read_chunk = 64 * 1024;

const Pty = struct {
    master: posix.fd_t,
    pid: posix.pid_t,
    /// The code of the program once it was reaped: its exit code, or 128 plus the number of the signal that stopped it.
    /// The pid is not signalled after that, since it may name another process by then.
    code: ?i64 = null,
    /// When the time limit of `Cmd.timeout` passes. The next read, write or wait then stops the program.
    deadline: ?std.Io.Clock.Timestamp = null,
    /// The time limit passed and the program was stopped. The reads, writes and waits return `timed_out` from then on.
    timed_out: bool = false,
    /// A read found the end of the output.
    eof: bool = false,
    /// Another waiter of this process reaped the program (`ECHILD`: a `SIGCHLD` that is ignored, a `wait(-1)` of the
    /// host). Its code is unknown, and its pid is not signalled.
    lost: bool = false,
    /// What was read from the terminal while a write waited for room, which the next reads return first. A terminal
    /// that is not read fills up with the echo and the output of the program, and then takes no more input.
    pending: std.ArrayList(u8) = .empty,
    /// Where the bytes of `pending` that were not read yet start.
    pending_head: usize = 0,
    vm: ?*C.VM = null,
    cleanup_id: u64 = 0,

    /// Stops the program when it still runs and frees the terminal. Closing the master first hangs the terminal up, so
    /// the other process groups of the session get `SIGHUP`. The group of the program then gets `SIGKILL`, and the
    /// program is reaped.
    fn destroy(p: *Pty) void {
        if (comptime posix_pty) {
            _ = std.c.close(p.master);
            stopProgram(p);
            if (p.running()) {
                var status: c_int = 0;
                while (std.c.waitpid(p.pid, &status, 0) < 0 and std.c._errno().* == @intFromEnum(posix.E.INTR)) {}
            }
        }
        p.pending.deinit(gpa);
        gpa.destroy(p);
    }

    /// Whether the program may still run, so that its pid may be signalled.
    fn running(p: *const Pty) bool {
        return p.code == null and !p.lost;
    }
};

/// Whether the time limit passed. When it did, the program is stopped.
fn overTime(p: *Pty) bool {
    if (p.timed_out) return true;
    const deadline = p.deadline orelse return false;
    if (std.Io.Clock.Timestamp.now(stdx.io(), .awake).compare(.lt, deadline)) return false;
    // A program that ended, with its output, before its time stays ended: waiting again returns its code, and a read
    // the end. Output that a process it left behind still writes stays under the limit.
    if (!p.running() and p.eof) return false;
    p.timed_out = true;
    stopProgram(p);
    return true;
}

/// Stops the process group of the program while the program was not reaped. An unreaped child keeps its pid and
/// the id of its group, even when it ended, so neither can name another process. The look (`WNOWAIT`) does not reap,
/// so the processes that an ended program left in its group are stopped too, and the code is taken later. A program
/// that another waiter of this process reaped (`ECHILD`) is not signalled.
fn stopProgram(p: *Pty) void {
    if (!p.running()) return;
    var info: std.c.siginfo_t = std.mem.zeroes(std.c.siginfo_t);
    while (true) {
        if (waitid(p_pid, @intCast(p.pid), &info, w_exited | std.c.W.NOHANG | w_nowait) == 0) break;
        const e = errno();
        if (e == @intFromEnum(posix.E.INTR)) continue;
        if (e == @intFromEnum(posix.E.CHILD)) {
            p.lost = true;
            return;
        }
        break;
    }
    killGroup(p.pid);
}

/// `waitid`, which `std.c` does not declare, and its constants (the same `P_PID` and `WEXITED` on Linux and macOS).
extern "c" fn waitid(idtype: c_uint, id: c_uint, info: *std.c.siginfo_t, options: c_int) c_int;
const p_pid: c_uint = 1;
const w_exited: c_int = 4;
const w_nowait: c_int = if (builtin.os.tag == .linux) 0x01000000 else 0x20;

/// `SIGKILL` to the process group of the program, which is its own (`setsid`), and to the program itself in case it
/// has not called `setsid` yet.
fn killGroup(pid: posix.pid_t) void {
    _ = std.c.kill(-pid, .KILL);
    _ = std.c.kill(pid, .KILL);
}

var table: std.AutoHashMapUnmanaged(usize, *Pty) = .empty;
var next_id: usize = 1;
var table_lock: std.Io.Mutex = .init;

fn get(id: usize) ?*Pty {
    const io = stdx.io();
    table_lock.lockUncancelable(io);
    defer table_lock.unlock(io);
    return table.get(id);
}

fn take(id: usize) ?*Pty {
    const io = stdx.io();
    table_lock.lockUncancelable(io);
    defer table_lock.unlock(io);
    const entry = table.fetchRemove(id) orelse return null;
    return entry.value;
}

/// The cleanup of a `Pty` that went away without its `@deinit` (a panic, an interrupt, the end of the VM).
fn cleanup(ctx: ?*anyopaque) callconv(.c) void {
    const p = take(@intFromPtr(ctx)) orelse return;
    p.destroy();
}

/// The requests of `ioctl`. Zig's `std.c.T` of macOS has only `IOCGWINSZ`.
const tiocswinsz: c_ulong = if (builtin.os.tag == .linux) std.os.linux.T.IOCSWINSZ else 0x80087467;
const tiocsctty: c_ulong = if (builtin.os.tag == .linux) std.os.linux.T.IOCSCTTY else 0x20007461;

extern "c" fn fork() c_int;
extern "c" fn ioctl(fd: posix.fd_t, request: c_ulong, ...) c_int;
extern "c" fn grantpt(fd: posix.fd_t) c_int;
extern "c" fn unlockpt(fd: posix.fd_t) c_int;
extern "c" fn ptsname_r(fd: posix.fd_t, buf: [*]u8, len: usize) c_int;

fn failWith(fail: *os.CmdFail, f: os.CmdFail) error{Fail} {
    fail.* = f;
    return error.Fail;
}

fn errno() c_int {
    return std.c._errno().*;
}

fn ret(t: *C.Thread, out: []const u8, code: i64, fail: os.CmdFail) void {
    const r = C.thread_ret(t, os.CmdRaw);
    r.* = .{ .out = C.str_init(t, out), .err = C.str_init(t, ""), .code = code, .fail = @intFromEnum(fail) };
}

/// The `CmdFail` of an errno that starting the program gave.
fn failOfErrno(e: c_int) os.CmdFail {
    const E = posix.E;
    return switch (@as(E, @enumFromInt(e))) {
        .NOENT => .not_found,
        .ACCES, .PERM => .permission_denied,
        .NOTDIR => .not_a_directory,
        .ISDIR => .is_a_directory,
        .MFILE, .NFILE => .too_many_open_files,
        .NOMEM, .AGAIN => .out_of_memory,
        .INVAL, .NOEXEC, .NAMETOOLONG, .@"2BIG" => .invalid_argument,
        else => .unknown,
    };
}

/// `fn _pty_start(args [&]str, dir str, envs [&]str, opts [&]int) -> CmdRaw`: starts `args` with a new terminal in the
/// directory `dir` (empty for this one), with the name and value pairs of `envs` on top of the environment of this
/// process. `opts` are the columns, the rows and the time limit in ms (0 for none). `code` is the id of the `Pty`.
pub fn ptyStart(t: *C.Thread) anyerror!C.Ret {
    const StrSpan = extern struct { ptr: [*]const C.str, len: u64 };
    const IntSpan = extern struct { ptr: [*]const i64, len: u64 };
    const args_span = C.thread_param(t, StrSpan);
    const dir_s = C.thread_param(t, C.str);
    const envs_span = C.thread_param(t, StrSpan);
    const size_span = C.thread_param(t, IntSpan);
    if (comptime !posix_pty and !is_windows) {
        ret(t, "", 0, .unsupported);
        return C.RetOk;
    }
    const args = args_span.ptr[0..@intCast(args_span.len)];
    const envs = envs_span.ptr[0..@intCast(envs_span.len)];
    const size = size_span.ptr[0..@intCast(size_span.len)];

    var arena_state: std.heap.ArenaAllocator = .init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();

    var fail: os.CmdFail = .none;
    const started = if (comptime is_windows)
        win.start(t, arena, args, C.str_bytes(dir_s), envs, size, &fail)
    else
        start(t, arena, args, C.str_bytes(dir_s), envs, size, &fail);
    const id = started catch |err| b: {
        if (err == error.OutOfMemory) return err;
        if (fail == .none) fail = os.cmdFail(err);
        break :b 0;
    };
    ret(t, "", @intCast(id), fail);
    return C.RetOk;
}

fn start(t: *C.Thread, arena: std.mem.Allocator, args: []const C.str, dir: []const u8, envs: []const C.str,
    size: []const i64, fail: *os.CmdFail) !usize
{
    const io = stdx.io();
    if (args.len == 0 or envs.len % 2 != 0 or size.len != 3) return failWith(fail, .invalid_argument);
    const cols = size[0];
    const rows = size[1];
    const limit_ms = size[2];
    if (cols < 1 or cols > 65535 or rows < 1 or rows > 65535 or limit_ms < 0) return failWith(fail, .invalid_argument);
    if (std.mem.indexOfScalar(u8, dir, 0) != null) return failWith(fail, .invalid_argument);

    // Everything that the child needs is made before the fork: it may call only async-signal-safe functions.
    const argv = try arena.allocSentinel(?[*:0]const u8, args.len, null);
    for (args, 0..) |arg_s, i| {
        const arg = C.str_bytes(arg_s);
        if (std.mem.indexOfScalar(u8, arg, 0) != null or (i == 0 and arg.len == 0)) return failWith(fail, .invalid_argument);
        argv[i] = try arena.dupeSentinel(u8, arg, 0);
    }
    const name = C.str_bytes(args[0]);

    var env = try os.currentEnvMap(arena);
    var sets_term = false;
    var i: usize = 0;
    while (i < envs.len) : (i += 2) {
        const key = C.str_bytes(envs[i]);
        if (!std.process.Environ.Map.validateKeyForPut(key)) return failWith(fail, .invalid_argument);
        const value = C.str_bytes(envs[i + 1]);
        if (std.mem.indexOfScalar(u8, value, 0) != null) return failWith(fail, .invalid_argument);
        try env.put(key, value);
        if (std.mem.eql(u8, key, "TERM")) sets_term = true;
    }
    // The terminal of the program is this one, not that of this process.
    if (!sets_term) try env.put("TERM", "xterm-256color");

    // The program is looked up in `PATH` of this process as it is now, as `os.cmd` does.
    const exe: [:0]const u8 = if (os.searchesPath(name)) b: {
        const prog_env = try os.ProgramEnv.get(arena, null);
        switch (try os.findProgram(arena, io, name, prog_env.path, prog_env.pathext, dir)) {
            .found => |path| break :b try arena.dupeSentinel(u8, path, 0),
            .not_found => return failWith(fail, .not_found),
            .denied => return failWith(fail, .permission_denied),
        }
    } else try arena.dupeSentinel(u8, name, 0);
    const envp = (try env.createPosixBlock(arena, .{})).slice;
    const dir_z: ?[:0]const u8 = if (dir.len > 0) try arena.dupeSentinel(u8, dir, 0) else null;

    // The terminal. Both ends are opened here with `O_CLOEXEC`, so that no other program that this process starts
    // meanwhile keeps one. The child gets the slave as 0, 1 and 2, which `dup2` leaves open across `execve`.
    const master = std.c.open("/dev/ptmx", .{ .ACCMODE = .RDWR, .NOCTTY = true, .CLOEXEC = true });
    if (master < 0) return failWith(fail, failOfErrno(errno()));
    var master_owned = true;
    defer if (master_owned) {
        _ = std.c.close(master);
    };
    if (grantpt(master) != 0 or unlockpt(master) != 0) return failWith(fail, failOfErrno(errno()));
    var name_buf: [128]u8 = undefined;
    if (ptsname_r(master, &name_buf, name_buf.len) != 0) return failWith(fail, .unknown);
    const slave_name: [*:0]const u8 = @ptrCast(&name_buf);
    var slave = std.c.open(slave_name, .{ .ACCMODE = .RDWR, .NOCTTY = true, .CLOEXEC = true });
    if (slave < 0) return failWith(fail, failOfErrno(errno()));
    defer _ = std.c.close(slave);
    var ws: posix.winsize = .{ .row = @intCast(rows), .col = @intCast(cols), .xpixel = 0, .ypixel = 0 };
    if (ioctl(slave, tiocswinsz, &ws) != 0) return failWith(fail, failOfErrno(errno()));

    // The child reports a failure before `execve` as its errno on this pipe. A successful `execve` closes it.
    var err_pipe: [2]posix.fd_t = undefined;
    if (builtin.os.tag == .linux) {
        if (std.c.pipe2(&err_pipe, .{ .CLOEXEC = true }) != 0) return failWith(fail, failOfErrno(errno()));
    } else {
        // macOS has no `pipe2`. A program that another thread starts between the two calls can keep the write end,
        // as with Zig's own `spawn` there.
        if (std.c.pipe(&err_pipe) != 0) return failWith(fail, failOfErrno(errno()));
        for (err_pipe) |fd| _ = std.c.fcntl(fd, posix.F.SETFD, @as(c_int, posix.FD_CLOEXEC));
    }
    defer _ = std.c.close(err_pipe[0]);
    var err_w = err_pipe[1];
    var err_w_open = true;
    defer if (err_w_open) {
        _ = std.c.close(err_w);
    };
    // The child puts the slave at 0, 1 and 2. A host that closed those descriptors can get them for the slave or the
    // write end, which `dup2` would then leave with `O_CLOEXEC` or overwrite. Both move to 3 or above.
    if (!moveAboveStdio(&slave) or !moveAboveStdio(&err_w)) return failWith(fail, failOfErrno(errno()));

    // An ignored `SIGPIPE` would stay ignored in the program.
    os.cmdLetStagesGetSigpipe();

    const pid = fork();
    if (pid < 0) return failWith(fail, failOfErrno(errno()));
    if (pid == 0) childExec(slave, err_w, dir_z, exe, argv, envp);
    // Only the child keeps the write end, so the read below ends at its `execve` or its report.
    err_w_open = false;
    _ = std.c.close(err_w);

    var child_errno: c_int = 0;
    const n = while (true) {
        const r = std.c.read(err_pipe[0], @ptrCast(&child_errno), @sizeOf(c_int));
        if (r < 0 and errno() == @intFromEnum(posix.E.INTR)) continue;
        break r;
    };
    if (n > 0) {
        var status: c_int = 0;
        while (std.c.waitpid(pid, &status, 0) < 0 and errno() == @intFromEnum(posix.E.INTR)) {}
        return failWith(fail, failOfErrno(child_errno));
    }

    // The master is non-blocking: a read or write that would wait returns, and the caller waits in parts between which
    // the VM can be stopped, or only its fiber waits.
    const flags = std.c.fcntl(master, posix.F.GETFL);
    _ = std.c.fcntl(master, posix.F.SETFL, flags | @as(c_int, @bitCast(@as(u32, @bitCast(posix.O{ .NONBLOCK = true })))));

    const p = gpa.create(Pty) catch {
        killGroup(pid);
        var status: c_int = 0;
        while (std.c.waitpid(pid, &status, 0) < 0 and errno() == @intFromEnum(posix.E.INTR)) {}
        return error.OutOfMemory;
    };
    master_owned = false;
    p.* = .{
        .master = master,
        .pid = pid,
        .deadline = if (limit_ms > 0) std.Io.Clock.Timestamp.now(io, .awake).addDuration(.{ .raw = .fromMilliseconds(limit_ms), .clock = .awake }) else null,
    };

    table_lock.lockUncancelable(io);
    defer table_lock.unlock(io);
    const id = next_id;
    table.put(gpa, id, p) catch {
        p.destroy();
        return error.OutOfMemory;
    };
    next_id += 1;
    p.vm = C.thread_vm(t);
    p.cleanup_id = C.thread_add_cleanup(t, cleanup, @ptrFromInt(id));
    if (p.cleanup_id == 0) {
        _ = table.remove(id);
        p.destroy();
        return error.OutOfMemory;
    }
    return id;
}

/// Moves `fd.*` to a descriptor of 3 or above with `O_CLOEXEC` when it is 0, 1 or 2. Returns false when the copy
/// fails, and `fd.*` is then unchanged.
fn moveAboveStdio(fd: *posix.fd_t) bool {
    if (fd.* > 2) return true;
    const moved = std.c.fcntl(fd.*, posix.F.DUPFD_CLOEXEC, @as(c_int, 3));
    if (moved < 0) return false;
    _ = std.c.close(fd.*);
    fd.* = moved;
    return true;
}

/// The child after the fork. Only async-signal-safe calls.
fn childExec(slave: posix.fd_t, err_fd: posix.fd_t, dir: ?[:0]const u8, exe: [:0]const u8,
    argv: [:null]const ?[*:0]const u8, envp: [:null]const ?[*:0]const u8) noreturn
{
    // A signal that this process ignores would stay ignored in the program (a job in the background of a shell
    // ignores `SIGINT`, `nohup` ignores `SIGHUP`), and Ctrl-C at the terminal would do nothing. Every signal goes back
    // to its default action, with all of them blocked meanwhile so that no handler of this process runs here. Then
    // nothing stays blocked.
    var all = posix.sigfillset();
    var old: posix.sigset_t = undefined;
    _ = std.c.pthread_sigmask(posix.SIG.SETMASK, &all, &old);
    const dfl: std.c.Sigaction = .{ .handler = .{ .handler = posix.SIG.DFL }, .mask = posix.sigemptyset(), .flags = 0 };
    var sig: u32 = 1;
    // Up to the realtime signals of Linux. A number that is not a signal (32 and 33 with glibc) fails, which is fine.
    while (sig < posix.NSIG) : (sig += 1) {
        if (sig == @intFromEnum(posix.SIG.KILL) or sig == @intFromEnum(posix.SIG.STOP)) continue;
        _ = std.c.sigaction(@enumFromInt(sig), &dfl, null);
    }
    var empty = posix.sigemptyset();
    _ = std.c.pthread_sigmask(posix.SIG.SETMASK, &empty, &old);
    if (std.c.setsid() < 0) childFail(err_fd);
    if (ioctl(slave, tiocsctty, @as(c_int, 0)) != 0) childFail(err_fd);
    for ([_]posix.fd_t{ 0, 1, 2 }) |fd| {
        if (std.c.dup2(slave, fd) < 0) childFail(err_fd);
    }
    if (dir) |d| {
        if (std.c.chdir(d) != 0) childFail(err_fd);
    }
    _ = std.c.execve(exe.ptr, argv.ptr, envp.ptr);
    childFail(err_fd);
}

fn childFail(err_fd: posix.fd_t) noreturn {
    const e: c_int = errno();
    _ = std.c.write(err_fd, @ptrCast(&e), @sizeOf(c_int));
    std.c._exit(127);
}

fn ptyOf(id_n: i64) ?*Pty {
    const id = std.math.cast(usize, id_n) orelse return null;
    return get(id);
}

/// Waits up to `ms` for `events` on `fd`. Returns whether it became ready.
fn waitFd(fd: posix.fd_t, events: i16, ms: i64) bool {
    if (ms <= 0) return false;
    var p = [_]std.c.pollfd{.{ .fd = fd, .events = events, .revents = 0 }};
    const n = std.c.poll(&p, 1, @intCast(ms));
    return n > 0;
}

/// `fn _pty_read(id int, ms int) -> CmdRaw`: what the program wrote, up to 64 KiB. When nothing is there, waits up to
/// `ms` (at most 100, so that the caller looks at the stop request of the VM). `code` is 1 with the bytes in `out`,
/// which are empty when nothing came, and 0 at the end of the output.
pub fn ptyRead(t: *C.Thread) anyerror!C.Ret {
    const id = C.thread_int(t);
    const ms = std.math.clamp(C.thread_int(t), 0, 100);
    if (comptime is_windows) {
        win.read(t, id, ms);
        return C.RetOk;
    }
    if (comptime !posix_pty) {
        ret(t, "", 0, .unsupported);
        return C.RetOk;
    }
    const p = ptyOf(id) orelse {
        ret(t, "", 0, .invalid_argument);
        return C.RetOk;
    };
    if (overTime(p)) {
        ret(t, "", 0, .timed_out);
        return C.RetOk;
    }
    if (p.pending_head < p.pending.items.len) {
        const rest = p.pending.items[p.pending_head..];
        const n = @min(rest.len, read_chunk);
        ret(t, rest[0..n], 1, .none);
        p.pending_head += n;
        if (p.pending_head == p.pending.items.len) {
            p.pending.clearRetainingCapacity();
            p.pending_head = 0;
        }
        return C.RetOk;
    }
    var buf: [read_chunk]u8 = undefined;
    var waited = false;
    while (true) {
        const n = std.c.read(p.master, &buf, buf.len);
        if (n > 0) {
            ret(t, buf[0..@intCast(n)], 1, .none);
            return C.RetOk;
        }
        if (n == 0) {
            p.eof = true;
            ret(t, "", 0, .none);
            return C.RetOk;
        }
        const e: posix.E = @enumFromInt(errno());
        switch (e) {
            .INTR => continue,
            // Linux: every slave descriptor was closed.
            .IO => {
                p.eof = true;
                ret(t, "", 0, .none);
                return C.RetOk;
            },
            .AGAIN => {
                if (waited or !waitFd(p.master, std.c.POLL.IN, ms)) {
                    ret(t, "", 1, .none);
                    return C.RetOk;
                }
                waited = true;
            },
            else => {
                ret(t, "", 0, .unknown);
                return C.RetOk;
            },
        }
    }
}

/// `fn _pty_write(id int, text str, ms int) -> CmdRaw`: writes what it can of `text` now, waiting up to `ms` (at most
/// 100) for room when there is none. `code` is the number of bytes written. `fail` is `broken_pipe` when the terminal
/// was hung up.
pub fn ptyWrite(t: *C.Thread) anyerror!C.Ret {
    const id = C.thread_int(t);
    const text = C.str_bytes(C.thread_param(t, C.str));
    const ms = std.math.clamp(C.thread_int(t), 0, 100);
    if (comptime is_windows) {
        win.write(t, id, text);
        return C.RetOk;
    }
    if (comptime !posix_pty) {
        ret(t, "", 0, .unsupported);
        return C.RetOk;
    }
    const p = ptyOf(id) orelse {
        ret(t, "", 0, .invalid_argument);
        return C.RetOk;
    };
    if (overTime(p)) {
        ret(t, "", 0, .timed_out);
        return C.RetOk;
    }
    // Once a read found the end of the output, no process has the terminal to read the input. Linux would still
    // take a write then, and macOS fails it.
    if (p.eof) {
        ret(t, "", 0, .broken_pipe);
        return C.RetOk;
    }
    if (text.len == 0) {
        ret(t, "", 0, .none);
        return C.RetOk;
    }
    var waited = false;
    while (true) {
        const n = std.c.write(p.master, text.ptr, text.len);
        if (n >= 0) {
            ret(t, "", @intCast(n), .none);
            return C.RetOk;
        }
        const e: posix.E = @enumFromInt(errno());
        switch (e) {
            .INTR => continue,
            .IO, .PIPE => {
                ret(t, "", 0, .broken_pipe);
                return C.RetOk;
            },
            .AGAIN => {
                // The terminal may be full of output that nobody reads. It is kept for the reads, so that the program
                // can go on and take the input.
                const drained = drain(p);
                if (drained != .none) {
                    ret(t, "", 0, drained);
                    return C.RetOk;
                }
                if (waited or !waitFd(p.master, std.c.POLL.OUT | std.c.POLL.IN, ms)) {
                    ret(t, "", 0, .none);
                    return C.RetOk;
                }
                waited = true;
            },
            else => {
                ret(t, "", 0, .unknown);
                return C.RetOk;
            },
        }
    }
}

/// Reads what is there into `pending`, without waiting. Returns `too_big` when `pending` is full at 10 MiB, before
/// anything is lost: only what fits is read.
fn drain(p: *Pty) os.CmdFail {
    // The bytes that were read go, so that the list holds no more than the cap.
    if (p.pending_head > 0) {
        const rest = p.pending.items[p.pending_head..];
        std.mem.copyForwards(u8, p.pending.items[0..rest.len], rest);
        p.pending.shrinkRetainingCapacity(rest.len);
        p.pending_head = 0;
    }
    var buf: [read_chunk]u8 = undefined;
    while (true) {
        const held = p.pending.items.len - p.pending_head;
        if (held >= pending_max) return .too_big;
        const room = @min(buf.len, pending_max - held);
        const n = std.c.read(p.master, &buf, room);
        if (n <= 0) {
            if (n < 0 and errno() == @intFromEnum(posix.E.INTR)) continue;
            return .none;
        }
        p.pending.appendSlice(gpa, buf[0..@intCast(n)]) catch return .out_of_memory;
    }
}

/// `pending` holds at most this much, as `read_all` returns at most this much.
const pending_max = 10 * 1024 * 1024;

/// Mirrored by `Pty` in `os.cy`.
const PtyOp = enum(i64) {
    /// `code` is the master, for a fiber to wait on.
    fd = 0,
    pid = 1,
    /// `code` is the code of the program once it ended, and -1 while it runs. Does not wait.
    poll_end = 2,
    kill = 3,
    /// `a` columns and `b` rows.
    resize = 4,
};

/// `fn _pty_op(id int, op int, a int, b int) -> CmdRaw`: a `PtyOp`.
pub fn ptyOp(t: *C.Thread) anyerror!C.Ret {
    const id = C.thread_int(t);
    const op_n = C.thread_int(t);
    const a = C.thread_int(t);
    const b = C.thread_int(t);
    if (comptime is_windows) {
        win.op(t, id, op_n, a, b);
        return C.RetOk;
    }
    if (comptime !posix_pty) {
        ret(t, "", 0, .unsupported);
        return C.RetOk;
    }
    if (op_n < 0 or op_n > @intFromEnum(PtyOp.resize)) return C.thread_ret_panic(t, "Unknown op.");
    const p = ptyOf(id) orelse {
        ret(t, "", 0, .invalid_argument);
        return C.RetOk;
    };
    switch (@as(PtyOp, @enumFromInt(op_n))) {
        .fd => ret(t, "", p.master, .none),
        .pid => ret(t, "", p.pid, .none),
        .poll_end => {
            // A code that is known stays, unless the time limit passed first.
            if (!p.timed_out) {
                if (p.code) |code| {
                    ret(t, "", code, .none);
                    return C.RetOk;
                }
            }
            if (overTime(p)) {
                // Reaped here, so that the program does not stay a zombie until the `Pty` goes away.
                if (p.running()) {
                    var status: c_int = 0;
                    while (std.c.waitpid(p.pid, &status, 0) < 0 and errno() == @intFromEnum(posix.E.INTR)) {}
                    p.code = codeOf(@bitCast(status));
                }
                ret(t, "", 0, .timed_out);
                return C.RetOk;
            }
            if (p.lost) {
                ret(t, "", 0, .unknown);
                return C.RetOk;
            }
            if (p.code == null) {
                var status: c_int = 0;
                const r = std.c.waitpid(p.pid, &status, std.c.W.NOHANG);
                if (r == p.pid) {
                    p.code = codeOf(@bitCast(status));
                } else if (r < 0 and errno() == @intFromEnum(posix.E.CHILD)) {
                    p.lost = true;
                    ret(t, "", 0, .unknown);
                    return C.RetOk;
                }
            }
            ret(t, "", p.code orelse -1, .none);
        },
        .kill => {
            stopProgram(p);
            ret(t, "", 0, .none);
        },
        .resize => {
            if (a < 1 or a > 65535 or b < 1 or b > 65535) {
                ret(t, "", 0, .invalid_argument);
                return C.RetOk;
            }
            var ws: posix.winsize = .{ .row = @intCast(b), .col = @intCast(a), .xpixel = 0, .ypixel = 0 };
            if (ioctl(p.master, tiocswinsz, &ws) != 0) {
                ret(t, "", 0, failOfErrno(errno()));
                return C.RetOk;
            }
            ret(t, "", 0, .none);
        },
    }
    return C.RetOk;
}

/// The code of a wait status: the exit code, or 128 plus the signal.
fn codeOf(status: u32) i64 {
    if (std.c.W.IFEXITED(status)) return std.c.W.EXITSTATUS(status);
    if (std.c.W.IFSIGNALED(status)) return 128 + @as(i64, @intFromEnum(std.c.W.TERMSIG(status)));
    return 1;
}

/// `fn _pty_free(id int)`: the `@deinit` of a `Pty`.
pub fn ptyFree(t: *C.Thread) anyerror!C.Ret {
    _ = C.thread_ret(t, void);
    const id_n = C.thread_int(t);
    if (comptime is_windows) {
        win.free(id_n);
        return C.RetOk;
    }
    const id = std.math.cast(usize, id_n) orelse return C.RetOk;
    const p = take(id) orelse return C.RetOk;
    if (p.vm) |vm| C.vm_remove_cleanup(vm, p.cleanup_id);
    p.destroy();
    return C.RetOk;
}
