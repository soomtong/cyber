//! Kernel of the `log` module: the settings of the process, the time of a line, and the writing of one line. The
//! settings are process globals, not globals of the script: a global that holds a path would panic in a spawned
//! thread, and one of numbers has no lock. All the VMs of a process share them, as they share stderr.

const std = @import("std");
const builtin = @import("builtin");
const stdx = @import("stdx");
const cy = @import("../cyber.zig");
const C = @import("../capi.zig");

pub const Src = @embedFile("log.cy");

pub fn bind(_: *C.VM, mod: *C.Sym) callconv(.c) C.Bytes {
    cy.core.markBuiltinModule(mod);
    for (funcs) |e| {
        C.mod_add_func(mod, e.@"0", e.@"1");
    }
    return C.to_bytes(Src);
}

comptime {
    @export(&bind, .{ .name = "cl_mod_bind_log", .linkage = .strong });
}

const zErrFunc = cy.core.zErrFunc;

const funcs = [_]struct { []const u8, C.BindFunc }{
    .{ "_snapshot", zErrFunc(snapshot) },
    .{ "_setup", zErrFunc(setup) },
    .{ "_set_level", zErrFunc(setLevel) },
    .{ "_stamp", zErrFunc(stamp) },
    .{ "_write", zErrFunc(write) },
};

const is_windows = builtin.os.tag == .windows;
const is_wasm = builtin.cpu.arch.isWasm();

/// Where a line goes.
const Out = enum(u32) { stderr = 0, stdout = 1, file = 2 };

/// The settings, packed as `_snapshot` gives them: the level (bits 0–1, the index of `Level` in `log.cy`), the format
/// (bit 2), whether lines have the time (bit 3), where they go (bits 4–5, `Out`) and whether that stream shows colors
/// (bit 6). One word, so that a line is made with settings that belong together. Bit 7 is set once the colors were
/// looked at: the first line decides them for the default settings.
var settings: std.atomic.Value(u32) = .init(1 | 1 << 3);
const color_known: u32 = 1 << 7;

/// Held while a line is written, and while the settings or the file change.
var lock: std.Io.Mutex = .init;
var file: ?std.Io.File = null;

/// `fn _snapshot() -> int`: the settings, see `settings`.
fn snapshot(t: *cy.Thread) anyerror!C.Ret {
    const ret = t.ret(i64);
    var s = settings.load(.acquire);
    if (s & color_known == 0) {
        const io = stdx.io();
        lock.lockUncancelable(io);
        defer lock.unlock(io);
        s = settings.load(.acquire);
        if (s & color_known == 0) {
            s = withColor(s);
            settings.store(s, .release);
        }
    }
    ret.* = s & 0x7f;
    return C.RetOk;
}

/// `s` with the colors of its stream looked at.
fn withColor(s: u32) u32 {
    const out: u32 = (s >> 4) & 3;
    var r = (s & ~@as(u32, 1 << 6)) | color_known;
    if (out != @intFromEnum(Out.file) and colorEnabled(out)) r |= 1 << 6;
    return r;
}

/// Whether stdout (0) or stderr (1) shows colors, as `term.color_enabled` decides: `NO_COLOR`, `FORCE_COLOR`, a `dumb`
/// `TERM`, and then whether the stream is a terminal that takes ANSI escapes (turned on for a Windows console).
fn colorEnabled(out: u32) bool {
    if (comptime is_wasm) return false;
    const gpa = std.heap.smp_allocator;
    if (stdx.getEnvVarOwned(gpa, "NO_COLOR")) |v| {
        defer gpa.free(v);
        if (v.len > 0) return false;
    } else |_| {}
    if (stdx.getEnvVarOwned(gpa, "FORCE_COLOR")) |v| {
        defer gpa.free(v);
        if (v.len > 0 and !std.mem.eql(u8, v, "0")) return true;
    } else |_| {}
    if (stdx.getEnvVarOwned(gpa, "TERM")) |v| {
        defer gpa.free(v);
        if (std.mem.eql(u8, v, "dumb")) return false;
    } else |_| {}
    const f = if (out == 1) std.Io.File.stdout() else std.Io.File.stderr();
    f.enableAnsiEscapeCodes(stdx.io()) catch return false;
    return true;
}

/// `fn _set_level(level int)`: sets the level and keeps the other settings.
fn setLevel(t: *cy.Thread) anyerror!C.Ret {
    _ = t.ret(void);
    const level: u32 = @intCast(t.param(i64) & 3);
    const io = stdx.io();
    lock.lockUncancelable(io);
    defer lock.unlock(io);
    const s = settings.load(.acquire);
    settings.store((s & ~@as(u32, 3)) | level, .release);
    return C.RetOk;
}

/// The failures of `_setup`, as `log.cy` maps them to `Error`.
const Fail = enum(i64) { not_found = 1, permission_denied = 2, is_a_directory = 3, not_a_directory = 4, no_space = 5, read_only = 6, name_too_long = 7, too_many_open_files = 8, invalid_argument = 9, unsupported = 10, unknown = 11 };

fn failCode(err: anyerror) i64 {
    const f: Fail = switch (err) {
        error.FileNotFound => .not_found,
        error.AccessDenied, error.PermissionDenied => .permission_denied,
        error.IsDir => .is_a_directory,
        error.NotDir => .not_a_directory,
        error.NoSpaceLeft => .no_space,
        error.ReadOnlyFileSystem => .read_only,
        error.NameTooLong => .name_too_long,
        error.ProcessFdQuotaExceeded, error.SystemFdQuotaExceeded => .too_many_open_files,
        error.BadPathName, error.InvalidUtf8, error.InvalidWtf8 => .invalid_argument,
        error.Unsupported => .unsupported,
        else => .unknown,
    };
    return @intFromEnum(f);
}

/// `fn _setup(level int, format int, time bool, out int, path str) -> int`: sets every setting at once. With `out` 2
/// the lines are added to the end of `path`, which is created when it does not exist. Returns 0, or a `Fail` with the
/// settings left as they were.
fn setup(t: *cy.Thread) anyerror!C.Ret {
    const ret = t.ret(i64);
    const level: u32 = @intCast(t.param(i64) & 3);
    const format: u32 = @intCast(t.param(i64) & 1);
    const show_time = t.param(bool);
    const out: u32 = @intCast(t.param(i64) & 3);
    const path = t.param(cy.heap.Str).slice();
    const io = stdx.io();
    var new_file: ?std.Io.File = null;
    if (out == @intFromEnum(Out.file)) {
        if (std.mem.indexOfScalar(u8, path, 0) != null) {
            ret.* = @intFromEnum(Fail.invalid_argument);
            return C.RetOk;
        }
        new_file = openAppend(io, path) catch |err| {
            ret.* = failCode(err);
            return C.RetOk;
        };
    }
    lock.lockUncancelable(io);
    defer lock.unlock(io);
    if (file) |old| old.close(io);
    file = new_file;
    const s = level | format << 2 | @as(u32, @intFromBool(show_time)) << 3 | out << 4;
    settings.store(withColor(s), .release);
    ret.* = 0;
    return C.RetOk;
}

const win = struct {
    const HANDLE = std.os.windows.HANDLE;
    const FILE_APPEND_DATA: u32 = 0x0004;
    const SYNCHRONIZE: u32 = 0x00100000;
    const FILE_SHARE_ALL: u32 = 0x1 | 0x2 | 0x4;
    const OPEN_ALWAYS: u32 = 4;
    const FILE_ATTRIBUTE_NORMAL: u32 = 0x80;
    extern "kernel32" fn CreateFileW(name: [*:0]const u16, access: u32, share: u32, sa: ?*anyopaque, disposition: u32, flags: u32, template: ?HANDLE) callconv(.winapi) HANDLE;
    extern "kernel32" fn GetLastError() callconv(.winapi) u32;
};

fn openAppend(io: std.Io, path: []const u8) !std.Io.File {
    if (comptime is_wasm) {
        return error.Unsupported;
    } else if (comptime is_windows) {
        // With only `FILE_APPEND_DATA`, every write goes to the end, also when another process adds to the file.
        const gpa = std.heap.smp_allocator;
        const wpath = try std.unicode.wtf8ToWtf16LeAllocZ(gpa, path);
        defer gpa.free(wpath);
        const h = win.CreateFileW(wpath.ptr, win.FILE_APPEND_DATA | win.SYNCHRONIZE, win.FILE_SHARE_ALL, null, win.OPEN_ALWAYS, win.FILE_ATTRIBUTE_NORMAL, null);
        if (h == std.os.windows.INVALID_HANDLE_VALUE) {
            return switch (win.GetLastError()) {
                2, 3 => error.FileNotFound,
                5 => error.AccessDenied,
                19 => error.ReadOnlyFileSystem,
                112 => error.NoSpaceLeft,
                123, 161 => error.BadPathName,
                206 => error.NameTooLong,
                else => error.Unexpected,
            };
        }
        return .{ .handle = h, .flags = .{ .nonblocking = false } };
    } else {
        _ = io;
        // With `APPEND`, every write goes to the end, also when another process adds to the file meanwhile.
        const fd = try std.posix.openat(std.posix.AT.FDCWD, path, .{
            .ACCMODE = .WRONLY,
            .CREAT = true,
            .APPEND = true,
            .CLOEXEC = true,
            // A FIFO without a reader would block the open.
            .NONBLOCK = true,
        }, 0o644);
        // Writes block again, as they do for a regular file.
        const fl = std.c.fcntl(fd, std.c.F.GETFL);
        if (fl >= 0) {
            var flags: std.c.O = @bitCast(@as(u32, @intCast(fl)));
            flags.NONBLOCK = false;
            _ = std.c.fcntl(fd, std.c.F.SETFL, @as(c_int, @bitCast(flags)));
        }
        return .{ .handle = fd, .flags = .{ .nonblocking = false } };
    }
}

/// `fn _stamp() -> str`: the time now in UTC, as `2027-01-02T08:06:50.378Z`.
fn stamp(t: *cy.Thread) anyerror!C.Ret {
    const ret = t.ret(cy.heap.Str);
    const ns = std.Io.Timestamp.now(stdx.io(), .real).toNanoseconds();
    const ms: i64 = @intCast(@divFloor(ns, std.time.ns_per_ms));
    const secs: u64 = @intCast(@max(@divFloor(ms, 1000), 0));
    const es: std.time.epoch.EpochSeconds = .{ .secs = secs };
    const yd = es.getEpochDay().calculateYearDay();
    const md = yd.calculateMonthDay();
    const ds = es.getDaySeconds();
    var buf: [32]u8 = undefined;
    const text = try std.fmt.bufPrint(&buf, "{d:0>4}-{d:0>2}-{d:0>2}T{d:0>2}:{d:0>2}:{d:0>2}.{d:0>3}Z", .{
        yd.year,
        md.month.numeric(),
        @as(u32, md.day_index) + 1,
        ds.getHoursIntoDay(),
        ds.getMinutesIntoHour(),
        ds.getSecondsIntoMinute(),
        @as(u64, @intCast(@mod(ms, 1000))),
    });
    ret.* = try t.heap.init_astr(text);
    return C.RetOk;
}

/// `fn _write(line str)`: writes one whole line, which ends with a newline. Lines of fibers and threads do not mix.
/// When the file cannot be written, the line goes to stderr; when that fails too, it is dropped.
fn write(t: *cy.Thread) anyerror!C.Ret {
    _ = t.ret(void);
    const line = t.param(cy.heap.Str).slice();
    const io = stdx.io();
    lock.lockUncancelable(io);
    defer lock.unlock(io);
    const out: Out = @enumFromInt((settings.load(.acquire) >> 4) & 3);
    switch (out) {
        .stdout => t.c.vm.print.?(@ptrCast(t), C.to_bytes(line)),
        .stderr => t.c.vm.print_err.?(@ptrCast(t), C.to_bytes(line)),
        .file => {
            const ok = b: {
                const f = file orelse break :b false;
                f.writeStreamingAll(io, line) catch break :b false;
                break :b true;
            };
            if (!ok) t.c.vm.print_err.?(@ptrCast(t), C.to_bytes(line));
        },
    }
    return C.RetOk;
}
