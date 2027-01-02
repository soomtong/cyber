const std = @import("std");
const dynlib = @import("../dynlib.zig");
const stdx = @import("stdx");
const builtin = @import("builtin");
const C = @import("../capi.zig");
const fmt = @import("../fmt.zig");
const bindings = @import("../builtins/bindings.zig");
const cli = @import("../cli.zig");
const zErrFunc = cli.zErrFunc;
const Symbol = bindings.Symbol;
// const ffi = @import("os_ffi.zig");
const os_watch = @import("os_watch.zig");
const os_sysinfo = @import("os_sysinfo.zig");
const os_pty = @import("os_pty.zig");
const os_keys = @import("os_keys.zig");
const is_wasm = builtin.target.cpu.arch.isWasm();

const log = std.log.scoped(.os);

pub const Src = @embedFile("os.cy");

/// Adjusted by the CLI main when args are used to interpret a script file.
pub var argv_start: usize = 0;

/// The process arguments, set by the CLI `main`. Zig 0.16 hands them only to `main`, so an embedder sees none.
pub var process_args: ?std.process.Args = null;

const funcs = [_]struct{[]const u8, C.BindFunc}{
    // Top level
    .{"cache_url",       zErrFunc(cacheUrl)},
    
    .{"_stdin_op",      zErrFunc(stdinOp)},
    .{"_is_terminal",   zErrFunc(isTerminal)},
    .{"_restore_terminal", zErrFunc(restoreTerminal)},
    .{"_raw_on",        zErrFunc(os_keys.rawOn)},
    .{"_raw_off",       zErrFunc(os_keys.rawOff)},
    .{"_raw_read",      zErrFunc(os_keys.rawRead)},
    .{"_cmd_run",       zErrFunc(cmdRun)},
    .{"_proc_op",       zErrFunc(procOp)},
    .{"_proc_free",     zErrFunc(procFree)},
    .{"_fd_guard",      zErrFunc(fdGuard)},
    .{"_fd_guard_for",  zErrFunc(fdGuardFor)},
    .{"_socket_guard",  zErrFunc(socketGuard)},
    .{"_socket_guard_for", zErrFunc(socketGuardFor)},
    .{"_socket_unguard", zErrFunc(fdUnguard)},
    .{"_fd_unguard",    zErrFunc(fdUnguard)},
    .{"_args",          zErrFunc(_args)},
    .{"_hostname",      zErrFunc(hostname)},
    .{"_which",         zErrFunc(which)},
    .{"_trap_new",      zErrFunc(trapNew)},
    .{"_trap_free",     zErrFunc(trapFree)},
    .{"_trap_wait",     zErrFunc(trapWait)},
    .{"_pid",           zErrFunc(pid)},
    .{"_send_signal",   zErrFunc(sendSignal)},
    .{"_pty_start",     zErrFunc(os_pty.ptyStart)},
    .{"_pty_read",      zErrFunc(os_pty.ptyRead)},
    .{"_pty_write",     zErrFunc(os_pty.ptyWrite)},
    .{"_pty_op",        zErrFunc(os_pty.ptyOp)},
    .{"_pty_free",      zErrFunc(os_pty.ptyFree)},
    .{"_watch_new",     zErrFunc(os_watch.watchNew)},
    .{"_watch_free",    zErrFunc(os_watch.watchFree)},
    .{"_watch_fd",      zErrFunc(os_watch.watchFd)},
    .{"_watch_is_file", zErrFunc(os_watch.watchIsFile)},
    .{"_watch_read",    zErrFunc(os_watch.watchRead)},
    .{"_sys_info",      zErrFunc(os_sysinfo.sysInfo)},
    .{"_user_name",     zErrFunc(os_sysinfo.userName)},
};

const types = [_]struct{[]const u8, C.BindType}{
    // .{"FFI",          CS.TYPE_HOBJ(null, ffi.FFI_deinit)},
};

pub fn bind(_: ?*C.VM, mod: ?*C.Sym) callconv(.c) C.Bytes {
    // Mark the module as part of the standard library, so that it can call the fiber helpers of core (`@in_fiber`,
    // `@await_fd`) without loading `time`.
    C.mod_std(mod.?);
    for (funcs) |e| {
        C.mod_add_func(mod.?, e.@"0", e.@"1");
    }

    for (types) |e| {
        C.mod_add_type(mod.?, e.@"0", e.@"1");
    }

    C.mod_add_global(mod.?, "vecBitSize", C.BIND_GLOBAL(&simd_bit_size));
    return C.to_bytes("");
}

var simd_bit_size: i64 = if (std.simd.suggestVectorLength(u8)) |VecSize|
    VecSize * 8 else 0;

fn _args(t: *C.Thread) !C.Ret {
    // if (is_wasm) return t.ret_panic("Unsupported.");

    const ret = C.thread_ret(t, C.Slice);
    const byte_buffer_t: C.TypeId = @intCast(C.thread_int(t));
    _ = byte_buffer_t;

    const alloc = C.thread_allocator(t);

    var args: std.ArrayList(C.str) = .empty;
    defer {
        for (args.items) |*arg| {
            C.str_deinit(t, arg);
        }
        args.deinit(alloc);
    }

    if (process_args) |process_args_| {
        var iter = try process_args_.iterateAllocator(alloc);
        defer iter.deinit();
        while (iter.next()) |arg| {
            const str = C.str_init(t, arg);
            try args.append(alloc, str);
        }
    }

    const final_args = args.items[argv_start..];

    const slice = C.slice_init(t, final_args.len, @sizeOf(C.str));
    @memcpy(C.slice_items(slice, C.str), final_args);
    try args.resize(alloc, argv_start);
    ret.* = slice;
    return C.RetOk;
}

fn cacheUrl(t: *C.Thread) anyerror!C.Ret {
    // if (is_wasm) return t.ret_panic("Unsupported.");

    const vm = C.thread_vm(t);
    const alloc = C.thread_allocator(t);

    const ret = C.thread_ret(t, C.str);
    const url_s = C.thread_str(t);
    const url = C.str_bytes(url_s);
    const app: *cli.App = @ptrCast(@alignCast(C.vm_user_data(vm)));
    const file = switch (try cli.fetchUrl(app, alloc, url)) {
        .file => |file| file,
        .err => |msg| {
            defer alloc.free(msg);
            return C.thread_ret_panic(t, msg);
        },
    };
    defer file.deinit(alloc);
    ret.* = C.str_init(t, file.path);
    return C.RetOk;
}

/// Whether a child that is given no environment gets the environment of this process as it is now.
/// On Windows it does. Where libc holds the environment it does not. The `Io` instance remembers the block that
/// it read when it was built, and `setenv` moves `environ` to a new array, so the variables that `os.set_env`
/// has set since then are missing. There a child is given `currentEnvMap`.
const inherits_current_env = builtin.os.tag == .windows;

/// The environment of this process as it is now.
pub fn currentEnvMap(alloc: std.mem.Allocator) !std.process.Environ.Map {
    const environ: std.process.Environ = .{ .block = stdx.processEnvironBlock() };
    return environ.createMap(alloc);
}

/// A pipeline of `os.Cmd` has at most this many stages.
const cmd_max_stages = 16;
/// The captured stdout, and the captured stderr of all stages together, stop at this many bytes each.
const cmd_output_limit = 1024 * 1024 * 10;

/// What `_cmd_run` returns. `fail` is a `CmdFail`: the pipeline did not start or its output could not be read.
/// `code` is 0 when every stage succeeded and otherwise the status of the last stage that failed.
pub const CmdRaw = extern struct {
    out: C.str,
    err: C.str,
    code: i64,
    fail: i64,
};

/// Mirrored by `cmd_error` in `os.cy`.
pub const CmdFail = enum(i64) {
    none = 0,
    not_found = 1,
    permission_denied = 2,
    invalid_argument = 3,
    too_big = 4,
    not_a_directory = 5,
    is_a_directory = 6,
    too_many_open_files = 7,
    out_of_memory = 8,
    unknown = 9,
    /// The time limit of the command passed and its stages were stopped.
    timed_out = 10,
    /// The host asked the VM to stop and the stages were stopped. The caller loops, so that its checkpoint stops the
    /// VM.
    interrupted = 11,
    /// The stages were stopped because the VM was asked to stop, but the calling thread does not stop at its
    /// checkpoint (a drop that runs to its end). This is an error for the caller, so that it does not loop.
    stopped = 12,
    /// A read of stdin in a fiber would wait: the fiber waits for stdin and calls again (`stdin_op` in `os.cy`).
    would_block = 13,
    /// A read of stdin in a fiber found another thread reading it: the fiber sleeps a little and calls again.
    stdin_busy = 14,
    /// A write to a terminal that was hung up (`os.Pty`).
    broken_pipe = 15,
    /// Not on this system (`os.Pty` on Windows and wasm).
    unsupported = 16,
};

/// Returns the `CmdFail` of `err`. `.interrupted` is returned only when the checkpoint of `t` stops it, because the
/// script loops until then (`Cmd.launch`, `proc_op`). Otherwise it becomes `.stopped`.
fn cmdFailFor(t: *C.Thread, err: anyerror) CmdFail {
    const fail = cmdFail(err);
    if (fail == .interrupted and !C.thread_interrupted(t)) return .stopped;
    return fail;
}

/// Mirrored by `Cmd.run`, `Cmd.read` and `Cmd.run_status` in `os.cy`.
const CmdMode = enum(i64) {
    /// stdout and stderr go to those of this process. stdin too, unless there is input text.
    run = 0,
    /// The stdout of the last stage is captured. stderr goes to that of this process.
    read = 1,
    /// The stdout of the last stage and the stderr of every stage are captured.
    status = 2,
    /// `Cmd.start`: the stdout of the last stage is read by the `Process` while the command runs. `code` of the
    /// result is the id of the `Process`.
    stream = 3,
    /// `Cmd.detach`: the stages run on their own and are not waited for. `code` of the result is the process id of
    /// the last stage.
    detach = 4,
};

/// Where a stream of a stage goes to or comes from when it is not a pipe of the pipeline.
/// Mirrored by `CmdIo` in `os.cy`.
const CmdIo = enum(i64) {
    /// What the mode says: inherited, captured or empty.
    default = 0,
    /// stdin: the input text. Not used for an output.
    text = 1,
    /// A file: read for stdin, created or emptied for an output.
    file = 2,
    /// An output file that is created or added to.
    append = 3,
    /// stderr only: where the stdout of the same stage goes (`2>&1`).
    stdout = 4,
};

const CmdStage = struct {
    argv: []const []const u8,
    cwd: []const u8,
    /// Name and value pairs.
    env: []const C.str,
    err_io: CmdIo,
    err_path: []const u8,
};

/// What `findProgram` found.
const ProgramSearch = union(enum) {
    found: []u8,
    /// No file of that name.
    not_found,
    /// Only files that may not be run.
    denied,
};

/// Whether `os.cmd` and `os.which` look the program `name` up in `PATH`: it has no path separator (nor a drive on
/// Windows). A name with one is a path.
pub fn searchesPath(name: []const u8) bool {
    if (builtin.os.tag == .windows) return std.mem.indexOfAny(u8, name, "/\\:") == null;
    return std.mem.indexOfScalar(u8, name, '/') == null;
}

/// The `PATHEXT` of Windows when it is not set, as Go and Python take it.
const default_pathext = ".COM;.EXE;.BAT;.CMD";

/// Whether Zig's `spawn` can run a file with the extension `ext`. It runs only these four, and the `.bat` and `.cmd`
/// ones through `cmd.exe` with its quoting.
fn windowsRunnableExt(ext: []const u8) bool {
    for ([_][]const u8{ ".com", ".exe", ".bat", ".cmd" }) |known| {
        if (std.ascii.eqlIgnoreCase(ext, known)) return true;
    }
    return false;
}

/// Looks for the program `name` (no path separator) in the directories of `path_var`, which holds the value of `PATH`.
/// Empty entries are skipped, so the current directory is looked in only when an entry names it (`.`). Windows does
/// not look in the current directory first either, unlike `CreateProcess` (Go 1.19 made the same change). A relative
/// entry is taken in `cwd` when that is not empty, the directory that the program starts in.
/// On Windows the extensions of `pathext` (`PATHEXT`) that Zig can run are tried in order, after `name` as it is when
/// it has one of the four. On the other systems a candidate is a file (after links) that may be executed.
/// The path found is the one to give `spawn` with `.explicit` in the current directory. On POSIX that directory is
/// `cwd` by then (the child changes to it before `execve`), so a relative entry stays relative. On Windows it is
/// the directory of this process, so the path has `cwd` in front.
pub fn findProgram(arena: std.mem.Allocator, io: std.Io, name: []const u8, path_var: []const u8, pathext: []const u8, cwd: []const u8) !ProgramSearch {
    const list_sep: u8 = if (builtin.os.tag == .windows) ';' else ':';
    var denied = false;
    var it = std.mem.tokenizeScalar(u8, path_var, list_sep);
    while (it.next()) |dir| {
        const in_cwd = cwd.len > 0 and !std.fs.path.isAbsolute(dir);
        const base = if (in_cwd) try std.fs.path.join(arena, &.{ cwd, dir }) else dir;
        const candidate = try std.fs.path.join(arena, &.{ base, name });
        switch (try programAt(arena, io, candidate, pathext)) {
            .found => |path| {
                if (builtin.os.tag != .windows and in_cwd) return .{ .found = try std.fs.path.join(arena, &.{ dir, name }) };
                return .{ .found = path };
            },
            .denied => denied = true,
            .not_found => {},
        }
    }
    return if (denied) .denied else .not_found;
}

/// Checks the candidate `path` of `findProgram`.
pub fn programAt(arena: std.mem.Allocator, io: std.Io, path: []const u8, pathext: []const u8) !ProgramSearch {
    if (builtin.os.tag == .windows) {
        const ext = std.fs.path.extension(path);
        // A name that already has an extension that can be run is taken as it is, whatever `PATHEXT` holds.
        if (windowsRunnableExt(ext) and isFileAt(io, path)) {
            return .{ .found = try arena.dupe(u8, path) };
        }
        var it = std.mem.tokenizeScalar(u8, pathext, ';');
        while (it.next()) |next_ext| {
            if (!windowsRunnableExt(next_ext)) continue;
            const candidate = try std.mem.concat(arena, u8, &.{ path, next_ext });
            // The extension goes in lower case, as Go does with `PATHEXT` (`.COM;.EXE;...` by default): `cmd` gives
            // the same path as `cmd.exe`.
            _ = std.ascii.lowerString(candidate[path.len..], next_ext);
            if (isFileAt(io, candidate)) return .{ .found = candidate };
        }
        return .not_found;
    }
    if (!isFileAt(io, path)) return .not_found;
    std.Io.Dir.cwd().access(io, path, .{ .execute = true }) catch |err| switch (err) {
        error.AccessDenied, error.PermissionDenied => return .denied,
        else => return .not_found,
    };
    return .{ .found = try arena.dupe(u8, path) };
}

fn extListHas(list: []const u8, ext: []const u8) bool {
    var it = std.mem.tokenizeScalar(u8, list, ';');
    while (it.next()) |item| {
        if (std.ascii.eqlIgnoreCase(item, ext)) return true;
    }
    return false;
}

/// Whether `path` names a file, after links. A directory of the name does not count.
fn isFileAt(io: std.Io, path: []const u8) bool {
    const stat = std.Io.Dir.cwd().statFile(io, path, .{}) catch return false;
    return stat.kind == .file;
}

/// The `PATH` and `PATHEXT` of this process as they are now, so that `os.set_env` counts. Zig's `spawn` reads the
/// `PATH` that the `Io` instance read the first time it spawned, on the other systems than Windows.
pub const ProgramEnv = struct {
    path: []const u8,
    pathext: []const u8,

    pub fn get(arena: std.mem.Allocator, env: ?*const std.process.Environ.Map) !ProgramEnv {
        var owned: ?std.process.Environ.Map = null;
        const map = env orelse blk: {
            owned = try currentEnvMap(arena);
            break :blk &owned.?;
        };
        // POSIX `execvp` takes this `PATH` when none is set, and so does Zig.
        const default_path = if (builtin.os.tag == .windows) "" else "/usr/local/bin:/bin:/usr/bin";
        const pathext = if (builtin.os.tag == .windows) (map.get("PATHEXT") orelse "") else "";
        return .{
            .path = map.get("PATH") orelse default_path,
            .pathext = if (builtin.os.tag == .windows and pathext.len == 0) default_pathext else pathext,
        };
    }
};

/// `fn _which(name str) -> str`: the path of the program `name` that `os.cmd` would run, or `''` when there is none.
/// A name with a path separator is returned as it is when it names a program.
pub fn which(t: *C.Thread) anyerror!C.Ret {
    const ret = C.thread_ret(t, C.str);
    const name = C.str_bytes(C.thread_param(t, C.str));
    var arena_state: std.heap.ArenaAllocator = .init(C.thread_allocator(t));
    defer arena_state.deinit();
    const path = whichPath(arena_state.allocator(), name) catch |err| switch (err) {
        error.OutOfMemory => return err,
    };
    ret.* = C.str_init(t, path orelse "");
    return C.RetOk;
}

fn whichPath(arena: std.mem.Allocator, name: []const u8) error{OutOfMemory}!?[]const u8 {
    if (comptime is_wasm) return null;
    if (name.len == 0 or std.mem.indexOfScalar(u8, name, 0) != null) return null;
    const io = stdx.io();
    const env = ProgramEnv.get(arena, null) catch return error.OutOfMemory;
    const search = if (searchesPath(name))
        try findProgram(arena, io, name, env.path, env.pathext, "")
    else
        try programAt(arena, io, name, env.pathext);
    return switch (search) {
        .found => |path| path,
        .not_found, .denied => null,
    };
}

/// What a command does with its first stdin and last stdout, and how long it may run.
const CmdOptions = struct {
    in_io: CmdIo,
    /// The text for `.text`, the path for `.file`.
    in: []const u8,
    out_io: CmdIo,
    out_path: []const u8,
    /// 0 for no time limit.
    timeout_ms: i64,
};

const CmdOutput = struct {
    out: []u8 = &.{},
    err: []u8 = &.{},
    code: i64 = 0,
};

pub fn cmdFail(err: anyerror) CmdFail {
    return switch (err) {
        error.FileNotFound => .not_found,
        error.AccessDenied, error.PermissionDenied => .permission_denied,
        error.InvalidExe, error.InvalidName, error.InvalidWtf8, error.InvalidBatchScriptArg, error.BadPathName, error.NameTooLong => .invalid_argument,
        error.StreamTooLong => .too_big,
        error.NotDir => .not_a_directory,
        error.CmdTimedOut => .timed_out,
        error.CmdInterrupted => .interrupted,
        error.IsDir => .is_a_directory,
        error.ProcessFdQuotaExceeded, error.SystemFdQuotaExceeded => .too_many_open_files,
        error.OutOfMemory, error.SystemResources => .out_of_memory,
        else => .unknown,
    };
}

/// Runs the pipeline of an `os.Cmd`. The command is described by flat spans so that nothing is copied:
/// - `args`: the arguments of all stages
/// - `counts`: three numbers per stage (arguments, environment pairs, the `CmdIo` of its stderr)
/// - `dirs`: one working directory per stage (empty to inherit)
/// - `envs`: the name and value pairs of all stages
/// - `errs`: one stderr path per stage (empty when it is not a file)
/// - `texts`: the stdin text or path, and the stdout path
/// - `opts`: the `CmdIo` of stdin, the `CmdIo` of stdout and the time limit in ms
pub fn cmdRun(t: *C.Thread) anyerror!C.Ret {
    if (is_wasm) return C.thread_ret_panic(t, "This is not supported.");

    const alloc = C.thread_allocator(t);
    const ret = C.thread_ret(t, CmdRaw);

    const StrSpan = extern struct { ptr: [*]const C.str, len: u64 };
    const IntSpan = extern struct { ptr: [*]const i64, len: u64 };
    const args_span = C.thread_param(t, StrSpan);
    const counts_span = C.thread_param(t, IntSpan);
    const dirs_span = C.thread_param(t, StrSpan);
    const envs_span = C.thread_param(t, StrSpan);
    const errs_span = C.thread_param(t, StrSpan);
    const texts_span = C.thread_param(t, StrSpan);
    const opts_span = C.thread_param(t, IntSpan);
    const mode_n = C.thread_int(t);
    if (mode_n < 0 or mode_n > @intFromEnum(CmdMode.detach)) return C.thread_ret_panic(t, "Unknown mode.");
    const mode: CmdMode = @enumFromInt(mode_n);

    const args = args_span.ptr[0..@intCast(args_span.len)];
    const counts = counts_span.ptr[0..@intCast(counts_span.len)];
    const dirs = dirs_span.ptr[0..@intCast(dirs_span.len)];
    const envs = envs_span.ptr[0..@intCast(envs_span.len)];
    const errs = errs_span.ptr[0..@intCast(errs_span.len)];
    const texts = texts_span.ptr[0..@intCast(texts_span.len)];
    const opts = opts_span.ptr[0..@intCast(opts_span.len)];

    var arena_state: std.heap.ArenaAllocator = .init(alloc);
    defer arena_state.deinit();
    const arena = arena_state.allocator();

    var out: CmdOutput = .{};
    defer alloc.free(out.out);
    defer alloc.free(out.err);

    const nstages = dirs.len;
    var fail: CmdFail = .none;
    if (nstages == 0 or nstages > cmd_max_stages or counts.len != nstages * 3 or errs.len != nstages or
        texts.len != 2 or opts.len != 3)
    {
        fail = .invalid_argument;
    } else {
        const options: CmdOptions = .{
            .in_io = cmdIo(opts[0]) orelse .text,
            .in = C.str_bytes(texts[0]),
            .out_io = cmdIo(opts[1]) orelse .text,
            .out_path = C.str_bytes(texts[1]),
            .timeout_ms = opts[2],
        };
        if (options.in_io == .append or options.in_io == .stdout or options.out_io == .text or options.out_io == .stdout or
            options.timeout_ms < 0) fail = .invalid_argument;
        // A detached command is not watched, so nothing would stop it when its time is up.
        if (mode == .detach and options.timeout_ms != 0) fail = .invalid_argument;
        if (options.in_io == .file and !cmdValidPath(options.in)) fail = .invalid_argument;
        if (options.out_io != .default and !cmdValidPath(options.out_path)) fail = .invalid_argument;

        const stages = try arena.alloc(CmdStage, nstages);
        var arg_i: usize = 0;
        var env_i: usize = 0;
        for (stages, 0..) |*stage, i| {
            const nargs: usize = @intCast(counts[i * 3]);
            const nenv: usize = @intCast(counts[i * 3 + 1]);
            const err_io = cmdIo(counts[i * 3 + 2]) orelse .text;
            const argv = try arena.alloc([]const u8, nargs);
            for (argv, args[arg_i..][0..nargs]) |*dst, arg| dst.* = C.str_bytes(arg);
            // A program name is required, and a NUL would cut an argument short.
            if (nargs == 0 or argv[0].len == 0) fail = .invalid_argument;
            for (argv) |arg| {
                if (std.mem.indexOfScalar(u8, arg, 0) != null) fail = .invalid_argument;
            }
            const err_path = C.str_bytes(errs[i]);
            if (err_io == .text or ((err_io == .file or err_io == .append) and !cmdValidPath(err_path))) fail = .invalid_argument;
            stage.* = .{
                .argv = argv,
                .cwd = C.str_bytes(dirs[i]),
                .env = envs[env_i..][0 .. nenv * 2],
                .err_io = err_io,
                .err_path = err_path,
            };
            arg_i += nargs;
            env_i += nenv * 2;
        }
        if (mode == .stream and options.out_io != .default) fail = .invalid_argument;
        if (fail == .none and mode == .stream) {
            if (CmdProc.start(alloc, arena, stages, options, mode, t)) |proc| {
                proc.startReading();
                const id = procRegister(proc, t) catch |err| {
                    proc.destroy();
                    return err;
                };
                out.code = @bitCast(id);
            } else |err| {
                if (err == error.OutOfMemory) return err;
                fail = cmdFailFor(t, err);
            }
        } else if (fail == .none and mode == .detach) {
            // The VM does not free this command, because the stages can outlive the VM. The thread that reaps the
            // stages frees it.
            if (CmdProc.start(std.heap.smp_allocator, arena, stages, options, mode, t)) |proc| {
                out.code = proc.pid;
                if (std.Thread.spawn(.{}, CmdProc.reapDetached, .{proc})) |thread| {
                    thread.detach();
                } else |err| {
                    proc.destroy();
                    fail = cmdFail(err);
                }
            } else |err| {
                if (err == error.OutOfMemory) return err;
                fail = cmdFailFor(t, err);
            }
        } else if (fail == .none) {
            cmdRunPipeline(alloc, arena, stages, options, mode, t, &out) catch |err| {
                if (err == error.OutOfMemory) return err;
                fail = cmdFailFor(t, err);
            };
        }
    }

    var out_s = C.str_init(t, out.out);
    errdefer t.heap.destructStr(&out_s);
    const err_s = C.str_init(t, out.err);
    ret.* = .{
        .out = out_s,
        .err = err_s,
        .code = out.code,
        .fail = @intFromEnum(fail),
    };
    return C.RetOk;
}

fn cmdIo(n: i64) ?CmdIo {
    if (n < 0 or n > @intFromEnum(CmdIo.stdout)) return null;
    return @enumFromInt(n);
}

/// Whether `path` can name a file: it is not empty and has no NUL, which would cut it short.
fn cmdValidPath(path: []const u8) bool {
    return path.len > 0 and std.mem.indexOfScalar(u8, path, 0) == null;
}

/// Writes the input text to the stdin of the first stage and closes it. This runs on a thread of its own, because the
/// stage may not read its input before its output is read, and a pipe holds only so much.
fn cmdFeedInput(file: std.Io.File, bytes: []const u8) void {
    const io = stdx.io();
    // A stage that exits without reading its input makes the write fail with `SIGPIPE`, which would end this
    // process. The write must return an error instead. Another thread or a stage must not see the change that does
    // this, and the programs that a thread starts inherit its signal mask.
    if (comptime builtin.os.tag.isDarwin()) {
        // This applies to the descriptor only. `sigprocmask` is not used here, because on Darwin it sets the mask of
        // every thread of the process. The stages that the other threads start afterwards would then have `SIGPIPE`
        // blocked.
        _ = std.c.fcntl(file.handle, std.c.F.SETNOSIGPIPE, @as(c_int, 1));
    } else if (builtin.os.tag != .windows) {
        // The signal is blocked on this thread only, and a pending one goes away with the thread.
        var set = std.posix.sigemptyset();
        std.posix.sigaddset(&set, .PIPE);
        if (builtin.link_libc) {
            var old: std.posix.sigset_t = undefined;
            _ = std.c.pthread_sigmask(std.posix.SIG.BLOCK, &set, &old);
        } else {
            // Without libc this is the system call, which sets the mask of the calling thread.
            std.posix.sigprocmask(std.posix.SIG.BLOCK, &set, null);
        }
    }
    file.writeStreamingAll(io, bytes) catch {};
    file.close(io);
}

fn cmdDoNothingSignalHandler(_: std.posix.SIG) callconv(.c) void {}

/// Replaces an ignored `SIGPIPE` of this process with a handler that does nothing, so that the stages get the default
/// action. A program that is started keeps an ignored signal, but a signal with a handler is set back to the default
/// action.
///
/// With an ignored `SIGPIPE`, a stage in front of one that closes its input (`yes` before `head`) is not stopped by the
/// signal. Its write fails and it ends with an error status, so the pipeline would fail. For this process the handler
/// is the same as ignoring the signal: a write to a closed pipe returns an error. `std.Io.Threaded.init` does the same
/// for the processes it starts. The default action and a handler of the host are left alone.
pub fn cmdLetStagesGetSigpipe() void {
    if (builtin.os.tag == .windows) return;
    var old: std.posix.Sigaction = undefined;
    std.posix.sigaction(.PIPE, null, &old);
    if (old.handler.handler != std.posix.SIG.IGN) return;
    const act: std.posix.Sigaction = .{
        .handler = .{ .handler = cmdDoNothingSignalHandler },
        .mask = std.posix.sigemptyset(),
        .flags = 0,
    };
    std.posix.sigaction(.PIPE, &act, null);
}

/// How often the watch of a running command looks at the interrupt request of the VM, in milliseconds.
const cmd_watch_ms = 20;
/// How long a read of the output waits before it checks whether the watch stopped the stages, in ms. The check is
/// needed because a program that a stage started may keep the pipe open after the stage is stopped.
const cmd_read_poll_ms = 50;

/// Watches the stages of a running command from a thread of its own, and stops them when the time limit passes
/// or the host asks the VM to stop. The thread that runs the command is blocked meanwhile, in a read or a wait.
/// A stage is stopped only as long as the running thread has not seen it end. After that, the running thread may reap
/// the stage, and the id of the stage may then name another process.
const CmdWatch = struct {
    /// The thread of the VM that runs the command, for its interrupt request.
    thread: *C.Thread,
    deadline: ?std.Io.Clock.Timestamp,
    children: []std.process.Child,
    mutex: std.Io.Mutex = .init,
    /// Set by the running thread when the stages have ended, or on an error. The watch ends.
    done: std.Io.Event = .unset,
    /// The stages that the running thread has seen end. Guarded by `mutex`.
    ended: [cmd_max_stages]bool = @splat(false),
    /// `CmdFail.none` while the stages run, `.timed_out` or `.interrupted` once the watch has stopped them.
    stopped: std.atomic.Value(CmdFail) = .init(.none),

    fn run(w: *CmdWatch) void {
        const io = stdx.io();
        while (true) {
            var until = std.Io.Clock.Timestamp.fromNow(io, .{ .raw = .fromMilliseconds(cmd_watch_ms), .clock = .awake });
            if (w.deadline) |deadline| {
                if (deadline.compare(.lt, until)) until = deadline;
            }
            if (w.done.waitTimeout(io, .{ .deadline = until })) |_| {
                return;
            } else |err| switch (err) {
                error.Timeout => {},
                error.Canceled => return,
            }
            var why: CmdFail = .none;
            if (C.thread_interrupted(w.thread)) {
                why = .interrupted;
            } else if (w.deadline) |deadline| {
                if (std.Io.Clock.Timestamp.now(io, .awake).compare(.gte, deadline)) why = .timed_out;
            }
            if (why != .none) {
                w.mutex.lockUncancelable(io);
                defer w.mutex.unlock(io);
                w.stopped.store(why, .release);
                for (w.children, 0..) |*child, i| {
                    if (!w.ended[i]) cmdTerminate(child);
                }
                return;
            }
        }
    }

    /// Records that the running thread saw stage `i` end, so that the watch leaves it alone.
    fn markEnded(w: *CmdWatch, io: std.Io, i: usize) void {
        w.mutex.lockUncancelable(io);
        defer w.mutex.unlock(io);
        w.ended[i] = true;
    }

    /// Returns an error when the watch stopped the stages, for the running thread to return.
    fn check(w: *CmdWatch) !void {
        switch (w.stopped.load(.acquire)) {
            .timed_out => return error.CmdTimedOut,
            .interrupted => return error.CmdInterrupted,
            else => {},
        }
    }
};

/// Ends a stage at once. It is reaped later by `wait` or `kill` of the running thread.
fn cmdTerminate(child: *const std.process.Child) void {
    const id = child.id orelse return;
    if (builtin.os.tag == .windows) {
        _ = std.os.windows.ntdll.NtTerminateProcess(id, @fromBackingInt(1));
    } else {
        std.posix.kill(id, .KILL) catch {};
    }
}

/// Darwin's `waitid`, which `std.c` does not declare.
extern "c" fn waitid(idtype: c_uint, id: c_uint, info: *std.c.siginfo_t, options: c_int) c_int;

/// Blocks until a stage ends, without reaping it, so that its id stays that of the stage until `wait`.
/// Where this cannot be done, the watch cannot stop the stage while it is waited for.
fn cmdAwaitEnd(child: *const std.process.Child) void {
    const id = child.id orelse return;
    switch (builtin.os.tag) {
        .windows => _ = std.os.windows.ntdll.NtWaitForSingleObject(id, .FALSE, null),
        .linux => {
            const linux = std.os.linux;
            var info: linux.siginfo_t = undefined;
            while (linux.errno(linux.waitid(.PID, id, &info, linux.W.EXITED | linux.W.NOWAIT, null)) == .INTR) {}
        },
        else => if (comptime builtin.os.tag.isDarwin()) {
            // <sys/wait.h>: P_PID, WEXITED, WNOWAIT.
            const P_PID = 1;
            const WEXITED = 0x04;
            const WNOWAIT = 0x20;
            var info: std.c.siginfo_t = undefined;
            while (waitid(P_PID, @intCast(id), &info, WEXITED | WNOWAIT) == -1 and std.posix.errno(-1) == .INTR) {}
        },
    }
}

/// The whole exit code of a Windows program that ended, as `GetExitCodeProcess` gives it: Zig's `wait` keeps only its
/// low 8 bits, so that `exit 256` would be 0, a success, and `STATUS_CONTROL_C_EXIT` 58. It is unsigned, as
/// `%ERRORLEVEL%` shows it with `cmd /c exit`, and as `Pty.wait_code` gives it. `null` elsewhere.
fn windowsExitCode(child: *const std.process.Child) ?i64 {
    if (builtin.os.tag != .windows) return null;
    const id = child.id orelse return null;
    var code: u32 = 0;
    if (GetExitCodeProcess(id, &code) == .FALSE) return null;
    return code;
}

extern "kernel32" fn GetExitCodeProcess(h: std.os.windows.HANDLE, code: *u32) callconv(.winapi) std.os.windows.BOOL;

/// The files of the redirections of a command. A file is opened once for all the stages that name it the same way,
/// so that two stages that write to the same file do not write over each other.
const CmdFiles = struct {
    list: [cmd_max_stages + 2]Entry = undefined,
    len: usize = 0,

    const Entry = struct {
        path: []const u8,
        io: CmdIo,
        file: std.Io.File,
        /// The number of streams that write to the file.
        uses: usize = 1,
        /// Set when relays write to the file. The `CmdProc` then closes it.
        sink: ?*CmdSink = null,
    };

    fn deinit(self: *CmdFiles, io: std.Io) void {
        for (self.list[0..self.len]) |entry| {
            if (entry.sink == null) entry.file.close(io);
        }
    }

    fn open(self: *CmdFiles, io: std.Io, path: []const u8, kind: CmdIo) !*Entry {
        for (self.list[0..self.len]) |*entry| {
            if (entry.io == kind and std.mem.eql(u8, entry.path, path)) {
                entry.uses += 1;
                return entry;
            }
        }
        const file = try cmdOpenOutput(io, path, kind);
        self.list[self.len] = .{ .path = path, .io = kind, .file = file };
        self.len += 1;
        return &self.list[self.len - 1];
    }

    fn openInput(self: *CmdFiles, io: std.Io, path: []const u8) !std.Io.File {
        const file = try std.Io.Dir.cwd().openFile(io, path, .{});
        // `.default` is never an output kind, so an output does not share this entry.
        self.list[self.len] = .{ .path = path, .io = .default, .file = file };
        self.len += 1;
        return file;
    }
};

const FILE_END = 2;
extern "kernel32" fn SetFilePointerEx(file: std.os.windows.HANDLE, distance: i64, new_pos: ?*i64, method: u32) callconv(.winapi) std.os.windows.BOOL;

/// Opens an output file and creates it when it does not exist. `.file` empties the file, `.append` adds to it.
fn cmdOpenOutput(io: std.Io, path: []const u8, kind: CmdIo) !std.Io.File {
    if (kind != .append) return std.Io.Dir.cwd().createFile(io, path, .{});
    if (builtin.os.tag == .windows) {
        const file = try std.Io.Dir.cwd().createFile(io, path, .{ .truncate = false });
        errdefer file.close(io);
        if (SetFilePointerEx(file.handle, 0, null, FILE_END) == .FALSE) return error.Unexpected;
        return file;
    }
    // With `APPEND`, every write goes to the end, also when another process adds to the file meanwhile.
    const fd = try std.posix.openat(std.posix.AT.FDCWD, path, .{
        .ACCMODE = .WRONLY,
        .CREAT = true,
        .APPEND = true,
        .CLOEXEC = true,
    }, 0o666);
    return .{ .handle = fd, .flags = .{ .nonblocking = false } };
}

/// Makes a pipe for a stage whose stderr goes where its stdout goes (`2>&1`). Returns the read end, then the write end
/// that the stage gets for both. The pipe is made like the pipes of `std.process.spawn`.
fn cmdMakePipe() ![2]std.Io.File {
    if (builtin.os.tag == .windows) {
        const handles = try stdx.threadedPtr().windowsCreatePipe(.{
            .server = .{ .attributes = .{ .INHERIT = false }, .mode = .{ .IO = .ASYNCHRONOUS } },
            // Only relays of this process write to this end, not a program.
            .client = .{ .attributes = .{ .INHERIT = false }, .mode = .{ .IO = .SYNCHRONOUS_NONALERT } },
            .inbound = true,
        });
        return .{
            .{ .handle = handles[0], .flags = .{ .nonblocking = true } },
            .{ .handle = handles[1], .flags = .{ .nonblocking = false } },
        };
    }
    const fds = try std.Io.Threaded.pipe2(.{ .CLOEXEC = true });
    return .{
        .{ .handle = fds[0], .flags = .{ .nonblocking = false } },
        .{ .handle = fds[1], .flags = .{ .nonblocking = false } },
    };
}

extern "kernel32" fn GetProcessId(process: std.os.windows.HANDLE) callconv(.winapi) u32;

/// Whether this process carries the output of a stage to places where the stage itself cannot write (`CmdRelay`):
/// - the stdin of the next stage
/// - a file that is added to or that two streams share
/// - the stream of `2>&1`
///
/// This is needed on Windows, where `std.process.spawn` does not hand the handle of `.file` to a program but opens it
/// again. That fails for a pipe, and with a file each stream then writes from the start of the file.
const cmd_relays = builtin.os.tag == .windows;

/// Ends the reads of `files` that wait, so that `Batch.cancel` (also in `MultiReader.deinit`) returns. On Windows, Zig
/// 0.17.1 waits in `Batch.cancel` for a read to end before it cancels any. That takes until every program that holds
/// the write end is gone, such as one that a stopped stage started.
fn cmdCancelReads(files: []const std.Io.File) void {
    if (builtin.os.tag != .windows) return;
    for (files) |file| _ = CancelIoEx(file.handle, null);
}

extern "kernel32" fn CancelIoEx(file: std.os.windows.HANDLE, overlapped: ?*anyopaque) callconv(.winapi) std.os.windows.BOOL;

/// Where relays write.
const CmdSink = struct {
    file: std.Io.File,
    /// The number of relays that still write. The last one closes a pipe, so that its reader sees the end.
    users: std.atomic.Value(u32),
    /// Set when `file` is not a pipe but a file or the stdout of this process, which the relays leave open.
    keep_open: bool = false,
    /// The error of a write that failed, as a number, or 0.
    failed: std.atomic.Value(u32) = .init(0),

    fn release(sink: *CmdSink) void {
        if (sink.users.fetchSub(1, .acq_rel) == 1 and !sink.keep_open) sink.file.close(stdx.io());
    }
};

/// The number of bytes that a relay still copies to a file after the stages ended. It is more than a pipe holds.
const cmd_relay_rest = 256 * 1024;

/// Copies what a stage writes to a sink, on a thread of its own, and closes `from` at the end. When the next stage
/// ends, the write of the relay fails. Closing `from` then makes the writes of this stage fail too, as with a pipe
/// between the two stages.
const CmdRelay = struct {
    from: std.Io.File,
    sink: *CmdSink,
    stop: *const std.atomic.Value(bool),
    /// Set when a write fails, before `from` is closed.
    broken: ?*std.atomic.Value(bool),
    thread: std.Thread = undefined,

    fn run(relay: *CmdRelay) void {
        const io = stdx.io();
        defer relay.sink.release();
        defer relay.from.close(io);
        var buf: [16 * 1024]u8 = undefined;
        var vec = [1][]u8{&buf};
        var storage: [1]std.Io.Operation.Storage = undefined;
        var batch: std.Io.Batch = .init(&storage);
        // End the reads before the files are closed, because a read that still waits writes to `buf`.
        defer {
            cmdCancelReads(&.{relay.from});
            batch.cancel(io);
        }
        var rest: usize = cmd_relay_rest;
        while (true) {
            batch.addAt(0, .{ .file_read_streaming = .{ .file = relay.from, .data = &vec } });
            const done = while (true) {
                const stopped = relay.stop.load(.acquire);
                // After the stop, what the stage left in the pipe still goes to a file. Nobody reads the other sinks
                // any more.
                if (stopped and !relay.sink.keep_open) return;
                batch.awaitConcurrent(io, .{ .duration = .{ .raw = .fromMilliseconds(cmd_read_poll_ms), .clock = .awake } }) catch |err| switch (err) {
                    error.Timeout => if (stopped) return else continue,
                    else => return,
                };
                // Without a completion, the read was canceled.
                break batch.next() orelse return;
            };
            const len = done.result.file_read_streaming catch return;
            relay.sink.file.writeStreamingAll(io, buf[0..len]) catch |err| {
                relay.sink.failed.store(@intFromError(err), .release);
                if (relay.broken) |broken| broken.store(true, .release);
                return;
            };
            if (relay.stop.load(.acquire)) {
                if (len >= rest) return;
                rest -= len;
            }
        }
    }
};

/// The process id of a stage that was started.
fn cmdPid(child: *const std.process.Child) i64 {
    const id = child.id orelse return 0;
    if (builtin.os.tag == .windows) return GetProcessId(id);
    return @intCast(id);
}

/// A running command: its stages and the threads that serve them. `_cmd_run` makes a `CmdProc` for each run and
/// destroys it before it returns. `Cmd.start` keeps one for its `Process` in `proc_table`.
const CmdProc = struct {
    alloc: std.mem.Allocator,
    n: usize,
    children: [cmd_max_stages]std.process.Child = undefined,
    nspawned: usize = 0,
    /// The thread that writes the input text. It is joined after the stages are stopped, because it may be writing to a
    /// stage that nobody reads from any more. Only the end of that stage lets the write return.
    feeder: ?std.Thread = null,
    /// The relays from each stage to the next, and those for the stdout and stderr of each stage. Only Windows has
    /// them.
    relays: [if (cmd_relays) 3 * cmd_max_stages else 0]CmdRelay = undefined,
    nrelays: usize = 0,
    /// Where the relays write, in no fixed order: the stdin of the next stage and the pipe of `2>&1` for each stage,
    /// the files, and the stdout of this process.
    sinks: [if (cmd_relays) 3 * cmd_max_stages + 3 else 0]CmdSink = undefined,
    nsinks: usize = 0,
    /// Whether the next stage ended before it read all of the output of this one.
    relays_broken: [cmd_max_stages - 1]std.atomic.Value(bool) = @splat(.init(false)),
    relays_stop: std.atomic.Value(bool) = .init(false),
    /// The input text, owned when the command outlives the host call (`Cmd.start`).
    owned_input: ?[]u8 = null,
    watch: CmdWatch,
    watcher: ?std.Thread = null,
    /// Whether a `Process` reads the stdout of the last stage. `startReading` sets this and the reader below.
    reading: bool = false,
    reader_buffer: std.Io.File.MultiReader.Buffer(1) = undefined,
    reader: std.Io.File.MultiReader = undefined,
    reader_files: [1]std.Io.File = undefined,
    eof: bool = false,
    /// Set by `finish`.
    finished: bool = false,
    code: i64 = 0,
    /// The process id of the last stage, kept after it is reaped.
    pid: i64 = 0,
    /// The VM and the id of the cleanup that destroys a `Process` whose value was swept without its `@deinit`.
    vm: ?*C.VM = null,
    cleanup_id: u64 = 0,

    /// Opens the files of the redirections, and starts the stages and the threads that serve them.
    fn start(alloc: std.mem.Allocator, arena: std.mem.Allocator, stages: []const CmdStage, opts: CmdOptions, mode: CmdMode, t: *C.Thread) !*CmdProc {
        const io = stdx.io();
        const n = stages.len;
        if (n > 1) cmdLetStagesGetSigpipe();

        const proc = try alloc.create(CmdProc);
        proc.* = .{
            .alloc = alloc,
            .n = n,
            .watch = .{
                // A run is watched with the interrupt flag that the checkpoint of its thread reads, so that the loop of
                // `Cmd.launch` stops. A `Process` may outlive the thread that started it, so it uses the flag of the
                // main thread. Every thread that runs script code has that same flag, and the main thread lives as long
                // as the VM.
                .thread = if (mode == .stream) C.vm_main_thread(C.thread_vm(t)) else t,
                .deadline = if (opts.timeout_ms > 0)
                    .fromNow(io, .{ .raw = .fromMilliseconds(opts.timeout_ms), .clock = .awake })
                else
                    null,
                .children = undefined,
            },
        };
        proc.watch.children = proc.children[0..n];
        errdefer proc.destroy();

        var base_env: ?std.process.Environ.Map = if (inherits_current_env) null else try currentEnvMap(arena);

        // The programs are looked up in `PATH` before any stage starts, with the `PATH` of this process as it is now.
        var exes: [cmd_max_stages]std.process.ReplaceOptions.Exe = @splat(.detect);
        {
            var prog_env: ?ProgramEnv = null;
            for (stages, 0..) |stage, i| {
                if (!searchesPath(stage.argv[0])) continue;
                if (prog_env == null) prog_env = try ProgramEnv.get(arena, if (base_env) |*map| map else null);
                switch (try findProgram(arena, io, stage.argv[0], prog_env.?.path, prog_env.?.pathext, stage.cwd)) {
                    .found => |path| exes[i] = .{ .explicit = .{ .dir = .cwd(), .path = path } },
                    .not_found => return error.FileNotFound,
                    .denied => return error.AccessDenied,
                }
            }
        }

        // The files are opened before any stage starts, so that nothing starts when one cannot be opened. Each stage
        // that is given a file has its own copy, and the files here are closed once all stages have started.
        var files: CmdFiles = .{};
        defer files.deinit(io);
        const in_file: ?std.Io.File = if (opts.in_io == .file) try files.openInput(io, opts.in) else null;
        const out_file: ?*CmdFiles.Entry = if (opts.out_io != .default) try files.open(io, opts.out_path, opts.out_io) else null;
        var err_files: [cmd_max_stages]?*CmdFiles.Entry = @splat(null);
        for (stages, 0..) |stage, i| {
            if (stage.err_io == .file or stage.err_io == .append) err_files[i] = try files.open(io, stage.err_path, stage.err_io);
        }
        if (stages[n - 1].err_io == .stdout) {
            if (out_file) |entry| entry.uses += 1;
        }
        // A file that is added to or shared needs relays. `Cmd.detach` refuses such files, because the relays end with
        // this process.
        if (cmd_relays and mode != .detach) {
            for (files.list[0..files.len]) |*entry| {
                if (entry.io == .append or entry.uses > 1) entry.sink = proc.addSink(entry.file, entry.uses, true);
            }
        }

        const children = &proc.children;
        for (stages, 0..) |stage, i| {
            // The variables of the stage go on top of the environment of this process.
            var env_map = base_env;
            if (stage.env.len > 0) {
                if (base_env == null) base_env = try currentEnvMap(arena);
                env_map = try base_env.?.clone(arena);
                var j: usize = 0;
                while (j < stage.env.len) : (j += 2) {
                    const name = C.str_bytes(stage.env[j]);
                    if (!std.process.Environ.Map.validateKeyForPut(name)) return error.InvalidName;
                    try env_map.?.put(name, C.str_bytes(stage.env[j + 1]));
                }
            }

            const child_in: std.process.SpawnOptions.StdIo = if (i > 0)
                (if (cmd_relays) .pipe else .{ .file = children[i - 1].stdout.? })
            else switch (opts.in_io) {
                .text => .pipe,
                .file => .{ .file = in_file.? },
                else => if (mode == .run) .inherit else .ignore,
            };
            const child_out: std.process.SpawnOptions.StdIo = if (i + 1 < n)
                .pipe
            else if (out_file) |entry|
                .{ .file = entry.file }
            else if (mode == .detach)
                .ignore
            else if (mode != .run)
                .pipe
            else
                .inherit;
            const merge = stage.err_io == .stdout;
            // Where relays carry the two streams to, when the stage cannot write there itself.
            var out_sink: ?*CmdSink = null;
            var err_sink: ?*CmdSink = null;
            // For `2>&1` with a pipe, both streams get the write end of this pipe. Its read end takes the place of the
            // `stdout` that `.pipe` would have given.
            var merged: ?[2]std.Io.File = null;
            if (merge and child_out == .pipe) {
                merged = try cmdMakePipe();
                if (cmd_relays) {
                    out_sink = proc.addSink(merged.?[1], 2, false);
                    err_sink = out_sink;
                }
            } else if (i + 1 == n) {
                if (out_file) |entry| out_sink = entry.sink;
                if (merge) err_sink = out_sink;
                if (merge and cmd_relays and child_out == .inherit) err_sink = proc.addSink(.stdout(), 1, true);
            }
            if (err_files[i]) |entry| err_sink = entry.sink;

            const stdout_io: std.process.SpawnOptions.StdIo = if (out_sink != null)
                .pipe
            else if (merged) |pipe|
                .{ .file = pipe[1] }
            else
                child_out;
            const child_err: std.process.SpawnOptions.StdIo = if (err_sink != null)
                .pipe
            else if (merge)
                // `.inherit` would be the stderr of this process.
                (if (stdout_io == .inherit) .{ .file = .stdout() } else stdout_io)
            else if (err_files[i]) |entry|
                .{ .file = entry.file }
            else if (mode == .status)
                .pipe
            else if (mode == .detach)
                .ignore
            else
                .inherit;

            children[i] = std.process.spawn(io, .{
                .argv = stage.argv,
                .exe = exes[i],
                .cwd = if (stage.cwd.len > 0) .{ .path = stage.cwd } else .inherit,
                .environ_map = if (env_map) |*map| map else null,
                .stdin = child_in,
                .stdout = stdout_io,
                .stderr = child_err,
                .create_no_window = true,
                // A detached command is in a process group of its own, so a Ctrl-C at the terminal does not reach it.
                .pgid = if (mode == .detach and builtin.os.tag != .windows) 0 else null,
            }) catch |err| {
                if (merged) |pipe| for (pipe) |file| file.close(io);
                return err;
            };
            proc.nspawned += 1;
            if (cmd_relays) {
                // Start both relays even when one fails, because the last of the two relays closes the merged pipe.
                const out_res = if (out_sink) |sink| proc.addRelay(&children[i].stdout, sink, null) else {};
                const err_res = if (err_sink) |sink| proc.addRelay(&children[i].stderr, sink, null) else {};
                if (merged) |pipe| children[i].stdout = pipe[0];
                try out_res;
                try err_res;
            } else if (merged) |pipe| {
                pipe[1].close(io);
                children[i].stdout = pipe[0];
            }

            if (i > 0 and cmd_relays) {
                const sink = proc.addSink(children[i].stdin.?, 1, false);
                children[i].stdin = null;
                try proc.addRelay(&children[i - 1].stdout, sink, &proc.relays_broken[i - 1]);
            } else if (i > 0) {
                // The next stage holds the read end now. If it stayed open here too, the stage before would never see
                // it close.
                children[i - 1].stdout.?.close(io);
                children[i - 1].stdout = null;
            }
        }

        if (opts.in_io == .text) {
            const file = children[0].stdin.?;
            children[0].stdin = null;
            var bytes = opts.in;
            if (mode == .stream or mode == .detach) {
                proc.owned_input = alloc.dupe(u8, bytes) catch |err| {
                    file.close(io);
                    return err;
                };
                bytes = proc.owned_input.?;
            }
            proc.feeder = std.Thread.spawn(.{}, cmdFeedInput, .{ file, bytes }) catch |err| {
                file.close(io);
                return err;
            };
        }

        proc.pid = cmdPid(&children[n - 1]);
        if (mode != .detach) proc.watcher = try std.Thread.spawn(.{}, CmdWatch.run, .{&proc.watch});
        return proc;
    }

    fn addSink(proc: *CmdProc, file: std.Io.File, users: usize, keep_open: bool) *CmdSink {
        const sink = &proc.sinks[proc.nsinks];
        sink.* = .{ .file = file, .users = .init(@intCast(users)), .keep_open = keep_open };
        proc.nsinks += 1;
        return sink;
    }

    /// Starts a relay that takes the file of `from`, a stream of a stage.
    fn addRelay(proc: *CmdProc, from: *?std.Io.File, sink: *CmdSink, broken: ?*std.atomic.Value(bool)) !void {
        const relay = &proc.relays[proc.nrelays];
        relay.* = .{ .from = from.*.?, .sink = sink, .stop = &proc.relays_stop, .broken = broken };
        from.* = null;
        relay.thread = std.Thread.spawn(.{}, CmdRelay.run, .{relay}) catch {
            relay.from.close(stdx.io());
            sink.release();
            return error.SystemResources;
        };
        proc.nrelays += 1;
    }

    /// Ends the relays after the stages have ended, and closes the files that they wrote to. A relay can still wait
    /// for the output of a program that a stage left running. The later output of that program is lost. Returns the
    /// error of a file that could not be written, which the program did not see.
    fn stopRelays(proc: *CmdProc) !void {
        if (!cmd_relays) return;
        proc.relays_stop.store(true, .release);
        for (proc.relays[0..proc.nrelays]) |*relay| relay.thread.join();
        proc.nrelays = 0;
        const io = stdx.io();
        var failed: anyerror!void = {};
        for (proc.sinks[0..proc.nsinks]) |*sink| {
            const code = sink.failed.load(.acquire);
            if (sink.keep_open and code != 0) failed = @errorFromInt(@as(@Int(.unsigned, @bitSizeOf(anyerror)), @intCast(code)));
            if (sink.keep_open and sink.file.handle != std.Io.File.stdout().handle) sink.file.close(io);
        }
        proc.nsinks = 0;
        return failed;
    }

    /// Stops what still runs and frees the command. This also works for a command that did not finish starting.
    fn destroy(proc: *CmdProc) void {
        const io = stdx.io();
        proc.stopWatch();
        if (proc.reading) {
            // After `finish` the file is closed, and another command can have its handle by now. Its reads must not be
            // canceled.
            if (!proc.finished and !proc.eof) cmdCancelReads(&proc.reader_files);
            proc.reader.deinit();
        }
        // Reap the stages that `finish` did not reap.
        for (proc.children[0..proc.nspawned]) |*child| child.kill(io);
        proc.stopRelays() catch {};
        if (proc.feeder) |thread| thread.join();
        if (proc.owned_input) |bytes| proc.alloc.free(bytes);
        proc.alloc.destroy(proc);
    }

    /// Runs on the thread of a detached command. Waits for its stages, so that none stays a zombie, and frees the
    /// command.
    fn reapDetached(proc: *CmdProc) void {
        const io = stdx.io();
        for (proc.children[0..proc.nspawned]) |*child| _ = child.wait(io) catch {};
        proc.stopRelays() catch {};
        if (proc.feeder) |thread| thread.join();
        if (proc.owned_input) |bytes| proc.alloc.free(bytes);
        proc.alloc.destroy(proc);
    }

    fn stopWatch(proc: *CmdProc) void {
        const thread = proc.watcher orelse return;
        proc.watch.done.set(stdx.io());
        thread.join();
        proc.watcher = null;
    }

    /// Waits for every stage to end and returns the code of the command: 0 when every stage succeeded, otherwise
    /// the code of the last stage that failed. Returns the error of the watch when the watch stopped the stages.
    fn finish(proc: *CmdProc) !i64 {
        if (proc.finished) return proc.code;
        const io = stdx.io();
        const n = proc.n;
        for (proc.children[0..n], 0..) |*child, i| {
            cmdAwaitEnd(child);
            proc.watch.markEnded(io, i);
        }
        proc.stopWatch();
        try proc.watch.check();

        // A stage before the last one can be stopped because the next stage closed its input. Such a stage did what
        // it was asked, so its code is 0.
        var code: i64 = 0;
        for (proc.children[0..n], 0..) |*child, i| {
            const full = windowsExitCode(child);
            const term = try child.wait(io);
            const stage_code: i64 = switch (term) {
                // Windows has no `SIGPIPE`, so its programs end with a code of their own in that case.
                .exited => |status| if (cmd_relays and i + 1 < n and proc.relays_broken[i].load(.acquire)) 0 else full orelse status,
                .signal => |sig| b: {
                    if (builtin.os.tag != .windows) {
                        if (i + 1 < n and sig == .PIPE) break :b 0;
                        break :b 128 + @as(i64, @intCast(@intFromEnum(sig)));
                    }
                    break :b -1;
                },
                else => -1,
            };
            if (stage_code != 0) code = stage_code;
        }
        proc.finished = true;
        proc.code = code;
        // After this, the files hold all of the output.
        try proc.stopRelays();
        return code;
    }

    /// Stops the stages that still run. They then end like a process that a signal ended (`kill`).
    fn kill(proc: *CmdProc) void {
        if (proc.finished) return;
        const io = stdx.io();
        proc.watch.mutex.lockUncancelable(io);
        defer proc.watch.mutex.unlock(io);
        for (proc.watch.children, 0..) |*child, i| {
            if (!proc.watch.ended[i]) cmdTerminate(child);
        }
    }

    /// Reads the stdout of the last stage from here on, a part at a time (`Process`).
    fn startReading(proc: *CmdProc) void {
        const io = stdx.io();
        proc.reader_files[0] = proc.children[proc.n - 1].stdout.?;
        const streams = proc.reader_buffer.toStreams();
        streams.len = 1;
        proc.reader.init(proc.alloc, io, streams, &proc.reader_files);
        proc.reading = true;
    }

    /// Reads more of the stdout and sets `eof` at its end. Returns the error of the watch when the watch stopped the
    /// stages.
    fn fill(proc: *CmdProc) !void {
        proc.reader.fill(64, .{ .duration = .{ .raw = .fromMilliseconds(cmd_read_poll_ms), .clock = .awake } }) catch |err| switch (err) {
            error.EndOfStream => {
                proc.eof = true;
                try proc.reader.checkAnyError();
            },
            error.Timeout => try proc.watch.check(),
            else => |e| return e,
        };
    }

    /// Returns the next line of the stdout without its line break (`\n` or `\r\n`), or null at its end. The
    /// line is valid until the next read.
    fn readLine(proc: *CmdProc) !?[]const u8 {
        const r = proc.reader.reader(0);
        while (true) {
            const buf = r.buffered();
            if (std.mem.indexOfScalar(u8, buf, '\n')) |i| {
                r.toss(i + 1);
                const end = if (i > 0 and buf[i - 1] == '\r') i - 1 else i;
                return buf[0..end];
            }
            if (proc.eof) {
                // When the watch stopped the stages, what they wrote is not the whole output.
                try proc.watch.check();
                if (buf.len == 0) return null;
                r.toss(buf.len);
                return buf;
            }
            if (buf.len > cmd_output_limit) return error.StreamTooLong;
            try proc.fill();
        }
    }

    /// Returns the rest of the stdout. The text is valid until the next read.
    fn readAll(proc: *CmdProc) ![]const u8 {
        const r = proc.reader.reader(0);
        while (!proc.eof) {
            if (r.buffered().len > cmd_output_limit) return error.StreamTooLong;
            try proc.fill();
        }
        try proc.watch.check();
        const buf = r.buffered();
        if (buf.len > cmd_output_limit) return error.StreamTooLong;
        r.toss(buf.len);
        return buf;
    }

    /// Reads the rest of the stdout and drops it. While a stage is waited for, a full pipe would block it and a closed
    /// pipe would stop it.
    fn drain(proc: *CmdProc) !void {
        const r = proc.reader.reader(0);
        while (!proc.eof) {
            r.toss(r.buffered().len);
            try proc.fill();
        }
        r.toss(r.buffered().len);
    }
};

fn cmdRunPipeline(alloc: std.mem.Allocator, arena: std.mem.Allocator, stages: []const CmdStage, opts: CmdOptions, mode: CmdMode, t: *C.Thread, out: *CmdOutput) !void {
    const io = stdx.io();
    const proc = try CmdProc.start(alloc, arena, stages, opts, mode, t);
    defer proc.destroy();
    const children = proc.children[0..proc.n];
    const n = proc.n;

    // Stream 0 is the stdout of the last stage when it is captured. The other streams are the captured stderr of the
    // stages in order.
    const capture_out = mode != .run and opts.out_io == .default;
    var streams_in: [cmd_max_stages + 1]std.Io.File = undefined;
    var nfiles: usize = 0;
    if (capture_out) {
        streams_in[0] = children[n - 1].stdout.?;
        nfiles = 1;
    }
    const first_err = nfiles;
    if (mode == .status) {
        for (children) |child| {
            if (child.stderr) |file| {
                streams_in[nfiles] = file;
                nfiles += 1;
            }
        }
    }

    if (nfiles > 0) {
        var buffer: std.Io.File.MultiReader.Buffer(cmd_max_stages + 1) = undefined;
        // `Streams` reads the number of streams from `len` and lays its two arrays out after it.
        const streams = buffer.toStreams();
        streams.len = @intCast(nfiles);
        var multi_reader: std.Io.File.MultiReader = undefined;
        multi_reader.init(alloc, io, streams, streams_in[0..nfiles]);
        defer {
            cmdCancelReads(streams_in[0..nfiles]);
            multi_reader.deinit();
        }

        while (true) {
            multi_reader.fill(64, .{ .duration = .{ .raw = .fromMilliseconds(cmd_read_poll_ms), .clock = .awake } }) catch |err| switch (err) {
                error.EndOfStream => break,
                error.Timeout => {
                    try proc.watch.check();
                    continue;
                },
                else => |e| return e,
            };
            if (capture_out and multi_reader.reader(0).buffered().len > cmd_output_limit) return error.StreamTooLong;
            var err_len: usize = 0;
            for (first_err..nfiles) |i| err_len += multi_reader.reader(i).buffered().len;
            if (err_len > cmd_output_limit) return error.StreamTooLong;
        }
        try multi_reader.checkAnyError();
        try proc.watch.check();

        if (capture_out) out.out = try multi_reader.toOwnedSlice(0);
        var err_buf: std.ArrayList(u8) = .empty;
        errdefer err_buf.deinit(alloc);
        for (first_err..nfiles) |i| {
            try err_buf.appendSlice(alloc, multi_reader.reader(i).buffered());
        }
        out.err = try err_buf.toOwnedSlice(alloc);
    }

    out.code = try proc.finish();
}

/// The `CmdProc` of each `os.Process`, by the id that the value holds. When an eval sweeps a value without its
/// `@deinit`, the cleanup that the VM runs removes the entry (`cl_vm_add_cleanup`).
var proc_table: std.AutoHashMapUnmanaged(u64, *CmdProc) = .empty;
var proc_table_lock: std.Io.Mutex = .init;
var proc_next_id: u64 = 1;

fn procLookup(id: i64) ?*CmdProc {
    const io = stdx.io();
    proc_table_lock.lockUncancelable(io);
    defer proc_table_lock.unlock(io);
    return proc_table.get(@bitCast(id));
}

/// Takes the entry of `id` out of the table and returns its command, which the caller destroys.
fn procTake(id: u64) ?*CmdProc {
    const io = stdx.io();
    proc_table_lock.lockUncancelable(io);
    defer proc_table_lock.unlock(io);
    const entry = proc_table.fetchRemove(id) orelse return null;
    return entry.value;
}

/// The cleanup of a `Process` whose value went away without its `@deinit`. `ctx` is the id of the `Process`.
fn procCleanup(ctx: ?*anyopaque) callconv(.c) void {
    const proc = procTake(@intFromPtr(ctx)) orelse return;
    proc.destroy();
}

/// Keeps a started command for a `Process` and returns its id.
fn procRegister(proc: *CmdProc, t: *C.Thread) !u64 {
    const io = stdx.io();
    const id = b: {
        proc_table_lock.lockUncancelable(io);
        defer proc_table_lock.unlock(io);
        const id = proc_next_id;
        try proc_table.put(std.heap.smp_allocator, id, proc);
        proc_next_id += 1;
        break :b id;
    };
    const vm = C.thread_vm(t);
    const cleanup_id = C.thread_add_cleanup(t, procCleanup, @ptrFromInt(id));
    if (cleanup_id == 0) {
        _ = procTake(id);
        return error.OutOfMemory;
    }
    proc.vm = vm;
    proc.cleanup_id = cleanup_id;
    return id;
}

/// Mirrored by `Process` in `os.cy`.
const ProcOp = enum(i64) {
    read_line = 0,
    read_all = 1,
    wait = 2,
    kill = 3,
    pid = 4,
};

/// `fn _proc_op(id int, op int) -> CmdRaw`. For `read_line`, `code` is 1 with a line in `out` and 0 at the end of
/// the output. For `wait`, `code` is the code of the command.
pub fn procOp(t: *C.Thread) anyerror!C.Ret {
    if (is_wasm) return C.thread_ret_panic(t, "This is not supported.");
    const ret = C.thread_ret(t, CmdRaw);
    const id = C.thread_int(t);
    const op: ProcOp = @enumFromInt(C.thread_int(t));

    var out: []const u8 = "";
    var code: i64 = 0;
    var fail: CmdFail = .none;
    if (procLookup(id)) |proc| {
        const res: anyerror!void = switch (op) {
            .read_line => if (proc.readLine()) |line| {
                if (line) |s| {
                    out = s;
                    code = 1;
                }
            } else |err| err,
            .read_all => if (proc.readAll()) |s| {
                out = s;
            } else |err| err,
            .wait => if (proc.drain()) |_| {
                if (proc.finish()) |c| code = c else |err| return procFail(t, ret, err);
            } else |err| err,
            .kill => proc.kill(),
            .pid => code = proc.pid,
        };
        res catch |err| return procFail(t, ret, err);
    } else {
        fail = .invalid_argument;
    }
    ret.* = .{ .out = C.str_init(t, out), .err = C.str_init(t, ""), .code = code, .fail = @intFromEnum(fail) };
    return C.RetOk;
}

fn procFail(t: *C.Thread, ret: *CmdRaw, err: anyerror) anyerror!C.Ret {
    if (err == error.OutOfMemory) return err;
    ret.* = .{ .out = C.str_init(t, ""), .err = C.str_init(t, ""), .code = 0, .fail = @intFromEnum(cmdFailFor(t, err)) };
    return C.RetOk;
}

/// `fn _fd_guard(fd int) -> int`. Adds a cleanup that closes the handle of a `File` or a `Dir`, and returns its id. A
/// panic, an interrupt or the end of the VM can sweep the value without its `@deinit`. Without the cleanup, the handle
/// would then stay open until the process ends.
pub fn fdGuard(t: *C.Thread) anyerror!C.Ret {
    const ret = C.thread_ret(t, i64);
    ret.* = fdGuardOn(t, C.thread_int(t));
    return C.RetOk;
}

/// `fn _fd_guard_for(dst Thread, fd int) -> int`. `fdGuard` for a value that `@send` makes for the thread `dst`. A
/// panic of `dst` runs the cleanup, and a panic of the thread that sends does not (N-126).
pub fn fdGuardFor(t: *C.Thread) anyerror!C.Ret {
    const ret = C.thread_ret(t, i64);
    const dst = C.thread_param(t, *C.Thread);
    ret.* = fdGuardOn(dst, C.thread_int(t));
    return C.RetOk;
}

fn fdGuardOn(owner: *C.Thread, fd: i64) i64 {
    if (is_wasm or fd < 0) return 0;
    // +1 so that the handle 0 is not a null context.
    return @bitCast(C.thread_add_cleanup(owner, fdCleanup, @ptrFromInt(@as(usize, @intCast(fd)) + 1)));
}

/// `fn _socket_guard(sock int) -> int`. `fdGuard` for a socket of `net` (N-257). It is apart from `fdGuard` because
/// Windows closes a `SOCKET` with `closesocket`.
pub fn socketGuard(t: *C.Thread) anyerror!C.Ret {
    const ret = C.thread_ret(t, i64);
    ret.* = socketGuardOn(t, C.thread_int(t));
    return C.RetOk;
}

/// `fn _socket_guard_for(dst Thread, sock int) -> int`. `fdGuardFor` for a socket.
pub fn socketGuardFor(t: *C.Thread) anyerror!C.Ret {
    const ret = C.thread_ret(t, i64);
    const dst = C.thread_param(t, *C.Thread);
    ret.* = socketGuardOn(dst, C.thread_int(t));
    return C.RetOk;
}

fn socketGuardOn(owner: *C.Thread, sock: i64) i64 {
    if (is_wasm or sock < 0) return 0;
    return @bitCast(C.thread_add_cleanup(owner, socketCleanup, @ptrFromInt(@as(usize, @intCast(sock)) + 1)));
}

/// `fn _fd_unguard(id int)` and `fn _socket_unguard(id int)`. Removes the cleanup of `_fd_guard` or `_socket_guard`, because the
/// handle is closed as usual.
pub fn fdUnguard(t: *C.Thread) anyerror!C.Ret {
    _ = C.thread_ret(t, void);
    const id = C.thread_int(t);
    C.vm_remove_cleanup(C.thread_vm(t), @bitCast(id));
    return C.RetOk;
}

fn fdCleanup(ctx: ?*anyopaque) callconv(.c) void {
    const handle = @intFromPtr(ctx) - 1;
    if (builtin.os.tag == .windows) {
        _ = std.os.windows.ntdll.NtClose(@ptrFromInt(handle));
    } else if (!is_wasm) {
        _ = std.posix.system.close(@intCast(handle));
    }
}

extern "ws2_32" fn closesocket(s: usize) callconv(.winapi) c_int;

fn socketCleanup(ctx: ?*anyopaque) callconv(.c) void {
    const sock = @intFromPtr(ctx) - 1;
    if (builtin.os.tag == .windows) {
        _ = closesocket(sock);
    } else if (!is_wasm) {
        _ = std.posix.system.close(@intCast(sock));
    }
}

/// `fn _proc_free(id int)`. The `@deinit` of a `Process`: stops what still runs and frees the command.
pub fn procFree(t: *C.Thread) anyerror!C.Ret {
    _ = C.thread_ret(t, void);
    const id = C.thread_int(t);
    if (is_wasm) return C.RetOk;
    const proc = procTake(@bitCast(id)) orelse return C.RetOk;
    if (proc.vm) |vm| C.vm_remove_cleanup(vm, proc.cleanup_id);
    proc.destroy();
    return C.RetOk;
}

/// `std.DynLib` wraps libc's `dlopen` handle only when it links a dynamic libc. A static musl build
/// gets `ElfDynLib`, which has no handle, so `RTLD_DEEPBIND` applies only to the libc case.
const dynlib_has_dl_handle = @hasField(@FieldType(std.DynLib, "inner"), "handle");

pub fn dlopen(path: []const u8) !dynlib.DynLib {
    if (builtin.target.os.tag == .linux and builtin.link_libc and dynlib_has_dl_handle) {
        const path_c = try std.posix.toPosixPath(path);
        // Place the lookup scope of the symbols in this library ahead of the global scope.
        const RTLD_DEEPBIND = 0x00008;
        var mode: u32 = @bitCast(std.c.RTLD{
            .LAZY = true,
        });
        mode |= RTLD_DEEPBIND;
        return dynlib.DynLib{
            .inner = .{
                .handle = std.c.dlopen(&path_c, @bitCast(mode)) orelse {
                    return error.FileNotFound;
                },
            },
        };
    } else {
        return dynlib.DynLib.open(path);
    }
}

// Standard input.

/// The bytes of stdin that were read and not yet given to the script. A process has one stdin, so every VM and
/// thread reads through this buffer. What one call read beyond its line stays for the next call (`os.read_line`, then
/// `os.stdin().read`). A call that is interrupted leaves what it read in the buffer.
const StdinBuf = struct {
    mutex: std.Io.Mutex = .init,
    pending: std.ArrayList(u8) = .empty,
    /// How far `pending` has been searched for a line break.
    scanned: usize = 0,
};
pub var stdin_buf: StdinBuf = .{};
/// The allocator of the buffer and of the texts it gives. They outlive any VM.
pub const stdin_alloc = if (is_wasm) std.heap.wasm_allocator else std.heap.smp_allocator;

/// Mirrored by `stdin_op` in `os.cy`.
const StdinOp = enum(i64) {
    read_line = 0,
    read_all = 1,
    read_password = 2,
    /// At most `n` bytes, for `File.read` of stdin. They come from what was read already, or else from one read. Empty
    /// at the end of the input.
    read = 3,
};

pub const ReadSome = enum { data, eof, interrupted, would_block };

/// Reads what stdin has into `stdin_buf.pending`. A POSIX stdin is polled so that the host can stop the VM while the
/// script waits (`cl_vm_interrupt`). Windows and wasm block in the read.
pub fn stdinReadSome(t: *C.Thread, nowait: bool) !ReadSome {
    const file = std.Io.File.stdin();
    if (comptime !is_wasm and builtin.os.tag != .windows) {
        if (nowait) {
            var fds = [_]std.posix.pollfd{.{ .fd = file.handle, .events = std.posix.POLL.IN, .revents = 0 }};
            const n = std.posix.poll(&fds, 0) catch 1;
            if (n == 0) return .would_block;
        }
        while (true) {
            if (C.thread_interrupted(t)) return .interrupted;
            var fds = [_]std.posix.pollfd{.{ .fd = file.handle, .events = std.posix.POLL.IN, .revents = 0 }};
            // If the wait itself fails, the read decides.
            const n = std.posix.poll(&fds, 100) catch 1;
            if (n > 0) break;
        }
    }
    if (comptime builtin.os.tag == .windows) {
        if (try consoleReadSome(t, file.handle)) |res| return res;
    }
    var chunk: [4096]u8 = undefined;
    const n = file.readStreaming(stdx.io(), &.{&chunk}) catch |err| switch (err) {
        error.EndOfStream => return .eof,
        else => return err,
    };
    if (n == 0) return .eof;
    try stdin_buf.pending.appendSlice(stdin_alloc, chunk[0..n]);
    return .data;
}

/// Windows: reads a console as UTF-16 (`ReadConsoleW`) and keeps it as UTF-8, whatever the input code page of the
/// console is. A `ReadFile` of a console gives the bytes of that code page, such as CP949 for Korean, which are not
/// UTF-8 (Rust and Python read a console this way too). `null` when stdin is not a console. A line that starts with
/// Ctrl-Z is the end of the input, as `ReadFile` has it. Half of a surrogate pair at the end of a read waits for the
/// other half, and becomes U+FFFD at the end of the input.
fn consoleReadSome(t: *C.Thread, h: std.os.windows.HANDLE) !?ReadSome {
    if (comptime builtin.os.tag != .windows) return null;
    var mode: u32 = 0;
    if (!win_console.GetConsoleMode(h, &mode).toBool()) return null;
    const line_input = mode & 0x0002 != 0;
    var wbuf: [2048]u16 = undefined;
    while (true) {
        var start: usize = 0;
        if (console_high) |hi| {
            wbuf[0] = hi;
            start = 1;
        }
        var got: u32 = 0;
        win_console.SetLastError(0);
        if (!win_console.ReadConsoleW(h, wbuf[start..].ptr, @intCast(wbuf.len - start), &got, null).toBool()) {
            return error.Unexpected;
        }
        if (got == 0) {
            // Ctrl-C at the prompt ends the read with nothing (`ERROR_OPERATION_ABORTED`). It is not the end of the
            // input: the console handler ends the program meanwhile, or an `os.Trap` takes the Ctrl-C and the prompt
            // reads on, as Rust does.
            if (win_console.GetLastError() == 995) {
                if (C.thread_interrupted(t)) return .interrupted;
                continue;
            }
            if (console_high != null) {
                console_high = null;
                try stdin_buf.pending.appendSlice(stdin_alloc, "\u{fffd}");
                return .data;
            }
            return .eof;
        }
        console_high = null;
        var units = wbuf[0 .. start + got];
        if (line_input and units[0] == 0x1a) return .eof;
        if (std.unicode.utf16IsHighSurrogate(units[units.len - 1])) {
            console_high = units[units.len - 1];
            units = units[0 .. units.len - 1];
            // Only the half came: the other half is read first.
            if (units.len == 0) continue;
        }
        // Each unit is at most 3 bytes, and a pair of them 4. A lone half becomes U+FFFD.
        var out: [wbuf.len * 3]u8 = undefined;
        var len: usize = 0;
        var i: usize = 0;
        while (i < units.len) : (i += 1) {
            const u = units[i];
            var cp: u21 = u;
            if (std.unicode.utf16IsHighSurrogate(u) and i + 1 < units.len and std.unicode.utf16IsLowSurrogate(units[i + 1])) {
                cp = 0x10000 + ((@as(u21, u) - 0xd800) << 10) + (units[i + 1] - 0xdc00);
                i += 1;
            } else if (std.unicode.utf16IsHighSurrogate(u) or std.unicode.utf16IsLowSurrogate(u)) {
                cp = 0xfffd;
            }
            len += std.unicode.utf8Encode(cp, out[len..]) catch unreachable;
        }
        try stdin_buf.pending.appendSlice(stdin_alloc, out[0..len]);
        return .data;
    }
}

/// The high half of a surrogate pair that ended a console read (`consoleReadSome`). The caller holds the stdin lock.
var console_high: ?u16 = null;

const win_console = struct {
    extern "kernel32" fn GetConsoleMode(h: std.os.windows.HANDLE, mode: *u32) callconv(.winapi) std.os.windows.BOOL;
    extern "kernel32" fn ReadConsoleW(h: std.os.windows.HANDLE, buf: [*]u16, n: u32, got: *u32, control: ?*anyopaque) callconv(.winapi) std.os.windows.BOOL;
    extern "kernel32" fn GetLastError() callconv(.winapi) u32;
    extern "kernel32" fn SetLastError(code: u32) callconv(.winapi) void;
};

/// Removes the first `n` bytes of `pending`.
pub fn stdinDrop(n: usize) void {
    const b = &stdin_buf;
    const rest = b.pending.items.len - n;
    std.mem.copyForwards(u8, b.pending.items[0..rest], b.pending.items[n..]);
    b.pending.items.len = rest;
    b.scanned = 0;
}

const StdinResult = struct {
    /// A line or the text, owned by the caller (`smp_allocator`). Null at the end of the input.
    text: ?[]u8 = null,
    fail: CmdFail = .none,
};

/// Returns the next line without its line break (`\n` or `\r\n`). The last line of the input can lack a line break.
fn stdinLine(t: *C.Thread, nowait: bool) StdinResult {
    const b = &stdin_buf;
    while (true) {
        if (std.mem.indexOfScalarPos(u8, b.pending.items, b.scanned, '\n')) |idx| {
            var end = idx;
            if (end > 0 and b.pending.items[end - 1] == '\r') end -= 1;
            const line = stdin_alloc.dupe(u8, b.pending.items[0..end]) catch return .{ .fail = .out_of_memory };
            stdinDrop(idx + 1);
            return .{ .text = line };
        }
        b.scanned = b.pending.items.len;
        const got = stdinReadSome(t, nowait) catch |err| return .{ .fail = cmdFailFor(t, err) };
        switch (got) {
            .data => {},
            .interrupted => return .{ .fail = cmdFailFor(t, error.CmdInterrupted) },
            .would_block => return .{ .fail = .would_block },
            .eof => {
                if (b.pending.items.len == 0) return .{};
                const line = stdin_alloc.dupe(u8, b.pending.items) catch return .{ .fail = .out_of_memory };
                stdinDrop(b.pending.items.len);
                return .{ .text = line };
            },
        }
    }
}

/// Returns the rest of the input.
fn stdinAll(t: *C.Thread, nowait: bool) StdinResult {
    const b = &stdin_buf;
    while (true) {
        const got = stdinReadSome(t, nowait) catch |err| return .{ .fail = cmdFailFor(t, err) };
        switch (got) {
            .data => {},
            .interrupted => return .{ .fail = cmdFailFor(t, error.CmdInterrupted) },
            .would_block => return .{ .fail = .would_block },
            .eof => {
                const text = stdin_alloc.dupe(u8, b.pending.items) catch return .{ .fail = .out_of_memory };
                stdinDrop(b.pending.items.len);
                return .{ .text = text };
            },
        }
    }
}

const has_termios = !is_wasm and builtin.os.tag != .windows;

/// The terminal settings to put back when a Ctrl-C ends the process while `read_password` has echo off.
var password_saved: if (has_termios) std.posix.termios else void = undefined;

fn passwordSigint(sig: std.posix.SIG) callconv(.c) void {
    if (comptime has_termios) {
        std.posix.tcsetattr(std.posix.STDIN_FILENO, .NOW, password_saved) catch {};
        var dfl: std.posix.Sigaction = .{ .handler = .{ .handler = std.posix.SIG.DFL }, .mask = std.posix.sigemptyset(), .flags = 0 };
        std.posix.sigaction(sig, &dfl, null);
        _ = std.c.raise(sig);
    }
}

const win = struct {
    const ENABLE_ECHO_INPUT: u32 = 0x0004;
    extern "kernel32" fn GetConsoleMode(h: std.os.windows.HANDLE, mode: *u32) callconv(.winapi) std.os.windows.BOOL;
    extern "kernel32" fn SetConsoleMode(h: std.os.windows.HANDLE, mode: u32) callconv(.winapi) std.os.windows.BOOL;
};

/// Reads a line with the echo of the terminal turned off. Without a terminal, it reads the line like `stdinLine`.
fn stdinPassword(t: *C.Thread) StdinResult {
    const handle = std.Io.File.stdin().handle;
    if (comptime has_termios) {
        const old = std.posix.tcgetattr(handle) catch return stdinLine(t, false);
        var quiet = old;
        quiet.lflag.ECHO = false;
        quiet.lflag.ECHONL = true;
        password_saved = old;
        // With a `Trap` of `interrupt`, a Ctrl-C does not end the process, and the echo comes back after the line.
        const trapped = b: {
            const io = stdx.io();
            trap_lock.lockUncancelable(io);
            defer trap_lock.unlock(io);
            break :b trap_refs[0] > 0;
        };
        var act: std.posix.Sigaction = .{ .handler = .{ .handler = passwordSigint }, .mask = std.posix.sigemptyset(), .flags = 0 };
        var prev_int: std.posix.Sigaction = undefined;
        if (!trapped) std.posix.sigaction(.INT, &act, &prev_int);
        defer if (!trapped) std.posix.sigaction(.INT, &prev_int, null);
        std.posix.tcsetattr(handle, .FLUSH, quiet) catch return stdinLine(t, false);
        defer std.posix.tcsetattr(handle, .FLUSH, old) catch {};
        return stdinLine(t, false);
    } else if (comptime builtin.os.tag == .windows) {
        var mode: u32 = 0;
        if (!win.GetConsoleMode(handle, &mode).toBool()) return stdinLine(t, false);
        _ = win.SetConsoleMode(handle, mode & ~win.ENABLE_ECHO_INPUT);
        defer _ = win.SetConsoleMode(handle, mode);
        const res = stdinLine(t, false);
        // The console does not echo the Enter either.
        std.Io.File.stdout().writeStreamingAll(stdx.io(), "\r\n") catch {};
        return res;
    } else {
        return stdinLine(t, false);
    }
}

/// `fn _stdin_op(op int, n int) -> CmdRaw`. `code` is 1 with a text in `out`, 0 at the end of the input.
/// `fail` is a `CmdFail`: `interrupted` (11) when the checkpoint of `t` stops it, so the script calls again.
pub fn stdinOp(t: *C.Thread) anyerror!C.Ret {
    const ret = C.thread_ret(t, CmdRaw);
    const op_flags = C.thread_int(t);
    const n = C.thread_int(t);
    // 16: in a fiber, return `would_block` instead of waiting for stdin.
    const nowait = op_flags & 16 != 0;
    const op_n = op_flags & ~@as(i64, 16);
    if (op_n < 0 or op_n > @intFromEnum(StdinOp.read)) return C.thread_ret_panic(t, "Unknown op.");
    const op: StdinOp = @enumFromInt(op_n);

    if (nowait) {
        if (!stdin_buf.mutex.tryLock()) {
            ret.* = .{ .out = C.str_init(t, ""), .err = C.str_init(t, ""), .code = 0, .fail = @intFromEnum(CmdFail.stdin_busy) };
            return C.RetOk;
        }
    } else {
        stdin_buf.mutex.lockUncancelable(stdx.io());
    }
    const res: StdinResult = switch (op) {
        .read_line => stdinLine(t, nowait),
        .read_all => stdinAll(t, nowait),
        .read_password => stdinPassword(t),
        .read => b: {
            const b = &stdin_buf;
            if (b.pending.items.len == 0) {
                const got = stdinReadSome(t, nowait) catch |err| break :b .{ .fail = cmdFailFor(t, err) };
                if (got == .interrupted) break :b .{ .fail = cmdFailFor(t, error.CmdInterrupted) };
                if (got == .would_block) break :b .{ .fail = .would_block };
            }
            const len = @min(@as(usize, @intCast(@max(n, 0))), b.pending.items.len);
            const text = stdin_alloc.dupe(u8, b.pending.items[0..len]) catch break :b .{ .fail = .out_of_memory };
            stdinDrop(len);
            break :b .{ .text = text };
        },
    };
    stdin_buf.mutex.unlock(stdx.io());

    defer if (res.text) |text| stdin_alloc.free(text);
    ret.* = .{
        .out = C.str_init(t, res.text orelse ""),
        .err = C.str_init(t, ""),
        .code = if (res.text != null) 1 else 0,
        .fail = @intFromEnum(res.fail),
    };
    return C.RetOk;
}

/// `fn _hostname() -> str`: the name of this computer, or `''` where the system cannot tell (Windows reads
/// `COMPUTERNAME` in `os.cy`).
pub fn hostname(t: *C.Thread) anyerror!C.Ret {
    const ret = C.thread_ret(t, C.str);
    if (comptime is_wasm or builtin.os.tag == .windows) {
        ret.* = C.str_init(t, "");
        return C.RetOk;
    }
    if (builtin.link_libc) {
        // Zig's HOST_NAME_MAX for macOS is 72, which is shorter than the names that the system allows. So ask libc with
        // a buffer of 256.
        var buf: [256]u8 = undefined;
        if (std.c.gethostname(&buf, buf.len) != 0) {
            ret.* = C.str_init(t, "");
            return C.RetOk;
        }
        ret.* = C.str_init(t, std.mem.sliceTo(&buf, 0));
        return C.RetOk;
    }
    var buf: [std.posix.HOST_NAME_MAX]u8 = undefined;
    const name = std.posix.gethostname(&buf) catch "";
    ret.* = C.str_init(t, name);
    return C.RetOk;
}

/// `fn _restore_terminal()`: puts back a terminal that `term.raw` set, before `os.exit`.
fn restoreTerminal(t: *C.Thread) anyerror!C.Ret {
    _ = C.thread_ret(t, void);
    os_keys.restoreTerminal();
    return C.RetOk;
}

/// `fn _is_terminal(handle int) -> bool`: whether the handle is a terminal (a console on Windows).
pub fn isTerminal(t: *C.Thread) anyerror!C.Ret {
    const ret = C.thread_ret(t, bool);
    const handle = C.thread_int(t);
    if (comptime is_wasm) {
        ret.* = false;
        return C.RetOk;
    }
    const file: std.Io.File = .{ .handle = if (builtin.os.tag == .windows) @ptrFromInt(@as(usize, @bitCast(handle))) else @intCast(handle), .flags = .{ .nonblocking = false } };
    ret.* = file.isTty(stdx.io()) catch false;
    return C.RetOk;
}

// ---- Signals (`os.trap`) ----

/// The signals that a `Trap` can catch, in the order of `Signal` in `os.cy`.
const trap_signals = if (is_wasm or builtin.os.tag == .windows) [_]u8{} else [_]std.posix.SIG{
    .INT, .TERM, .HUP, .QUIT, .USR1, .USR2, .WINCH,
};
const trap_signal_count = 7;
comptime {
    if (trap_signals.len != 0 and trap_signals.len != trap_signal_count) @compileError("trap_signals");
}

/// How many times each signal came since the process started. The handler only adds to it.
var trap_counts: [trap_signal_count]std.atomic.Value(u32) = @splat(.init(0));
/// How many `Trap`s catch each signal. `trap_prev` holds the action that was there before the first of them. Both are
/// guarded by `trap_lock`.
var trap_refs: [trap_signal_count]u32 = @splat(0);
var trap_prev: if (trap_signals.len > 0) [trap_signal_count]std.posix.Sigaction else void = undefined;
var trap_lock: std.Io.Mutex = .init;
/// Whether a `Trap` catches each signal, for the handler, which cannot take `trap_lock`.
var trap_catching: [trap_signal_count]std.atomic.Value(u32) = @splat(.init(0));
/// What needs the handler of each signal: the `Trap`s that catch it (one use while there are any) and the raw mode of
/// `term` (`os_keys.zig`) for the first four. One handler serves both, so that they can start and end in any order:
/// `trap_prev` holds the action from before the first use, and the last use puts it back. Guarded by `trap_lock`.
var sig_users: [trap_signal_count]u32 = @splat(0);

/// Whether a `Trap` catches `Signal` `i`: then a Ctrl-C does not end the process, and raw mode stays.
pub fn trapCatches(i: usize) bool {
    if (i >= trap_signal_count) return false;
    return trap_catching[i].load(.acquire) > 0;
}

/// Adds or removes a use of the handler of signal `i`. The caller holds `trap_lock`.
fn sigUse(i: usize, add: bool) void {
    if (comptime trap_signals.len == 0) return;
    if (add) {
        sig_users[i] += 1;
        if (sig_users[i] != 1) return;
        std.posix.sigaction(trap_signals[i], null, &trap_prev[i]);
        // With `RESTART`, a read or a wait of the script goes on after the signal instead of failing.
        var act: std.posix.Sigaction = .{
            .handler = .{ .handler = signalHandler },
            .mask = std.posix.sigemptyset(),
            .flags = std.posix.SA.RESTART,
        };
        std.posix.sigaction(trap_signals[i], &act, null);
    } else {
        sig_users[i] -= 1;
        if (sig_users[i] != 0) return;
        std.posix.sigaction(trap_signals[i], &trap_prev[i], null);
    }
}

/// Adds or removes the use of the raw mode of `term`: SIGINT, SIGTERM, SIGHUP and SIGQUIT put the terminal back
/// before they end the process.
pub fn rawSignalsUse(add: bool) void {
    if (comptime trap_signals.len == 0) return;
    const io = stdx.io();
    trap_lock.lockUncancelable(io);
    defer trap_lock.unlock(io);
    for (0..4) |i| sigUse(i, add);
}

const TrapState = struct {
    mask: u32,
    /// The count of each signal that this `Trap` has seen.
    seen: [trap_signal_count]u32,
    vm: ?*C.VM,
    cleanup_id: u64,
};

var trap_table: std.AutoHashMapUnmanaged(usize, *TrapState) = .empty;
var trap_next_id: usize = 1;

/// The handler of the signals of `trap_signals`. A `Trap` that catches the signal counts it. Otherwise the action from
/// before goes on: a handler of the host is called, an ignored signal stays ignored, and the default action ends the
/// process after the raw mode of `term` puts the terminal back.
fn signalHandler(sig: std.posix.SIG) callconv(.c) void {
    if (comptime trap_signals.len == 0) return;
    const saved_errno = std.c._errno().*;
    defer std.c._errno().* = saved_errno;
    for (trap_signals, 0..) |s, i| {
        if (s != sig) continue;
        if (trap_catching[i].load(.acquire) > 0) {
            _ = trap_counts[i].fetchAdd(1, .monotonic);
            return;
        }
        const prev = trap_prev[i];
        if (prev.handler.handler == std.posix.SIG.IGN) return;
        if (prev.handler.handler != std.posix.SIG.DFL) {
            // A handler of the host. One that takes `siginfo_t` cannot be called with this signature.
            if (prev.flags & std.posix.SA.SIGINFO == 0) {
                if (prev.handler.handler) |f| f(sig);
            }
            return;
        }
        os_keys.restoreForSignal();
        var dfl: std.posix.Sigaction = .{ .handler = .{ .handler = std.posix.SIG.DFL }, .mask = std.posix.sigemptyset(), .flags = 0 };
        std.posix.sigaction(sig, &dfl, null);
        _ = std.c.raise(sig);
        return;
    }
}

/// Windows: Ctrl-C and Ctrl-Break are `Signal.interrupt`.
fn trapConsoleHandler(kind: u32) callconv(.winapi) std.os.windows.BOOL {
    if (kind == 0 or kind == 1) {
        _ = trap_counts[0].fetchAdd(1, .monotonic);
        return .TRUE;
    }
    return .FALSE;
}

const win_signal = struct {
    extern "kernel32" fn SetConsoleCtrlHandler(handler: ?*const fn (u32) callconv(.winapi) std.os.windows.BOOL, add: std.os.windows.BOOL) callconv(.winapi) std.os.windows.BOOL;
    extern "kernel32" fn OpenProcess(access: u32, inherit: std.os.windows.BOOL, pid: u32) callconv(.winapi) ?std.os.windows.HANDLE;
    extern "kernel32" fn TerminateProcess(h: std.os.windows.HANDLE, code: u32) callconv(.winapi) std.os.windows.BOOL;
    extern "kernel32" fn CloseHandle(h: std.os.windows.HANDLE) callconv(.winapi) std.os.windows.BOOL;
    extern "kernel32" fn GetLastError() callconv(.winapi) u32;
};

/// Counts one more `Trap` for each signal of `mask`, or one less when `add` is false. The first `Trap` of a signal sets
/// the handler, and the end of the last one restores the previous action. The caller holds `trap_lock`.
fn trapRetain(mask: u32, add: bool) void {
    for (0..trap_signal_count) |i| {
        if (mask & (@as(u32, 1) << @intCast(i)) == 0) continue;
        if (add) {
            trap_refs[i] += 1;
            if (trap_refs[i] != 1) continue;
        } else {
            trap_refs[i] -= 1;
            if (trap_refs[i] != 0) continue;
        }
        trap_catching[i].store(trap_refs[i], .release);
        if (comptime builtin.os.tag == .windows) {
            if (i == 0) _ = win_signal.SetConsoleCtrlHandler(trapConsoleHandler, if (add) .TRUE else .FALSE);
        } else {
            sigUse(i, add);
        }
    }
}

/// `fn _trap_new(mask int) -> int`: catches the signals of `mask` (bit `i` for case `i` of `Signal`) and returns the
/// id of the `Trap`. A signal that came before is not caught.
pub fn trapNew(t: *C.Thread) anyerror!C.Ret {
    const ret = C.thread_ret(t, i64);
    const mask: u32 = @truncate(@as(u64, @bitCast(C.thread_int(t))));
    const state = try std.heap.c_allocator.create(TrapState);
    errdefer std.heap.c_allocator.destroy(state);
    state.* = .{ .mask = mask, .seen = undefined, .vm = null, .cleanup_id = 0 };
    const io = stdx.io();
    trap_lock.lockUncancelable(io);
    defer trap_lock.unlock(io);
    const id = trap_next_id;
    try trap_table.put(std.heap.c_allocator, id, state);
    trap_next_id += 1;
    // Read the counts before the handler is set, so that a signal between the two is caught and not lost.
    for (&state.seen, &trap_counts) |*s, *n| s.* = n.load(.monotonic);
    trapRetain(mask, true);
    state.vm = C.thread_vm(t);
    state.cleanup_id = C.thread_add_cleanup(t, trapCleanup, @ptrFromInt(id));
    ret.* = @intCast(id);
    return C.RetOk;
}

fn trapTake(id: usize) ?*TrapState {
    const io = stdx.io();
    trap_lock.lockUncancelable(io);
    defer trap_lock.unlock(io);
    const entry = trap_table.fetchRemove(id) orelse return null;
    trapRetain(entry.value.mask, false);
    return entry.value;
}

/// The cleanup of a `Trap` that went away without its `@deinit` (a panic, an interrupt, the end of the VM).
fn trapCleanup(ctx: ?*anyopaque) callconv(.c) void {
    const state = trapTake(@intFromPtr(ctx)) orelse return;
    std.heap.c_allocator.destroy(state);
}

/// `fn _trap_free(id int)`: the `@deinit` of a `Trap`. The signals then act as they did before the `Trap`.
pub fn trapFree(t: *C.Thread) anyerror!C.Ret {
    _ = C.thread_ret(t, void);
    const id = std.math.cast(usize, C.thread_int(t)) orelse return C.RetOk;
    const state = trapTake(id) orelse return C.RetOk;
    if (state.vm) |vm| C.vm_remove_cleanup(vm, state.cleanup_id);
    std.heap.c_allocator.destroy(state);
    return C.RetOk;
}

/// Returns the case of the first signal of `state` that came since the last look, or -1.
fn trapPoll(state: *TrapState) i64 {
    for (0..trap_signal_count) |i| {
        if (state.mask & (@as(u32, 1) << @intCast(i)) == 0) continue;
        const n = trap_counts[i].load(.monotonic);
        if (n != state.seen[i]) {
            // Count one signal at a time, so that a signal that came twice is caught twice.
            state.seen[i] +%= 1;
            return @intCast(i);
        }
    }
    return -1;
}

/// `fn _trap_wait(id int, ms int) -> int`: waits up to `ms` milliseconds (forever when negative) for a signal of the
/// `Trap`. With `ms` 0 it only looks. Returns the case of the signal, or:
/// - -1 when the time passed
/// - -2 when the host asked the VM to stop (the script calls again and its checkpoint stops it)
/// - -3 when the `Trap` is gone
pub fn trapWait(t: *C.Thread) anyerror!C.Ret {
    const ret = C.thread_ret(t, i64);
    const id = std.math.cast(usize, C.thread_int(t)) orelse 0;
    const ms = C.thread_int(t);
    const io = stdx.io();
    const deadline: ?std.Io.Timestamp = if (ms >= 0)
        std.Io.Timestamp.now(io, .awake).addDuration(.fromMilliseconds(ms))
    else
        null;
    while (true) {
        // Look the state up again each time under the lock, because a cleanup on another thread (a panic of the main
        // thread) can free it while this waits (N-60).
        const got = b: {
            trap_lock.lockUncancelable(io);
            defer trap_lock.unlock(io);
            const state = trap_table.get(id) orelse {
                ret.* = -3;
                return C.RetOk;
            };
            break :b trapPoll(state);
        };
        if (got >= 0) {
            ret.* = got;
            return C.RetOk;
        }
        if (C.thread_interrupted(t)) {
            ret.* = -2;
            return C.RetOk;
        }
        var step: i64 = 20;
        if (deadline) |d| {
            const left = std.Io.Timestamp.now(io, .awake).durationTo(d).toMilliseconds();
            if (left <= 0) {
                ret.* = -1;
                return C.RetOk;
            }
            step = @min(step, left);
        }
        std.Io.sleep(io, .fromMilliseconds(step), .awake) catch {};
    }
}

/// `fn _pid() -> int`: the id of this process, or 0 where there is none (wasm).
pub fn pid(t: *C.Thread) anyerror!C.Ret {
    const ret = C.thread_ret(t, i64);
    if (comptime is_wasm) {
        ret.* = 0;
    } else if (comptime builtin.os.tag == .windows) {
        ret.* = std.os.windows.GetCurrentProcessId();
    } else if (comptime builtin.link_libc) {
        ret.* = std.c.getpid();
    } else {
        ret.* = std.os.linux.getpid();
    }
    return C.RetOk;
}

/// `fn _send_signal(pid int, sig int) -> int`: sends case `sig` of `Signal` to the process `pid` (1 to 2^31 - 1, which
/// `os.cy` checks). Returns 0 on success, or:
/// - the `errno` or Windows error
/// - -1 for a signal that the system cannot send (Windows sends only `terminate`)
/// - -2 on Windows when there is no such process
pub fn sendSignal(t: *C.Thread) anyerror!C.Ret {
    const ret = C.thread_ret(t, i64);
    const target = C.thread_int(t);
    const sig: usize = @intCast(C.thread_int(t));
    if (comptime is_wasm) {
        ret.* = -1;
    } else if (comptime builtin.os.tag == .windows) {
        if (sig != 1) {
            ret.* = -1;
            return C.RetOk;
        }
        const PROCESS_TERMINATE = 0x0001;
        const h = win_signal.OpenProcess(PROCESS_TERMINATE, .FALSE, @intCast(target)) orelse {
            const code = win_signal.GetLastError();
            // A process id that names no process gets ERROR_INVALID_PARAMETER.
            ret.* = if (code == 87) -2 else code;
            return C.RetOk;
        };
        defer _ = win_signal.CloseHandle(h);
        // 143 is the exit code that a shell gives a process that SIGTERM ended.
        ret.* = if (win_signal.TerminateProcess(h, 143).toBool()) 0 else win_signal.GetLastError();
    } else {
        const rc = std.posix.system.kill(@intCast(target), trap_signals[sig]);
        ret.* = switch (std.posix.errno(rc)) {
            .SUCCESS => 0,
            else => |e| @intFromEnum(e),
        };
    }
    return C.RetOk;
}
