//! Raw mode of the terminal and the bytes of keys, for `term.raw`. Part of `os`, whose stdin buffer it reads: the CLI
//! binds `os` with its own copy of `os.zig`, and `term` reaches these functions through `os._raw_on` and the like, so
//! that `os.input` and `term.raw` share one buffer.

const std = @import("std");
const builtin = @import("builtin");
const stdx = @import("stdx");
const C = @import("../capi.zig");
const os = @import("os.zig");

const is_wasm = builtin.target.cpu.arch.isWasm();
const has_termios = !is_wasm and builtin.os.tag != .windows;
const is_windows = builtin.os.tag == .windows;

const win = struct {
    const HANDLE = std.os.windows.HANDLE;
    const BOOL = std.os.windows.BOOL;
    const ENABLE_PROCESSED_INPUT: u32 = 0x0001;
    const ENABLE_LINE_INPUT: u32 = 0x0002;
    const ENABLE_ECHO_INPUT: u32 = 0x0004;
    const ENABLE_VIRTUAL_TERMINAL_INPUT: u32 = 0x0200;
    const WAIT_TIMEOUT: u32 = 0x102;
    extern "kernel32" fn GetConsoleMode(h: HANDLE, mode: *u32) callconv(.winapi) BOOL;
    extern "kernel32" fn SetConsoleMode(h: HANDLE, mode: u32) callconv(.winapi) BOOL;
    extern "kernel32" fn GetConsoleCP() callconv(.winapi) u32;
    extern "kernel32" fn SetConsoleCP(cp: u32) callconv(.winapi) BOOL;
    extern "kernel32" fn WaitForSingleObject(h: HANDLE, ms: u32) callconv(.winapi) u32;
    const KEY_EVENT: u16 = 0x0001;
    const KEY_EVENT_RECORD = extern struct {
        bKeyDown: i32,
        wRepeatCount: u16,
        wVirtualKeyCode: u16,
        wVirtualScanCode: u16,
        uChar: u16,
        dwControlKeyState: u32,
    };
    const INPUT_RECORD = extern struct {
        EventType: u16,
        Event: extern union { KeyEvent: KEY_EVENT_RECORD, pad: [16]u8 },
    };
    extern "kernel32" fn PeekConsoleInputW(h: HANDLE, rec: *INPUT_RECORD, n: u32, got: *u32) callconv(.winapi) BOOL;
    extern "kernel32" fn ReadConsoleInputW(h: HANDLE, rec: *INPUT_RECORD, n: u32, got: *u32) callconv(.winapi) BOOL;
    extern "kernel32" fn GetTickCount64() callconv(.winapi) u64;
    extern "kernel32" fn SetConsoleCtrlHandler(handler: ?*const fn (u32) callconv(.winapi) BOOL, add: BOOL) callconv(.winapi) BOOL;
};

/// The one terminal of the process. `depth` counts the `Raw` values that are alive; the first sets the mode and the
/// last puts back `saved`. Guarded by `raw_lock`, except that the signal handlers read `saved` and `raw`, which do not
/// change while `active` is true. SIGINT, SIGTERM, SIGHUP and SIGQUIT go through the handler of `os.zig`
/// (`rawSignalsUse`), which calls `restoreForSignal`; SIGTSTP (Ctrl-Z) has a handler here.
const RawState = struct {
    depth: u32 = 0,
    active: std.atomic.Value(bool) = .init(false),
    saved: if (has_termios) std.posix.termios else u32 = undefined,
    raw: if (has_termios) std.posix.termios else u32 = undefined,
    saved_cp: u32 = 0,
    tstp_prev: if (has_termios) std.posix.Sigaction else void = undefined,
    tstp_set: bool = false,
};
var raw_state: RawState = .{};
var raw_lock: std.Io.Mutex = .init;

/// Each `Raw` value: the VM and the cleanup that ends it when the value goes away without its `@deinit`.
const RawEntry = struct { vm: *C.VM, cleanup_id: u64 };
var raw_table: std.AutoHashMapUnmanaged(usize, RawEntry) = .empty;
var raw_next_id: usize = 1;
const raw_gpa = os.stdin_alloc;

fn stdinHandle() std.posix.fd_t {
    return std.Io.File.stdin().handle;
}

/// Sets the terminal from a handler or at the end. SIGTTOU is blocked meanwhile, so that a process in the background
/// is not stopped by it.
fn setTerm(t: anytype) void {
    if (comptime !has_termios) return;
    var set = std.posix.sigemptyset();
    std.posix.sigaddset(&set, .TTOU);
    var old: std.posix.sigset_t = undefined;
    std.posix.sigprocmask(std.posix.SIG.BLOCK, &set, &old);
    defer std.posix.sigprocmask(std.posix.SIG.SETMASK, &old, null);
    std.posix.tcsetattr(stdinHandle(), .NOW, t) catch {};
}

/// Puts the terminal back before a signal ends the process: called by the handler of `os.zig`.
pub fn restoreForSignal() void {
    if (comptime has_termios) {
        if (raw_state.active.load(.acquire)) setTerm(raw_state.saved);
    }
}

/// SIGTSTP (Ctrl-Z): stops with the terminal as it was, and comes back to raw mode when the shell continues the
/// process.
fn tstpSignal(sig: std.posix.SIG) callconv(.c) void {
    if (comptime !has_termios) return;
    const saved_errno = std.c._errno().*;
    defer std.c._errno().* = saved_errno;
    const on = raw_state.active.load(.acquire);
    if (on) setTerm(raw_state.saved);
    var dfl: std.posix.Sigaction = .{ .handler = .{ .handler = std.posix.SIG.DFL }, .mask = std.posix.sigemptyset(), .flags = 0 };
    var ours: std.posix.Sigaction = undefined;
    std.posix.sigaction(sig, &dfl, &ours);
    _ = std.c.raise(sig);
    std.posix.sigaction(sig, &ours, null);
    if (on and raw_state.active.load(.acquire)) setTerm(raw_state.raw);
}

/// Windows: a Ctrl-C or the closing of the console ends the process after the console mode is put back. A handler
/// of `os.Trap`, added later, runs before this one.
fn rawConsoleHandler(kind: u32) callconv(.winapi) std.os.windows.BOOL {
    if (comptime is_windows) {
        // A `Trap` catches Ctrl-C and Ctrl-Break: the program goes on, in raw mode.
        if (kind <= 1 and os.trapCatches(0)) return .FALSE;
        _ = win.SetConsoleMode(stdinHandle(), raw_state.saved);
        if (raw_state.saved_cp != 0) _ = win.SetConsoleCP(raw_state.saved_cp);
    }
    return .FALSE;
}

/// Sets raw mode for the first `Raw`. The caller holds `raw_lock`. Returns false when stdin is not a terminal.
fn rawEnter(signals: bool) bool {
    const h = stdinHandle();
    if (comptime has_termios) {
        if (std.c.isatty(h) == 0) return false;
        const old = std.posix.tcgetattr(h) catch return false;
        var r = old;
        // `cfmakeraw`, but with `OPOST`, so that a `\n` that the program writes still goes to the start of the line,
        // and with `ISIG` unless `signals` is false.
        r.iflag.IGNBRK = false;
        r.iflag.BRKINT = false;
        r.iflag.PARMRK = false;
        r.iflag.ISTRIP = false;
        r.iflag.INLCR = false;
        r.iflag.IGNCR = false;
        r.iflag.ICRNL = false;
        r.iflag.IXON = false;
        r.lflag.ECHO = false;
        r.lflag.ECHONL = false;
        r.lflag.ICANON = false;
        r.lflag.IEXTEN = false;
        r.lflag.ISIG = signals;
        r.cc[@intFromEnum(std.posix.V.MIN)] = 1;
        r.cc[@intFromEnum(std.posix.V.TIME)] = 0;
        raw_state.saved = old;
        raw_state.raw = r;
        // `NOW`, not `FLUSH`: keys typed before raw mode are read as keys, and those left unread stay for the next
        // read of stdin.
        std.posix.tcsetattr(h, .NOW, r) catch return false;
        raw_state.active.store(true, .release);
        os.rawSignalsUse(true);
        // Ctrl-Z, unless the process ignores it.
        std.posix.sigaction(.TSTP, null, &raw_state.tstp_prev);
        raw_state.tstp_set = raw_state.tstp_prev.handler.handler != std.posix.SIG.IGN;
        if (raw_state.tstp_set) {
            var act: std.posix.Sigaction = .{
                .handler = .{ .handler = tstpSignal },
                .mask = std.posix.sigemptyset(),
                // A stop in the handler needs the signal to come again while it runs.
                .flags = std.posix.SA.NODEFER | std.posix.SA.RESTART,
            };
            std.posix.sigaction(.TSTP, &act, null);
        }
        return true;
    } else if (comptime is_windows) {
        var mode: u32 = 0;
        if (!win.GetConsoleMode(h, &mode).toBool()) return false;
        var r = mode & ~(win.ENABLE_LINE_INPUT | win.ENABLE_ECHO_INPUT | win.ENABLE_PROCESSED_INPUT);
        r |= win.ENABLE_VIRTUAL_TERMINAL_INPUT;
        if (signals) r |= win.ENABLE_PROCESSED_INPUT;
        raw_state.saved = mode;
        raw_state.raw = r;
        raw_state.saved_cp = win.GetConsoleCP();
        if (!win.SetConsoleMode(h, r).toBool()) return false;
        raw_state.active.store(true, .release);
        _ = win.SetConsoleCP(65001);
        _ = win.SetConsoleCtrlHandler(rawConsoleHandler, .TRUE);
        return true;
    } else {
        return false;
    }
}

fn rawRestoreSignals() void {
    if (comptime !has_termios) return;
    os.rawSignalsUse(false);
    if (raw_state.tstp_set) {
        var cur: std.posix.Sigaction = undefined;
        std.posix.sigaction(.TSTP, null, &cur);
        if (cur.handler.handler == tstpSignal) std.posix.sigaction(.TSTP, &raw_state.tstp_prev, null);
        raw_state.tstp_set = false;
    }
}

/// Puts the terminal back. The caller holds `raw_lock`.
fn rawLeave() void {
    const h = stdinHandle();
    raw_state.active.store(false, .release);
    if (comptime has_termios) {
        setTerm(raw_state.saved);
        rawRestoreSignals();
    } else if (comptime is_windows) {
        _ = win.SetConsoleMode(h, raw_state.saved);
        if (raw_state.saved_cp != 0) _ = win.SetConsoleCP(raw_state.saved_cp);
        _ = win.SetConsoleCtrlHandler(rawConsoleHandler, .FALSE);
    }
}

/// Puts the terminal back before the process exits (`os.exit`), whatever `Raw` values are alive.
pub fn restoreTerminal() void {
    const io = stdx.io();
    raw_lock.lockUncancelable(io);
    defer raw_lock.unlock(io);
    if (raw_state.depth > 0) {
        rawLeave();
        raw_state.depth = 0;
    }
}

fn rawRelease(id: usize) ?RawEntry {
    const io = stdx.io();
    raw_lock.lockUncancelable(io);
    defer raw_lock.unlock(io);
    const e = raw_table.fetchRemove(id) orelse return null;
    if (raw_state.depth > 0) {
        raw_state.depth -= 1;
        if (raw_state.depth == 0) rawLeave();
    }
    return e.value;
}

fn rawCleanup(ctx: ?*anyopaque) callconv(.c) void {
    _ = rawRelease(@intFromPtr(ctx));
}

/// `fn _raw_on(signals bool) -> int`: the id of a new `Raw`, or 0 when stdin is not a terminal.
pub fn rawOn(t: *C.Thread) anyerror!C.Ret {
    const signals = C.thread_param(t, bool);
    const ret = C.thread_ret(t, i64);
    ret.* = 0;
    const io = stdx.io();
    raw_lock.lockUncancelable(io);
    defer raw_lock.unlock(io);
    if (raw_state.depth == 0) {
        if (!rawEnter(signals)) return C.RetOk;
    }
    const id = raw_next_id;
    raw_table.put(raw_gpa, id, .{ .vm = C.thread_vm(t), .cleanup_id = 0 }) catch {
        if (raw_state.depth == 0) rawLeave();
        return error.OutOfMemory;
    };
    const cleanup_id = C.thread_add_cleanup(t, rawCleanup, @ptrFromInt(id));
    if (cleanup_id == 0) {
        _ = raw_table.remove(id);
        if (raw_state.depth == 0) rawLeave();
        return error.OutOfMemory;
    }
    raw_table.getPtr(id).?.cleanup_id = cleanup_id;
    raw_next_id += 1;
    raw_state.depth += 1;
    ret.* = @intCast(id);
    return C.RetOk;
}

/// `fn _raw_off(id int)`: the `@deinit` of a `Raw`.
pub fn rawOff(t: *C.Thread) anyerror!C.Ret {
    const id_i = C.thread_int(t);
    _ = C.thread_ret(t, void);
    const id = std.math.cast(usize, id_i) orelse return C.RetOk;
    const e = rawRelease(id) orelse return C.RetOk;
    C.vm_remove_cleanup(e.vm, e.cleanup_id);
    return C.RetOk;
}

/// `fn _raw_read(wait_ms int, nowait bool, status [&]int) -> str`: the bytes that stdin has, at least one.
/// `status[0]`: 0 bytes, 1 the end of the input, 2 nothing yet and `nowait` (a fiber waits for stdin), 3 nothing within
/// `wait_ms` (at least 0; -1 waits as long as it takes), 4 interrupted (the script calls again), 5 another thread reads
/// stdin, 6 an error.
pub fn rawRead(t: *C.Thread) anyerror!C.Ret {
    const wait_ms = C.thread_int(t);
    const nowait = C.thread_param(t, bool);
    const span = C.thread_span(t);
    const ret = C.thread_ret(t, C.str);
    if (span.len < 1) return error.BadLength;
    const status: *i64 = @ptrCast(@alignCast(span.ptr.?));
    const io = stdx.io();
    const b = &os.stdin_buf;
    if (nowait) {
        if (!b.mutex.tryLock()) {
            status.* = 5;
            ret.* = C.str_init(t, "");
            return C.RetOk;
        }
    } else {
        b.mutex.lockUncancelable(io);
    }
    defer b.mutex.unlock(io);
    status.* = readStatus(t, wait_ms, nowait);
    if (status.* != 0) {
        ret.* = C.str_init(t, "");
        return C.RetOk;
    }
    ret.* = C.str_init(t, b.pending.items);
    os.stdinDrop(b.pending.items.len);
    return C.RetOk;
}

/// Windows: waits up to `ms` for a key that gives a character, so that the read after it does not block. The console
/// handle is also signaled by key releases, focus, mouse and size events, which a read of bytes skips; those are taken
/// out of the queue here.
fn winWaitChar(ms: u32) bool {
    if (comptime !is_windows) return true;
    const h = stdinHandle();
    const end = win.GetTickCount64() + ms;
    while (true) {
        const now = win.GetTickCount64();
        if (now >= end) return false;
        if (win.WaitForSingleObject(h, @intCast(end - now)) == win.WAIT_TIMEOUT) return false;
        var rec: win.INPUT_RECORD = undefined;
        var n: u32 = 0;
        // Not a console (a redirected handle): the read decides.
        if (!win.PeekConsoleInputW(h, &rec, 1, &n).toBool()) return true;
        if (n == 0) continue;
        if (rec.EventType == win.KEY_EVENT and rec.Event.KeyEvent.bKeyDown != 0 and rec.Event.KeyEvent.uChar != 0) return true;
        _ = win.ReadConsoleInputW(h, &rec, 1, &n);
    }
}

/// Fills `stdin_buf.pending` when it is empty, and returns the status of `raw_read_`. The caller holds its lock.
fn readStatus(t: *C.Thread, wait_ms: i64, nowait: bool) i64 {
    if (os.stdin_buf.pending.items.len > 0) return 0;
    if (wait_ms >= 0 and !nowait) {
        const ms: i32 = @intCast(@min(wait_ms, 60_000));
        if (comptime has_termios) {
            var fds = [_]std.posix.pollfd{.{ .fd = stdinHandle(), .events = std.posix.POLL.IN, .revents = 0 }};
            const n = std.posix.poll(&fds, ms) catch 1;
            if (n == 0) return 3;
        } else if (comptime is_windows) {
            if (!winWaitChar(@intCast(ms))) return 3;
        }
    }
    const got = os.stdinReadSome(t, nowait and has_termios) catch return 6;
    return switch (got) {
        .data => 0,
        .eof => 1,
        .would_block => 2,
        .interrupted => 4,
    };
}
