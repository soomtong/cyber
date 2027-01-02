//! `os.Pty` on Windows: a pseudo console (ConPTY, Windows 10 1809 and later). `docs/decisions/project_os_pty.md`.
//!
//! The program runs attached to a pseudo console that `CreatePseudoConsole` makes on two pipes. A thread reads the
//! output pipe into a buffer, because an anonymous pipe cannot be waited on, and the reads take from the buffer.
//! The output pipe does not end when the program ends: the console host keeps it open until `ClosePseudoConsole`.
//! So a read that finds the buffer empty after the program ended closes the pseudo console, which ends the pipe.

const std = @import("std");
const builtin = @import("builtin");
const stdx = @import("stdx");
const C = @import("../capi.zig");
const os = @import("os.zig");

const windows = std.os.windows;
const HANDLE = windows.HANDLE;
const BOOL = windows.BOOL;
const gpa = std.heap.c_allocator;

/// One read returns at most this many bytes.
const read_chunk = 64 * 1024;
/// One write writes at most this many bytes.
const write_part = 4 * 1024;
/// The reader thread stops reading while the buffer holds this much, as `read_all` returns at most this much.
const buffer_max = 10 * 1024 * 1024;

const COORD = extern struct { X: i16, Y: i16 };
const HPCON = *anyopaque;
const PROCESS_INFORMATION = extern struct {
    hProcess: HANDLE,
    hThread: HANDLE,
    dwProcessId: u32,
    dwThreadId: u32,
};
const STARTUPINFOEXW = extern struct {
    StartupInfo: windows.STARTUPINFOW,
    lpAttributeList: ?*anyopaque,
};

const EXTENDED_STARTUPINFO_PRESENT: u32 = 0x00080000;
const CREATE_UNICODE_ENVIRONMENT: u32 = 0x00000400;
const STARTF_USESTDHANDLES: u32 = 0x00000100;
const PROC_THREAD_ATTRIBUTE_PSEUDOCONSOLE: usize = 0x00020016;
const WAIT_OBJECT_0: u32 = 0;
const ERROR_FILE_NOT_FOUND: u32 = 2;
const ERROR_PATH_NOT_FOUND: u32 = 3;
const ERROR_ACCESS_DENIED: u32 = 5;
const ERROR_NOT_ENOUGH_MEMORY: u32 = 8;
const ERROR_DIRECTORY: u32 = 267;
const ERROR_BAD_EXE_FORMAT: u32 = 193;
const ERROR_FILENAME_EXCED_RANGE: u32 = 206;

extern "kernel32" fn CreatePipe(read: *HANDLE, write: *HANDLE, attrs: ?*anyopaque, size: u32) callconv(.winapi) BOOL;
extern "kernel32" fn CloseHandle(h: HANDLE) callconv(.winapi) BOOL;
extern "kernel32" fn ReadFile(h: HANDLE, buf: [*]u8, len: u32, read: ?*u32, overlapped: ?*anyopaque) callconv(.winapi) BOOL;
extern "kernel32" fn WriteFile(h: HANDLE, buf: [*]const u8, len: u32, written: ?*u32, overlapped: ?*anyopaque) callconv(.winapi) BOOL;
extern "kernel32" fn GetLastError() callconv(.winapi) u32;
extern "kernel32" fn WaitForSingleObject(h: HANDLE, ms: u32) callconv(.winapi) u32;
extern "kernel32" fn GetExitCodeProcess(h: HANDLE, code: *u32) callconv(.winapi) BOOL;
extern "kernel32" fn TerminateProcess(h: HANDLE, code: u32) callconv(.winapi) BOOL;
extern "kernel32" fn CreateEventW(attrs: ?*anyopaque, manual: BOOL, initial: BOOL, name: ?[*:0]const u16) callconv(.winapi) ?HANDLE;
extern "kernel32" fn SetEvent(h: HANDLE) callconv(.winapi) BOOL;
extern "kernel32" fn ResetEvent(h: HANDLE) callconv(.winapi) BOOL;
extern "kernel32" fn Sleep(ms: u32) callconv(.winapi) void;
extern "kernel32" fn GetModuleHandleW(name: [*:0]const u16) callconv(.winapi) ?*anyopaque;
extern "kernel32" fn GetProcAddress(module: *anyopaque, name: [*:0]const u8) callconv(.winapi) ?*anyopaque;
extern "kernel32" fn InitializeProcThreadAttributeList(list: ?*anyopaque, count: u32, flags: u32, size: *usize) callconv(.winapi) BOOL;
extern "kernel32" fn UpdateProcThreadAttribute(list: *anyopaque, flags: u32, attr: usize, value: ?*anyopaque, size: usize, prev: ?*anyopaque, ret_size: ?*usize) callconv(.winapi) BOOL;
extern "kernel32" fn DeleteProcThreadAttributeList(list: *anyopaque) callconv(.winapi) void;
extern "kernel32" fn SetConsoleCtrlHandler(handler: ?*const anyopaque, add: BOOL) callconv(.winapi) BOOL;
extern "kernel32" fn SetLastError(code: u32) callconv(.winapi) void;
extern "kernel32" fn CreateProcessW(
    app: ?[*:0]const u16,
    cmdline: ?[*:0]u16,
    proc_attrs: ?*anyopaque,
    thread_attrs: ?*anyopaque,
    inherit: BOOL,
    flags: u32,
    env: ?*anyopaque,
    cwd: ?[*:0]const u16,
    startup: *STARTUPINFOEXW,
    info: *PROCESS_INFORMATION,
) callconv(.winapi) BOOL;

const CreatePseudoConsoleFn = *const fn (size: COORD, in: HANDLE, out: HANDLE, flags: u32, pc: *HPCON) callconv(.winapi) i32;
const ResizePseudoConsoleFn = *const fn (pc: HPCON, size: COORD) callconv(.winapi) i32;
const ClosePseudoConsoleFn = *const fn (pc: HPCON) callconv(.winapi) void;

/// The ConPTY functions, looked up at run time so that an older Windows gets `error.Unsupported` instead of a program
/// that does not start.
const Api = struct {
    create: CreatePseudoConsoleFn,
    resize: ResizePseudoConsoleFn,
    close: ClosePseudoConsoleFn,
};

fn api() ?Api {
    const k32 = GetModuleHandleW(std.unicode.utf8ToUtf16LeStringLiteral("kernel32.dll")) orelse return null;
    const create = GetProcAddress(k32, "CreatePseudoConsole") orelse return null;
    const resize = GetProcAddress(k32, "ResizePseudoConsole") orelse return null;
    const close = GetProcAddress(k32, "ClosePseudoConsole") orelse return null;
    return .{ .create = @ptrCast(create), .resize = @ptrCast(resize), .close = @ptrCast(close) };
}

const Pty = struct {
    api: Api,
    /// The pseudo console, until a read after the end of the program or `destroy` closes it.
    pc: ?HPCON,
    /// The end of the input pipe that this process writes.
    input: HANDLE,
    /// The end of the output pipe that the reader thread reads.
    output: HANDLE,
    process: HANDLE,
    pid: u32,
    reader: ?std.Thread = null,
    /// Set before the pseudo console closes. The reader thread then no longer waits for room in a full buffer but
    /// drops what does not fit, so that the console host can write its last output and end. Otherwise
    /// `ClosePseudoConsole` of an older Windows, or the join of the reader, would wait forever.
    closing: std.atomic.Value(bool) = .init(false),

    /// `lock` guards `buf`, `head` and `eof`, which the reader thread fills.
    lock: std.Io.Mutex = .init,
    buf: std.ArrayList(u8) = .empty,
    head: usize = 0,
    eof: bool = false,
    /// Set while `buf` holds bytes that were not read or `eof` is set, for a read that waits.
    ready: HANDLE,

    code: ?i64 = null,
    deadline: ?std.Io.Clock.Timestamp = null,
    timed_out: bool = false,
    vm: ?*C.VM = null,
    cleanup_id: u64 = 0,

    fn running(p: *Pty) bool {
        if (p.code != null) return false;
        if (WaitForSingleObject(p.process, 0) == WAIT_OBJECT_0) {
            var code: u32 = 0;
            p.code = if (GetExitCodeProcess(p.process, &code).toBool()) code else 1;
            return false;
        }
        return true;
    }

    /// Closes the pseudo console. The programs still attached to it are ended, and the console host closes its end of
    /// the output pipe, so the reader thread sees the end. The reader thread keeps reading meanwhile, which a console
    /// host of an older Windows waits for.
    fn closeConsole(p: *Pty) void {
        p.closing.store(true, .release);
        if (p.pc) |pc| {
            p.api.close(pc);
            p.pc = null;
        }
    }

    fn destroy(p: *Pty) void {
        if (p.running()) _ = TerminateProcess(p.process, 1);
        // Without a reader thread nobody reads the output, so it closes first, for `ClosePseudoConsole`.
        if (p.reader == null) _ = CloseHandle(p.output);
        p.closeConsole();
        _ = CloseHandle(p.input);
        if (p.reader) |th| {
            th.join();
            _ = CloseHandle(p.output);
        }
        _ = CloseHandle(p.process);
        _ = CloseHandle(p.ready);
        p.buf.deinit(gpa);
        gpa.destroy(p);
    }
};

fn readerMain(p: *Pty) void {
    const io = stdx.io();
    var chunk: [read_chunk]u8 = undefined;
    while (true) {
        // A full buffer waits for the reads. The console host then waits too, and so does the program. Not once the
        // pseudo console closes: see `closing`.
        while (!p.closing.load(.acquire)) {
            p.lock.lockUncancelable(io);
            const held = p.buf.items.len - p.head;
            p.lock.unlock(io);
            if (held < buffer_max) break;
            Sleep(10);
        }
        var n: u32 = 0;
        const ok = ReadFile(p.output, &chunk, chunk.len, &n, null).toBool();
        p.lock.lockUncancelable(io);
        defer p.lock.unlock(io);
        // Only a failed read is the end: a write of 0 bytes to the pipe reads as 0 bytes.
        if (!ok) {
            p.eof = true;
            _ = SetEvent(p.ready);
            return;
        }
        if (n == 0) continue;
        // While the pseudo console closes, what does not fit is dropped.
        if (p.buf.items.len - p.head >= buffer_max) continue;
        // The bytes that were read go first, so that the list holds no more than the cap.
        if (p.head > 0) {
            const rest = p.buf.items[p.head..];
            std.mem.copyForwards(u8, p.buf.items[0..rest.len], rest);
            p.buf.shrinkRetainingCapacity(rest.len);
            p.head = 0;
        }
        // Without memory the chunk is dropped, and the pipe is still read to its end.
        p.buf.appendSlice(gpa, chunk[0..n]) catch continue;
        _ = SetEvent(p.ready);
    }
}

/// `CreateProcessW` for the program of a pseudo console. A program takes from this process whether Ctrl-C is ignored
/// (bit 0 of `ConsoleFlags`), which is set in a process that was started in a new process group or below one that
/// called `SetConsoleCtrlHandler(NULL, TRUE)`: a CI runner, a job in the background, some editors. The pseudo console
/// is a new terminal, where Ctrl-C should reach the program as in a new window, so the flag is cleared for the start and
/// set again after it, as the POSIX start puts the signals of the program back to their defaults. Another program that
/// this process starts meanwhile does not ignore Ctrl-C either. This process still ignores a Ctrl-C that comes
/// meanwhile: a handler that takes it is added first, and it also hides it from `os.trap`, whose handler runs after the
/// last added one. Handlers are not inherited, so the program does get Ctrl-C. The last error is that of
/// `CreateProcessW`.
fn createProgram(exe: [*:0]const u16, cmdline: [*:0]u16, env: ?*anyopaque, cwd: ?[*:0]const u16, si: *STARTUPINFOEXW,
    pi: *PROCESS_INFORMATION) bool
{
    const io = stdx.io();
    ctrl_c_lock.lockUncancelable(io);
    defer ctrl_c_lock.unlock(io);
    // Cleared only when the handler could be added, so that a Ctrl-C meanwhile cannot end this process.
    const ignores = windows.peb().ProcessParameters.ConsoleFlags & 1 != 0 and
        SetConsoleCtrlHandler(@ptrCast(&takeCtrlC), .TRUE) != .FALSE;
    if (ignores) _ = SetConsoleCtrlHandler(null, .FALSE);
    const ok = CreateProcessW(exe, cmdline, null, null, .FALSE, EXTENDED_STARTUPINFO_PRESENT | CREATE_UNICODE_ENVIRONMENT,
        env, cwd, si, pi) != .FALSE;
    const code = GetLastError();
    if (ignores) {
        _ = SetConsoleCtrlHandler(null, .TRUE);
        _ = SetConsoleCtrlHandler(@ptrCast(&takeCtrlC), .FALSE);
    }
    SetLastError(code);
    return ok;
}

/// Takes a Ctrl-C (`CTRL_C_EVENT`) while `createProgram` cleared the flag, as the flag would. The other events go on to
/// the next handler.
fn takeCtrlC(event: u32) callconv(.winapi) BOOL {
    return if (event == 0) .TRUE else .FALSE;
}

var table: std.AutoHashMapUnmanaged(usize, *Pty) = .empty;
var next_id: usize = 1;
var table_lock: std.Io.Mutex = .init;
/// Held while a start clears and sets again the Ctrl-C flag of this process (`createProgram`).
var ctrl_c_lock: std.Io.Mutex = .init;

fn get(id_n: i64) ?*Pty {
    const id = std.math.cast(usize, id_n) orelse return null;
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

fn cleanup(ctx: ?*anyopaque) callconv(.c) void {
    const p = take(@intFromPtr(ctx)) orelse return;
    p.destroy();
}

fn ret(t: *C.Thread, out: []const u8, code: i64, fail: os.CmdFail) void {
    const r = C.thread_ret(t, os.CmdRaw);
    r.* = .{ .out = C.str_init(t, out), .err = C.str_init(t, ""), .code = code, .fail = @intFromEnum(fail) };
}

fn failWith(fail: *os.CmdFail, f: os.CmdFail) error{Fail} {
    fail.* = f;
    return error.Fail;
}

fn failOfLastError() os.CmdFail {
    return failOfError(GetLastError());
}

fn failOfError(code: u32) os.CmdFail {
    return switch (code) {
        ERROR_FILENAME_EXCED_RANGE => .too_big,
        ERROR_FILE_NOT_FOUND, ERROR_PATH_NOT_FOUND => .not_found,
        ERROR_ACCESS_DENIED => .permission_denied,
        ERROR_NOT_ENOUGH_MEMORY => .out_of_memory,
        ERROR_DIRECTORY => .not_a_directory,
        ERROR_BAD_EXE_FORMAT => .invalid_argument,
        else => .unknown,
    };
}

fn overTime(p: *Pty) bool {
    if (p.timed_out) return true;
    const deadline = p.deadline orelse return false;
    if (std.Io.Clock.Timestamp.now(stdx.io(), .awake).compare(.lt, deadline)) return false;
    // A program that ended before its time stays ended. Its output ends when the pseudo console closes, which the
    // reader thread sees a little later.
    if (!p.running()) {
        const io = stdx.io();
        p.lock.lockUncancelable(io);
        const eof = p.eof;
        p.lock.unlock(io);
        if (eof or p.pc == null) return false;
    }
    p.timed_out = true;
    if (p.running()) _ = TerminateProcess(p.process, 1);
    p.closeConsole();
    return true;
}

/// Whether `path` ends with an extension that `CreateProcessW` runs by itself.
fn runsByItself(path: []const u8) bool {
    const ext = std.fs.path.extension(path);
    return std.ascii.eqlIgnoreCase(ext, ".exe") or std.ascii.eqlIgnoreCase(ext, ".com");
}

/// The command line of `argv` as the C runtime of the program splits it (`CommandLineToArgvW`). The same rules as
/// Zig's `spawn`: the first argument cannot have a `"`, and the others are quoted when they are empty or have a space,
/// a tab, a control character or a `"`.
fn commandLine(arena: std.mem.Allocator, argv: []const []const u8) ![:0]u16 {
    var buf: std.ArrayList(u8) = .empty;
    const arg0 = argv[0];
    var quote = arg0.len == 0;
    for (arg0) |c| {
        if (c == '"') return error.InvalidArg0;
        if (c <= ' ') quote = true;
    }
    if (quote) try buf.append(arena, '"');
    try buf.appendSlice(arena, arg0);
    if (quote) try buf.append(arena, '"');
    for (argv[1..]) |arg| {
        try buf.append(arena, ' ');
        quote = arg.len == 0;
        for (arg) |c| {
            if (c <= ' ' or c == '"') quote = true;
        }
        if (!quote) {
            try buf.appendSlice(arena, arg);
            continue;
        }
        try buf.append(arena, '"');
        var backslashes: usize = 0;
        for (arg) |c| {
            switch (c) {
                '\\' => backslashes += 1,
                '"' => {
                    try buf.appendNTimes(arena, '\\', backslashes * 2 + 1);
                    try buf.append(arena, '"');
                    backslashes = 0;
                },
                else => {
                    try buf.appendNTimes(arena, '\\', backslashes);
                    try buf.append(arena, c);
                    backslashes = 0;
                },
            }
        }
        try buf.appendNTimes(arena, '\\', backslashes * 2);
        try buf.append(arena, '"');
    }
    return std.unicode.wtf8ToWtf16LeAllocZ(arena, buf.items);
}

/// `_pty_start` on Windows. See `os_pty.zig`.
pub fn start(t: *C.Thread, arena: std.mem.Allocator, args: []const C.str, dir: []const u8, envs: []const C.str,
    size: []const i64, fail: *os.CmdFail) !usize
{
    const io = stdx.io();
    const fns = api() orelse return failWith(fail, .unsupported);
    if (args.len == 0 or envs.len % 2 != 0 or size.len != 3) return failWith(fail, .invalid_argument);
    const cols = size[0];
    const rows = size[1];
    const limit_ms = size[2];
    // A `COORD` holds up to 32767.
    if (cols < 1 or cols > 32767 or rows < 1 or rows > 32767 or limit_ms < 0) return failWith(fail, .invalid_argument);
    if (std.mem.indexOfScalar(u8, dir, 0) != null) return failWith(fail, .invalid_argument);

    const argv = try arena.alloc([]const u8, args.len);
    for (args, 0..) |arg_s, i| {
        const arg = C.str_bytes(arg_s);
        if (std.mem.indexOfScalar(u8, arg, 0) != null or (i == 0 and arg.len == 0)) return failWith(fail, .invalid_argument);
        argv[i] = arg;
    }
    const name = argv[0];

    var env = try os.currentEnvMap(arena);
    var sets_term = false;
    var i: usize = 0;
    while (i < envs.len) : (i += 2) {
        const key = C.str_bytes(envs[i]);
        if (!std.process.Environ.Map.validateKeyForPut(key)) return failWith(fail, .invalid_argument);
        const value = C.str_bytes(envs[i + 1]);
        if (std.mem.indexOfScalar(u8, value, 0) != null) return failWith(fail, .invalid_argument);
        try env.put(key, value);
        if (std.ascii.eqlIgnoreCase(key, "TERM")) sets_term = true;
    }
    if (!sets_term) try env.put("TERM", "xterm-256color");

    // The program, with its extension. A batch file would run through `cmd.exe` with its own quoting, which the
    // arguments could escape. It is `error.InvalidArgument`: run `cmd /c` yourself.
    const exe: []const u8 = if (os.searchesPath(name)) b: {
        const prog_env = try os.ProgramEnv.get(arena, null);
        switch (try os.findProgram(arena, io, name, prog_env.path, prog_env.pathext, dir)) {
            .found => |path| break :b path,
            .not_found => return failWith(fail, .not_found),
            .denied => return failWith(fail, .permission_denied),
        }
    } else b: {
        // A path: relative to `dir`, as on POSIX, and with an extension of `PATHEXT` when it has none, as for
        // `os.cmd`.
        const at = if (dir.len > 0 and !std.fs.path.isAbsolute(name)) try std.fs.path.join(arena, &.{ dir, name }) else name;
        const prog_env = try os.ProgramEnv.get(arena, null);
        switch (try os.programAt(arena, io, at, prog_env.pathext)) {
            .found => |path| break :b path,
            .not_found => return failWith(fail, .not_found),
            .denied => return failWith(fail, .permission_denied),
        }
    };
    if (!runsByItself(exe)) return failWith(fail, .invalid_argument);

    const exe_w = std.unicode.wtf8ToWtf16LeAllocZ(arena, exe) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        else => return failWith(fail, .invalid_argument),
    };
    const cmdline = commandLine(arena, argv) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        else => return failWith(fail, .invalid_argument),
    };
    const cwd_w: ?[:0]u16 = if (dir.len > 0)
        (std.unicode.wtf8ToWtf16LeAllocZ(arena, dir) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            else => return failWith(fail, .invalid_argument),
        })
    else
        null;
    const env_block = env.createWindowsBlock(arena, .{}) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        else => return failWith(fail, .invalid_argument),
    };

    // The pipes: the pseudo console reads `in_r` and writes `out_w`.
    var in_r: HANDLE = undefined;
    var in_w: HANDLE = undefined;
    if (CreatePipe(&in_r, &in_w, null, 0) == .FALSE) return failWith(fail, failOfLastError());
    var out_r: HANDLE = undefined;
    var out_w: HANDLE = undefined;
    if (CreatePipe(&out_r, &out_w, null, 0) == .FALSE) {
        const code = GetLastError();
        _ = CloseHandle(in_r);
        _ = CloseHandle(in_w);
        return failWith(fail, failOfError(code));
    }
    // The console host has its own copies of these two.
    defer _ = CloseHandle(in_r);
    defer _ = CloseHandle(out_w);
    var pc: HPCON = undefined;
    if (fns.create(.{ .X = @intCast(cols), .Y = @intCast(rows) }, in_r, out_w, 0, &pc) < 0) {
        _ = CloseHandle(in_w);
        _ = CloseHandle(out_r);
        return failWith(fail, .unknown);
    }
    // On a failure below, the output pipe is closed before the pseudo console, because a console host of an older
    // Windows waits in `ClosePseudoConsole` until its output is read.
    var owned = true;
    defer if (owned) {
        _ = CloseHandle(out_r);
        _ = CloseHandle(in_w);
        fns.close(pc);
    };

    var attr_size: usize = 0;
    _ = InitializeProcThreadAttributeList(null, 1, 0, &attr_size);
    const attr_buf = try arena.alignedAlloc(u8, .of(usize), attr_size);
    const attrs: *anyopaque = attr_buf.ptr;
    if (InitializeProcThreadAttributeList(attrs, 1, 0, &attr_size) == .FALSE) return failWith(fail, failOfLastError());
    defer DeleteProcThreadAttributeList(attrs);
    if (UpdateProcThreadAttribute(attrs, 0, PROC_THREAD_ATTRIBUTE_PSEUDOCONSOLE, pc, @sizeOf(HPCON), null, null) == .FALSE)
        return failWith(fail, failOfLastError());

    var si: STARTUPINFOEXW = std.mem.zeroes(STARTUPINFOEXW);
    si.StartupInfo.cb = @sizeOf(STARTUPINFOEXW);
    // No standard handles are passed, so that the program does not take those of this process (when they are
    // redirected) instead of the pseudo console.
    si.StartupInfo.dwFlags = STARTF_USESTDHANDLES;
    si.lpAttributeList = attrs;
    var pi: PROCESS_INFORMATION = undefined;
    if (!createProgram(exe_w.ptr, cmdline.ptr, @ptrCast(@constCast(env_block.slice.ptr)), if (cwd_w) |w| w.ptr else null, &si, &pi))
    {
        return failWith(fail, failOfLastError());
    }
    _ = CloseHandle(pi.hThread);

    const ready = CreateEventW(null, .TRUE, .FALSE, null) orelse {
        const code = GetLastError();
        _ = TerminateProcess(pi.hProcess, 1);
        _ = CloseHandle(pi.hProcess);
        return failWith(fail, failOfError(code));
    };
    const p = gpa.create(Pty) catch {
        _ = TerminateProcess(pi.hProcess, 1);
        _ = CloseHandle(pi.hProcess);
        _ = CloseHandle(ready);
        return error.OutOfMemory;
    };
    owned = false;
    p.* = .{
        .api = fns,
        .pc = pc,
        .input = in_w,
        .output = out_r,
        .process = pi.hProcess,
        .pid = pi.dwProcessId,
        .ready = ready,
        .deadline = if (limit_ms > 0) std.Io.Clock.Timestamp.now(io, .awake).addDuration(.{ .raw = .fromMilliseconds(limit_ms), .clock = .awake }) else null,
    };
    p.reader = std.Thread.spawn(.{}, readerMain, .{p}) catch {
        p.destroy();
        return failWith(fail, .out_of_memory);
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

/// `_pty_read` on Windows. See `os_pty.zig`.
pub fn read(t: *C.Thread, id: i64, ms: i64) void {
    const p = get(id) orelse return ret(t, "", 0, .invalid_argument);
    if (overTime(p)) return ret(t, "", 0, .timed_out);
    const io = stdx.io();
    var waited = false;
    while (true) {
        p.lock.lockUncancelable(io);
        if (p.head < p.buf.items.len) {
            const rest = p.buf.items[p.head..];
            const n = @min(rest.len, read_chunk);
            ret(t, rest[0..n], 1, .none);
            p.head += n;
            if (p.head == p.buf.items.len) {
                p.buf.clearRetainingCapacity();
                p.head = 0;
                if (!p.eof) _ = ResetEvent(p.ready);
            }
            p.lock.unlock(io);
            return;
        }
        const eof = p.eof;
        p.lock.unlock(io);
        if (eof) return ret(t, "", 0, .none);
        // The output pipe ends only when the pseudo console closes. Once the program ended and its output was
        // read, the pseudo console is closed: what the console host still holds reaches the pipe first.
        if (!p.running() and p.pc != null) {
            p.closeConsole();
            continue;
        }
        if (waited or ms <= 0) return ret(t, "", 1, .none);
        _ = WaitForSingleObject(p.ready, @intCast(ms));
        waited = true;
    }
}

/// `_pty_write` on Windows. Writes at most 4 KiB and waits for the pipe: an anonymous pipe has no wait with a time
/// limit. The console host reads its input all the time, unless its output waits for room in a full buffer (10 MiB
/// that nobody read), which is `too_big` here.
pub fn write(t: *C.Thread, id: i64, text: []const u8) void {
    const p = get(id) orelse return ret(t, "", 0, .invalid_argument);
    if (overTime(p)) return ret(t, "", 0, .timed_out);
    if (text.len == 0) return ret(t, "", 0, .none);
    // After the end of the program, the input would go to a console that nobody reads, as POSIX says with
    // `error.BrokenPipe`.
    if (p.pc == null or !p.running()) return ret(t, "", 0, .broken_pipe);
    // A full output buffer stops the console host, which then reads no input, and a write would wait for it. That is
    // `error.TooBig`, as when a write on POSIX cannot keep the output (`drain`).
    {
        const io = stdx.io();
        p.lock.lockUncancelable(io);
        const held = p.buf.items.len - p.head;
        p.lock.unlock(io);
        if (held >= buffer_max) return ret(t, "", 0, .too_big);
    }
    // Small parts, so that the time limit and the stop request of the VM are looked at between them.
    var n: u32 = 0;
    const len: u32 = @intCast(@min(text.len, write_part));
    if (WriteFile(p.input, text.ptr, len, &n, null) == .FALSE) return ret(t, "", 0, .broken_pipe);
    ret(t, "", n, .none);
}

/// `_pty_op` on Windows. See `PtyOp` in `os_pty.zig`.
pub fn op(t: *C.Thread, id: i64, op_n: i64, a: i64, b: i64) void {
    const p = get(id) orelse return ret(t, "", 0, .invalid_argument);
    switch (op_n) {
        // No descriptor for a fiber to wait on.
        0 => ret(t, "", -1, .none),
        1 => ret(t, "", p.pid, .none),
        2 => {
            if (!p.timed_out) {
                if (p.code) |code| return ret(t, "", code, .none);
            }
            if (overTime(p)) return ret(t, "", 0, .timed_out);
            if (p.running()) return ret(t, "", -1, .none);
            ret(t, "", p.code.?, .none);
        },
        3 => {
            if (p.running()) _ = TerminateProcess(p.process, 1);
            ret(t, "", 0, .none);
        },
        4 => {
            if (a < 1 or a > 32767 or b < 1 or b > 32767) return ret(t, "", 0, .invalid_argument);
            const pc = p.pc orelse return ret(t, "", 0, .broken_pipe);
            if (p.api.resize(pc, .{ .X = @intCast(a), .Y = @intCast(b) }) < 0) return ret(t, "", 0, .unknown);
            ret(t, "", 0, .none);
        },
        else => ret(t, "", 0, .invalid_argument),
    }
}

/// `_pty_free` on Windows.
pub fn free(id_n: i64) void {
    const id = std.math.cast(usize, id_n) orelse return;
    const p = take(id) orelse return;
    if (p.vm) |vm| C.vm_remove_cleanup(vm, p.cleanup_id);
    p.destroy();
}
