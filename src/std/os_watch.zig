//! `os.watch`: the changes of files under a path (`docs/decisions/project_os_watch.md`). Linux uses inotify, macOS
//! FSEvents (loaded with `dlopen`, as the Zig compiler's `--watch` does), Windows `ReadDirectoryChangesW`.
//!
//! A watch hands raw changes to `os.cy`, which merges and debounces them. Each change is a record of a kind and a path
//! relative to the watched directory. A 0 byte ends the record, because a name can hold a line break. The kinds are:
//! - `c`: created
//! - `m`: modified
//! - `r`: removed
//! - `x`: changes were lost (look again)
const std = @import("std");
const builtin = @import("builtin");
const stdx = @import("stdx");
const C = @import("../capi.zig");
const win_path = @import("win_path.zig");

const os_tag = builtin.os.tag;
const is_wasm = builtin.target.cpu.arch.isWasm();
const gpa = std.heap.c_allocator;
const sep = std.fs.path.sep;

/// Mirrored by `watch_error` in `os.cy`.
const Fail = enum(i64) {
    not_found = 1,
    permission_denied = 2,
    invalid_argument = 3,
    not_a_directory = 5,
    too_many_open_files = 7,
    out_of_memory = 8,
    no_space = 9,
    unsupported = 13,
    unknown = 14,
};

const FailError = error{Fail};

/// The raw changes: records of a kind byte and a relative path, each ended by 0.
const Raw = std.ArrayList(u8);

fn push(out: *Raw, kind: u8, rel: []const u8) error{OutOfMemory}!void {
    try out.ensureUnusedCapacity(gpa, rel.len + 2);
    out.appendAssumeCapacity(kind);
    out.appendSliceAssumeCapacity(rel);
    out.appendAssumeCapacity(0);
}

/// Returns `a` and `b` joined by the separator, or `b` alone when `a` is empty.
fn joinRel(a: []const u8, b: []const u8) error{OutOfMemory}![]u8 {
    if (a.len == 0) return gpa.dupe(u8, b);
    return std.mem.concat(gpa, u8, &.{ a, &.{sep}, b });
}

const Backend = switch (os_tag) {
    .linux => Inotify,
    .macos => FsEvents,
    .windows => WinDir,
    else => Unsupported,
};

const Unsupported = struct {
    fn init(_: *Unsupported, _: []const u8, _: bool, fail: *Fail) FailError!void {
        fail.* = .unsupported;
        return error.Fail;
    }
    fn deinit(_: *Unsupported) void {}
    fn fd(_: *Unsupported) i64 {
        return -1;
    }
    fn read(_: *Unsupported, _: *Raw, _: i64, _: *Fail) FailError!void {}
};

const Watch = struct {
    backend: Backend,
    /// The name of the file when the watch is of a file. The backend then watches the directory of the file, and only
    /// changes of this name are kept.
    file_name: ?[]u8,
    vm: ?*C.VM,
    cleanup_id: u64,

    fn destroy(w: *Watch) void {
        w.backend.deinit();
        if (w.file_name) |n| gpa.free(n);
        gpa.destroy(w);
    }
};

var table: std.AutoHashMapUnmanaged(usize, *Watch) = .empty;
var next_id: usize = 1;
var table_lock: std.Io.Mutex = .init;

fn get(id: usize) ?*Watch {
    const io = stdx.io();
    table_lock.lockUncancelable(io);
    defer table_lock.unlock(io);
    return table.get(id);
}

fn take(id: usize) ?*Watch {
    const io = stdx.io();
    table_lock.lockUncancelable(io);
    defer table_lock.unlock(io);
    const entry = table.fetchRemove(id) orelse return null;
    return entry.value;
}

/// The cleanup of a `Watcher` that went away without its `@deinit` (a panic, an interrupt, the end of the VM).
fn cleanup(ctx: ?*anyopaque) callconv(.c) void {
    const w = take(@intFromPtr(ctx)) orelse return;
    w.destroy();
}

/// `fn _watch_new(path str, recursive int) -> int`: starts a watch of `path` and returns its id, or
/// the negative `Fail`.
pub fn watchNew(t: *C.Thread) anyerror!C.Ret {
    const ret = C.thread_ret(t, i64);
    const path_s = C.thread_param(t, C.str);
    const recursive = C.thread_int(t) != 0;
    var fail: Fail = .unknown;
    ret.* = newWatch(t, C.str_bytes(path_s), recursive, &fail) catch -@intFromEnum(fail);
    return C.RetOk;
}

fn newWatch(t: *C.Thread, path: []const u8, recursive: bool, fail: *Fail) FailError!i64 {
    if (comptime is_wasm) {
        fail.* = .unsupported;
        return error.Fail;
    }
    if (path.len == 0 or std.mem.indexOfScalar(u8, path, 0) != null) {
        fail.* = .invalid_argument;
        return error.Fail;
    }
    const io = stdx.io();
    const st = std.Io.Dir.cwd().statFile(io, path, .{}) catch |err| {
        fail.* = failOf(err);
        return error.Fail;
    };
    const w = gpa.create(Watch) catch {
        fail.* = .out_of_memory;
        return error.Fail;
    };
    w.* = .{ .backend = undefined, .file_name = null, .vm = null, .cleanup_id = 0 };
    var dir: []const u8 = path;
    var rec = recursive;
    if (st.kind != .directory) {
        dir = std.fs.path.dirname(path) orelse ".";
        w.file_name = gpa.dupe(u8, std.fs.path.basename(path)) catch {
            gpa.destroy(w);
            fail.* = .out_of_memory;
            return error.Fail;
        };
        rec = false;
    }
    w.backend.init(dir, rec, fail) catch {
        if (w.file_name) |n| gpa.free(n);
        gpa.destroy(w);
        return error.Fail;
    };
    table_lock.lockUncancelable(io);
    defer table_lock.unlock(io);
    const id = next_id;
    table.put(gpa, id, w) catch {
        w.destroy();
        fail.* = .out_of_memory;
        return error.Fail;
    };
    next_id += 1;
    w.vm = C.thread_vm(t);
    w.cleanup_id = C.thread_add_cleanup(t, cleanup, @ptrFromInt(id));
    return @intCast(id);
}

/// `fn _watch_free(id int)`: the `@deinit` of a `Watcher`.
pub fn watchFree(t: *C.Thread) anyerror!C.Ret {
    _ = C.thread_ret(t, void);
    const id = std.math.cast(usize, C.thread_int(t)) orelse return C.RetOk;
    const w = take(id) orelse return C.RetOk;
    if (w.vm) |vm| C.vm_remove_cleanup(vm, w.cleanup_id);
    w.destroy();
    return C.RetOk;
}

/// `fn _watch_fd(id int) -> int`: a file descriptor that is readable when changes came, for a fiber to wait on, or
/// -1 (Windows).
pub fn watchFd(t: *C.Thread) anyerror!C.Ret {
    const ret = C.thread_ret(t, i64);
    const id = std.math.cast(usize, C.thread_int(t)) orelse 0;
    const w = get(id) orelse {
        ret.* = -1;
        return C.RetOk;
    };
    ret.* = w.backend.fd();
    return C.RetOk;
}

/// `fn _watch_is_file(id int) -> int`: 1 when the watch is of a file rather than a directory.
pub fn watchIsFile(t: *C.Thread) anyerror!C.Ret {
    const ret = C.thread_ret(t, i64);
    const id = std.math.cast(usize, C.thread_int(t)) orelse 0;
    const w = get(id) orelse {
        ret.* = 0;
        return C.RetOk;
    };
    ret.* = @intFromBool(w.file_name != null);
    return C.RetOk;
}

/// `fn _watch_read(id int, ms int) -> str`: returns the raw changes that came. When there are none yet, it waits up to
/// `ms` milliseconds, but at most 100, so that the caller looks at the stop request of the VM. Returns `''` when none
/// came, and `!` with the `Fail` on an error.
pub fn watchRead(t: *C.Thread) anyerror!C.Ret {
    const ret = C.thread_ret(t, C.str);
    const id = std.math.cast(usize, C.thread_int(t)) orelse 0;
    const ms = std.math.clamp(C.thread_int(t), 0, 100);
    const w = get(id) orelse {
        ret.* = C.str_init(t, "!3");
        return C.RetOk;
    };
    var out: Raw = .empty;
    defer out.deinit(gpa);
    var fail: Fail = .unknown;
    w.backend.read(&out, ms, &fail) catch {
        var buf: [8]u8 = undefined;
        ret.* = C.str_init(t, std.fmt.bufPrint(&buf, "!{d}", .{@intFromEnum(fail)}) catch "!14");
        return C.RetOk;
    };
    if (w.file_name) |name| {
        // Keep only the records of that name, of a loss and of the directory itself. When the directory goes away, the
        // file goes with it, and macOS and Windows report only the directory.
        var kept: Raw = .empty;
        defer kept.deinit(gpa);
        var lines = std.mem.splitScalar(u8, out.items, 0);
        while (lines.next()) |line| {
            if (line.len == 0) continue;
            if (line[0] == 'x' or line.len == 1 or sameName(line[1..], name)) {
                kept.appendSlice(gpa, line) catch {};
                kept.append(gpa, 0) catch {};
            }
        }
        ret.* = C.str_init(t, kept.items);
        return C.RetOk;
    }
    ret.* = C.str_init(t, out.items);
    return C.RetOk;
}

/// Whether a name in the directory is the name of the watched file. On macOS and Windows the case is ignored, because
/// their file systems usually ignore it. The name in a change is the one on the disk, while the watched name is as the
/// script gave it.
fn sameName(a: []const u8, b: []const u8) bool {
    if (os_tag == .macos or os_tag == .windows) return std.ascii.eqlIgnoreCase(a, b);
    return std.mem.eql(u8, a, b);
}

/// Copies `s` to `buf` with a 0 after it. Returns null when it does not fit.
fn toZ(buf: []u8, s: []const u8) ?[:0]u8 {
    if (s.len >= buf.len) return null;
    @memcpy(buf[0..s.len], s);
    buf[s.len] = 0;
    return buf[0..s.len :0];
}

fn failOf(err: anyerror) Fail {
    return switch (err) {
        error.FileNotFound, error.NotFound => .not_found,
        error.AccessDenied, error.PermissionDenied => .permission_denied,
        error.NotDir => .not_a_directory,
        error.ProcessFdQuotaExceeded, error.SystemFdQuotaExceeded => .too_many_open_files,
        error.OutOfMemory, error.SystemResources => .out_of_memory,
        error.NameTooLong, error.BadPathName, error.InvalidUtf8, error.InvalidWtf8 => .invalid_argument,
        else => .unknown,
    };
}

// ---- Linux: inotify ----

const Inotify = struct {
    const linux = std.os.linux;
    const IN = linux.IN;
    const mask: u32 = IN.CREATE | IN.DELETE | IN.MODIFY | IN.ATTRIB | IN.CLOSE_WRITE | IN.MOVED_FROM | IN.MOVED_TO |
        IN.DELETE_SELF | IN.MOVE_SELF | IN.ONLYDIR;

    fd_: i32,
    root: []u8,
    recursive: bool,
    root_wd: i32,
    /// The directory of each watch, relative to `root` (`''` for `root`).
    dirs: std.AutoHashMapUnmanaged(i32, []u8),

    fn init(self: *Inotify, dir: []const u8, recursive: bool, fail: *Fail) FailError!void {
        const rc = linux.inotify_init1(IN.NONBLOCK | IN.CLOEXEC);
        switch (linux.errno(rc)) {
            .SUCCESS => {},
            .MFILE, .NFILE => {
                fail.* = .too_many_open_files;
                return error.Fail;
            },
            .NOMEM => {
                fail.* = .out_of_memory;
                return error.Fail;
            },
            else => {
                fail.* = .unknown;
                return error.Fail;
            },
        }
        self.* = .{
            .fd_ = @intCast(rc),
            .root = gpa.dupe(u8, dir) catch {
                _ = linux.close(@intCast(rc));
                fail.* = .out_of_memory;
                return error.Fail;
            },
            .recursive = recursive,
            .root_wd = -1,
            .dirs = .empty,
        };
        self.addDir("", null, fail) catch {
            self.deinit();
            return error.Fail;
        };
    }

    fn deinit(self: *Inotify) void {
        _ = linux.close(self.fd_);
        var it = self.dirs.valueIterator();
        while (it.next()) |v| gpa.free(v.*);
        self.dirs.deinit(gpa);
        gpa.free(self.root);
    }

    fn fd(self: *Inotify) i64 {
        return self.fd_;
    }

    /// Watches the directory `rel` and, when recursive, the directories under it. With `out`, the directory is new, and
    /// each entry in it is reported as `created`, because it may have come before the watch.
    fn addDir(self: *Inotify, rel: []const u8, out: ?*Raw, fail: *Fail) FailError!void {
        const full = (if (rel.len == 0) gpa.dupeSentinel(u8, self.root, 0) else std.mem.concatWithSentinel(gpa, u8, &.{ self.root, "/", rel }, 0)) catch {
            fail.* = .out_of_memory;
            return error.Fail;
        };
        defer gpa.free(full);
        // Below the root a link is not followed. An entry of the kind `.unknown` comes here too and can be a link.
        const rc = linux.inotify_add_watch(self.fd_, full, if (rel.len == 0) mask else mask | IN.DONT_FOLLOW);
        switch (linux.errno(rc)) {
            .SUCCESS => {},
            .NOSPC => {
                fail.* = .no_space;
                return error.Fail;
            },
            // A directory under the root that went away or cannot be read is left out.
            else => |e| {
                if (rel.len > 0) return;
                fail.* = switch (e) {
                    .NOENT => .not_found,
                    .ACCES => .permission_denied,
                    .NOTDIR => .not_a_directory,
                    .NOMEM => .out_of_memory,
                    else => .unknown,
                };
                return error.Fail;
            },
        }
        const wd: i32 = @intCast(rc);
        if (rel.len == 0) self.root_wd = wd;
        const name = gpa.dupe(u8, rel) catch {
            fail.* = .out_of_memory;
            return error.Fail;
        };
        const gop = self.dirs.getOrPut(gpa, wd) catch {
            gpa.free(name);
            fail.* = .out_of_memory;
            return error.Fail;
        };
        if (gop.found_existing) gpa.free(gop.value_ptr.*);
        gop.value_ptr.* = name;
        if (!self.recursive) return;

        const io = stdx.io();
        var dir = std.Io.Dir.cwd().openDir(io, full, .{ .iterate = true }) catch return;
        defer dir.close(io);
        var iter = dir.iterate();
        while (true) {
            const entry = (iter.next(io) catch break) orelse break;
            const child = joinRel(rel, entry.name) catch {
                fail.* = .out_of_memory;
                return error.Fail;
            };
            defer gpa.free(child);
            if (out) |o| push(o, 'c', child) catch {
                fail.* = .out_of_memory;
                return error.Fail;
            };
            // Some file systems do not give the kind of an entry (`.unknown`). Such an entry is tried as a directory.
            // For a file, `ONLYDIR` fails and `addDir` leaves it out.
            if (entry.kind == .directory or entry.kind == .unknown) try self.addDir(child, out, fail);
        }
    }

    /// Stops the watches of `rel` and the directories under it, because `rel` moved to another place.
    fn dropTree(self: *Inotify, rel: []const u8) void {
        var it = self.dirs.iterator();
        while (it.next()) |e| {
            const d = e.value_ptr.*;
            if (std.mem.eql(u8, d, rel) or (std.mem.startsWith(u8, d, rel) and d.len > rel.len and d[rel.len] == '/')) {
                _ = linux.inotify_rm_watch(self.fd_, e.key_ptr.*);
            }
        }
    }

    fn read(self: *Inotify, out: *Raw, ms: i64, fail: *Fail) FailError!void {
        try self.drain(out, fail);
        if (out.items.len > 0 or ms <= 0) return;
        var pfd = [_]std.posix.pollfd{.{ .fd = self.fd_, .events = std.posix.POLL.IN, .revents = 0 }};
        _ = std.posix.poll(&pfd, @intCast(ms)) catch {};
        try self.drain(out, fail);
    }

    fn drain(self: *Inotify, out: *Raw, fail: *Fail) FailError!void {
        var buf: [4096]u8 align(@alignOf(linux.inotify_event)) = undefined;
        while (true) {
            const rc = linux.read(self.fd_, &buf, buf.len);
            switch (linux.errno(rc)) {
                .SUCCESS => {},
                .INTR => continue,
                .AGAIN => return,
                else => {
                    fail.* = .unknown;
                    return error.Fail;
                },
            }
            if (rc == 0) return;
            var off: usize = 0;
            while (off < rc) {
                const ev: *const linux.inotify_event = @ptrCast(@alignCast(&buf[off]));
                off += @sizeOf(linux.inotify_event) + ev.len;
                self.event(ev, out, fail) catch |err| switch (err) {
                    error.OutOfMemory => {
                        fail.* = .out_of_memory;
                        return error.Fail;
                    },
                    error.Fail => return error.Fail,
                };
            }
        }
    }

    fn event(self: *Inotify, ev: *const linux.inotify_event, out: *Raw, fail: *Fail) (FailError || error{OutOfMemory})!void {
        if (ev.mask & IN.Q_OVERFLOW != 0) {
            try push(out, 'x', "");
            return;
        }
        const dir_rel = self.dirs.get(ev.wd) orelse return;
        if (ev.mask & IN.IGNORED != 0) {
            if (self.dirs.fetchRemove(ev.wd)) |e| gpa.free(e.value);
            return;
        }
        if (ev.mask & (IN.DELETE_SELF | IN.MOVE_SELF) != 0) {
            // For a directory other than the root, the watch of the directory above reports the change.
            if (ev.wd == self.root_wd) {
                try push(out, 'r', "");
                // A root that moved goes on under another path. Its changes would still be reported under the old one,
                // so remove the watches.
                if (ev.mask & IN.MOVE_SELF != 0) {
                    var it = self.dirs.keyIterator();
                    while (it.next()) |wd| _ = linux.inotify_rm_watch(self.fd_, wd.*);
                }
            }
            return;
        }
        const name = ev.getName() orelse return;
        const rel = try joinRel(dir_rel, name);
        defer gpa.free(rel);
        const is_dir = ev.mask & IN.ISDIR != 0;
        if (ev.mask & (IN.CREATE | IN.MOVED_TO) != 0) {
            try push(out, 'c', rel);
            if (is_dir and self.recursive) self.addDir(rel, out, fail) catch |err| switch (err) {
                // Past the limit of watches, the new directory is not watched. This is reported as a loss, and the
                // watch goes on.
                error.Fail => if (fail.* == .out_of_memory) return error.Fail else if (fail.* == .no_space) try push(out, 'x', ""),
            };
        } else if (ev.mask & (IN.DELETE | IN.MOVED_FROM) != 0) {
            try push(out, 'r', rel);
            if (is_dir and ev.mask & IN.MOVED_FROM != 0) self.dropTree(rel);
        } else if (ev.mask & (IN.MODIFY | IN.ATTRIB | IN.CLOSE_WRITE) != 0) {
            try push(out, 'm', rel);
        }
    }
};

// ---- macOS: FSEvents ----

const FsEvents = struct {
    const dispatch = std.c.dispatch;
    const CFAllocatorRef = ?*const anyopaque;
    const CFArrayRef = *const anyopaque;
    const CFStringRef = *const anyopaque;
    const StreamRef = *anyopaque;
    const Callback = *const fn (stream: StreamRef, info: ?*anyopaque, n: usize, paths: *anyopaque, flags: [*]const u32, ids: [*]const u64) callconv(.c) void;
    const Context = extern struct {
        version: i32,
        info: ?*anyopaque,
        retain: ?*const anyopaque,
        release: ?*const anyopaque,
        copy_description: ?*const anyopaque,
    };
    const since_now: u64 = std.math.maxInt(u64);
    const utf8: u32 = 0x8000100;
    // `FSEventStreamCreateFlags`.
    const flag_no_defer: u32 = 0x2;
    const flag_watch_root: u32 = 0x4;
    const flag_file_events: u32 = 0x10;
    // `FSEventStreamEventFlags`.
    const ev_must_scan: u32 = 0x1;
    const ev_user_dropped: u32 = 0x2;
    const ev_kernel_dropped: u32 = 0x4;
    const ev_history_done: u32 = 0x10;
    const ev_root_changed: u32 = 0x20;
    const ev_created: u32 = 0x100;
    const ev_removed: u32 = 0x200;
    const ev_inode_meta: u32 = 0x400;
    const ev_renamed: u32 = 0x800;
    const ev_modified: u32 = 0x1000;
    const ev_finder_info: u32 = 0x2000;
    const ev_owner: u32 = 0x4000;
    const ev_xattr: u32 = 0x8000;
    const ev_item_any: u32 = ev_created | ev_removed | ev_inode_meta | ev_renamed | ev_modified | ev_finder_info |
        ev_owner | ev_xattr;

    const Syms = struct {
        FSEventStreamCreate: *const fn (CFAllocatorRef, Callback, *const Context, CFArrayRef, u64, f64, u32) callconv(.c) ?StreamRef,
        FSEventStreamSetDispatchQueue: *const fn (StreamRef, ?dispatch.queue_t) callconv(.c) void,
        FSEventStreamStart: *const fn (StreamRef) callconv(.c) bool,
        FSEventStreamStop: *const fn (StreamRef) callconv(.c) void,
        FSEventStreamInvalidate: *const fn (StreamRef) callconv(.c) void,
        FSEventStreamRelease: *const fn (StreamRef) callconv(.c) void,
        CFRelease: *const fn (*const anyopaque) callconv(.c) void,
        CFArrayCreate: *const fn (CFAllocatorRef, [*]const usize, i32, ?*const anyopaque) callconv(.c) ?CFArrayRef,
        CFStringCreateWithCString: *const fn (CFAllocatorRef, [*:0]const u8, u32) callconv(.c) ?CFStringRef,
    };

    lib: std.DynLib,
    syms: Syms,
    queue: dispatch.queue_t,
    stream: StreamRef,
    /// The real path of the watched directory. The paths that FSEvents gives start with it.
    real_root: []u8,
    recursive: bool,
    /// The callback writes to this pipe to wake a waiter, and `read` reads from it.
    pipe: [2]std.c.fd_t,
    /// `pending` holds the changes that the callback took and `read` did not take yet. `lock` guards it.
    lock: std.c.pthread_mutex_t,
    pending: Raw,
    /// The paths that this watch saw exist. FSEvents keeps the flags of a path for a while, so a file that was made
    /// and is written later comes with `ItemCreated` again. A path that is in this map is therefore `modified`. Only
    /// the callback uses the map.
    known: std.StringHashMapUnmanaged(void),
    /// The wall clock when the watch began. A file with `ItemCreated` that was born before this time is an old one.
    start_ns: i128,
    /// The monotonic clock at the start, for `pre_start_window_ns`.
    start_mono: i128,

    fn init(self: *FsEvents, dir: []const u8, recursive: bool, fail: *Fail) FailError!void {
        var path_buf: [std.c.PATH_MAX]u8 = undefined;
        const dir_z = toZ(&path_buf, dir) orelse {
            fail.* = .invalid_argument;
            return error.Fail;
        };
        var real_buf: [std.c.PATH_MAX]u8 = undefined;
        const real = std.c.realpath(dir_z, &real_buf) orelse {
            fail.* = .not_found;
            return error.Fail;
        };
        var lib = std.DynLib.open("/System/Library/Frameworks/CoreServices.framework/CoreServices") catch {
            fail.* = .unsupported;
            return error.Fail;
        };
        var syms: Syms = undefined;
        const info = @typeInfo(Syms).@"struct";
        inline for (info.field_names, info.field_types) |f_name, f_type| {
            @field(syms, f_name) = lib.lookup(f_type, f_name) orelse {
                lib.close();
                fail.* = .unsupported;
                return error.Fail;
            };
        }
        self.* = .{
            .lib = lib,
            .syms = syms,
            .queue = undefined,
            .stream = undefined,
            .real_root = gpa.dupe(u8, std.mem.span(real)) catch {
                lib.close();
                fail.* = .out_of_memory;
                return error.Fail;
            },
            .recursive = recursive,
            .pipe = undefined,
            .lock = .{},
            .pending = .empty,
            .known = .empty,
            .start_ns = realNs(),
            .start_mono = monoNs(),
        };
        errdefer {
            gpa.free(self.real_root);
            self.lib.close();
        }
        if (std.c.pipe(&self.pipe) != 0) {
            fail.* = .too_many_open_files;
            return error.Fail;
        }
        errdefer {
            _ = std.c.close(self.pipe[0]);
            _ = std.c.close(self.pipe[1]);
        }
        for (self.pipe) |p| {
            const fl = std.c.fcntl(p, std.c.F.GETFL);
            _ = std.c.fcntl(p, std.c.F.SETFL, fl | @as(c_int, @bitCast(std.c.O{ .NONBLOCK = true })));
            _ = std.c.fcntl(p, std.c.F.SETFD, @as(c_int, std.c.FD_CLOEXEC));
        }
        self.queue = dispatch.queue_create("cyber-os-watch", null) orelse {
            fail.* = .out_of_memory;
            return error.Fail;
        };
        errdefer self.queue.as_object().release();

        const real_z = gpa.dupeSentinel(u8, self.real_root, 0) catch {
            fail.* = .out_of_memory;
            return error.Fail;
        };
        defer gpa.free(real_z);
        const cf_path = syms.CFStringCreateWithCString(null, real_z, utf8) orelse {
            fail.* = .out_of_memory;
            return error.Fail;
        };
        defer syms.CFRelease(cf_path);
        const values = [_]usize{@intFromPtr(cf_path)};
        const cf_paths = syms.CFArrayCreate(null, &values, 1, null) orelse {
            fail.* = .out_of_memory;
            return error.Fail;
        };
        defer syms.CFRelease(cf_paths);
        const ctx: Context = .{ .version = 0, .info = self, .retain = null, .release = null, .copy_description = null };
        self.stream = syms.FSEventStreamCreate(null, callback, &ctx, cf_paths, since_now, 0.01, flag_no_defer | flag_watch_root | flag_file_events) orelse {
            fail.* = .out_of_memory;
            return error.Fail;
        };
        syms.FSEventStreamSetDispatchQueue(self.stream, self.queue);
        if (!syms.FSEventStreamStart(self.stream)) {
            syms.FSEventStreamInvalidate(self.stream);
            syms.FSEventStreamRelease(self.stream);
            fail.* = .unknown;
            return error.Fail;
        }
    }

    fn deinit(self: *FsEvents) void {
        self.syms.FSEventStreamStop(self.stream);
        self.syms.FSEventStreamInvalidate(self.stream);
        // Wait until a callback that runs now has ended, before the state goes away.
        dispatch.sync_f(self.queue, null, noop);
        self.syms.FSEventStreamRelease(self.stream);
        self.queue.as_object().release();
        _ = std.c.close(self.pipe[0]);
        _ = std.c.close(self.pipe[1]);
        self.pending.deinit(gpa);
        var it = self.known.keyIterator();
        while (it.next()) |k| gpa.free(k.*);
        self.known.deinit(gpa);
        gpa.free(self.real_root);
        self.lib.close();
    }

    fn noop(_: ?*anyopaque) callconv(.c) void {}

    fn tsNs(ts: std.c.timespec) i128 {
        return @as(i128, ts.sec) * std.time.ns_per_s + ts.nsec;
    }

    /// For how long after the start a change is left out when its path has not changed since the start.
    const pre_start_window_ns: i128 = 2 * std.time.ns_per_s;

    fn monoNs() i128 {
        var ts: std.c.timespec = undefined;
        _ = std.c.clock_gettime(.MONOTONIC, &ts);
        return tsNs(ts);
    }

    fn realNs() i128 {
        var ts: std.c.timespec = undefined;
        _ = std.c.clock_gettime(.REALTIME, &ts);
        return tsNs(ts);
    }

    fn fd(self: *FsEvents) i64 {
        return self.pipe[0];
    }

    fn callback(_: StreamRef, info: ?*anyopaque, n: usize, paths_ptr: *anyopaque, flags_ptr: [*]const u32, _: [*]const u64) callconv(.c) void {
        const self: *FsEvents = @ptrCast(@alignCast(info));
        const paths: [*]const [*:0]const u8 = @ptrCast(@alignCast(paths_ptr));
        _ = std.c.pthread_mutex_lock(&self.lock);
        defer _ = std.c.pthread_mutex_unlock(&self.lock);
        const before = self.pending.items.len;
        for (0..n) |i| {
            self.event(std.mem.span(paths[i]), flags_ptr[i]) catch {};
        }
        if (self.pending.items.len != before) {
            const b = [1]u8{1};
            _ = std.c.write(self.pipe[1], &b, 1);
        }
    }

    fn event(self: *FsEvents, path: []const u8, flags: u32) error{OutOfMemory}!void {
        if (flags & ev_history_done != 0) return;
        if (flags & (ev_must_scan | ev_user_dropped | ev_kernel_dropped) != 0) {
            try push(&self.pending, 'x', "");
            return;
        }
        const rel = if (std.mem.eql(u8, path, self.real_root))
            ""
        else if (path.len > self.real_root.len and std.mem.startsWith(u8, path, self.real_root) and path[self.real_root.len] == '/')
            path[self.real_root.len + 1 ..]
        else if (std.mem.eql(u8, self.real_root, "/") and path.len > 1)
            path[1..]
        else
            return;
        // Look at the path without following a link, because a link that points nowhere also exists.
        var st: std.c.Stat = undefined;
        const exists = exists: {
            var buf: [std.c.PATH_MAX]u8 = undefined;
            const z = toZ(&buf, path) orelse break :exists false;
            break :exists std.c.fstatat(std.c.AT.FDCWD, z, &st, std.c.AT.SYMLINK_NOFOLLOW) == 0;
        };
        if (rel.len == 0) {
            if (flags & ev_root_changed != 0 and !exists) try push(&self.pending, 'r', "");
            return;
        }
        if (!self.recursive and std.mem.indexOfScalar(u8, rel, '/') != null) return;
        if (flags & ev_item_any == 0) return;
        if (!exists) {
            // `ItemCreated` can come from long ago. So a file that seems to be made and removed before this callback is
            // reported as `removed` too. Otherwise the removal of a file that only looked new would be lost.
            if (self.known.fetchRemove(path)) |e| gpa.free(e.key);
            try push(&self.pending, 'r', rel);
            return;
        }
        // FSEvents also hands changes from just before the stream began, so a path that has not changed since then is
        // left out.
        // This is done only near the start. Later, the wall clock could have been set back, and on a file system with
        // whole seconds (HFS+, exFAT) the changes of the first second would be dropped for good.
        if (monoNs() - self.start_mono < pre_start_window_ns and tsNs(st.ctime()) < self.start_ns) return;
        var kind: u8 = 'm';
        if (!self.known.contains(path)) {
            // A file born before the watch is an old one, whatever flags it carries. A file that was removed and made
            // again in the same event was replaced, like when an editor saves it.
            const fresh = flags & ev_created != 0 and flags & ev_removed == 0 and tsNs(st.birthtime()) >= self.start_ns;
            if (flags & ev_renamed != 0 or fresh) kind = 'c';
            const key = try gpa.dupe(u8, path);
            self.known.put(gpa, key, {}) catch {
                gpa.free(key);
                return error.OutOfMemory;
            };
        }
        try push(&self.pending, kind, rel);
    }

    fn read(self: *FsEvents, out: *Raw, ms: i64, fail: *Fail) FailError!void {
        self.take(out, fail) catch return error.Fail;
        if (out.items.len > 0 or ms <= 0) return;
        var pfd = [_]std.posix.pollfd{.{ .fd = self.pipe[0], .events = std.posix.POLL.IN, .revents = 0 }};
        _ = std.posix.poll(&pfd, @intCast(ms)) catch {};
        self.take(out, fail) catch return error.Fail;
    }

    fn take(self: *FsEvents, out: *Raw, fail: *Fail) error{Fail}!void {
        var b: [64]u8 = undefined;
        while (std.c.read(self.pipe[0], &b, b.len) > 0) {}
        _ = std.c.pthread_mutex_lock(&self.lock);
        defer _ = std.c.pthread_mutex_unlock(&self.lock);
        out.appendSlice(gpa, self.pending.items) catch {
            fail.* = .out_of_memory;
            return error.Fail;
        };
        self.pending.clearRetainingCapacity();
    }
};

// ---- Windows: ReadDirectoryChangesW ----

const WinDir = struct {
    const w = std.os.windows;
    const HANDLE = w.HANDLE;
    const BOOL = w.BOOL;
    const DWORD = u32;
    const Overlapped = extern struct {
        internal: usize = 0,
        internal_high: usize = 0,
        offset: u32 = 0,
        offset_high: u32 = 0,
        event: ?HANDLE = null,
    };
    const k32 = struct {
        extern "kernel32" fn CreateFileW(name: [*:0]const u16, access: DWORD, share: DWORD, sa: ?*anyopaque, disposition: DWORD, flags: DWORD, template: ?HANDLE) callconv(.winapi) HANDLE;
        extern "kernel32" fn CreateEventW(sa: ?*anyopaque, manual: BOOL, initial: BOOL, name: ?[*:0]const u16) callconv(.winapi) ?HANDLE;
        extern "kernel32" fn ResetEvent(h: HANDLE) callconv(.winapi) BOOL;
        extern "kernel32" fn ReadDirectoryChangesW(dir: HANDLE, buf: *anyopaque, len: DWORD, subtree: BOOL, filter: DWORD, returned: ?*DWORD, ov: *Overlapped, routine: ?*anyopaque) callconv(.winapi) BOOL;
        extern "kernel32" fn GetOverlappedResult(h: HANDLE, ov: *Overlapped, n: *DWORD, wait: BOOL) callconv(.winapi) BOOL;
        extern "kernel32" fn WaitForSingleObject(h: HANDLE, ms: DWORD) callconv(.winapi) DWORD;
        extern "kernel32" fn CancelIoEx(h: HANDLE, ov: ?*Overlapped) callconv(.winapi) BOOL;
        extern "kernel32" fn CloseHandle(h: HANDLE) callconv(.winapi) BOOL;
        extern "kernel32" fn GetLastError() callconv(.winapi) DWORD;
        extern "kernel32" fn Sleep(ms: DWORD) callconv(.winapi) void;
        extern "kernel32" fn GetFileAttributesW(name: [*:0]const u16) callconv(.winapi) DWORD;
    };
    const FILE_LIST_DIRECTORY: DWORD = 0x1;
    const SHARE_ALL: DWORD = 0x1 | 0x2 | 0x4;
    const OPEN_EXISTING: DWORD = 3;
    const FLAG_BACKUP_SEMANTICS: DWORD = 0x02000000;
    const FLAG_OVERLAPPED: DWORD = 0x40000000;
    // FILE_NOTIFY_CHANGE_FILE_NAME | DIR_NAME | ATTRIBUTES | SIZE | LAST_WRITE | CREATION
    const FILTER: DWORD = 0x1 | 0x2 | 0x4 | 0x8 | 0x10 | 0x40;
    const buf_len = 64 * 1024;

    dir: HANDLE,
    event: HANDLE,
    ov: Overlapped,
    buf: []align(4) u8,
    /// The path of the directory in UTF-16 with the `\\?\` prefix, used to look up the path that a change names: that
    /// path can be over 260 units when the directory is not.
    root16: [:0]u16,
    recursive: bool,
    /// A read is in flight.
    armed: bool,
    /// The directory went away, so nothing more comes.
    gone: bool,

    fn init(self: *WinDir, dir: []const u8, recursive: bool, fail: *Fail) FailError!void {
        const root16 = win_path.prefixedW(gpa, dir, true) catch |err| {
            fail.* = if (err == error.OutOfMemory) .out_of_memory else .invalid_argument;
            return error.Fail;
        };
        const h = k32.CreateFileW(root16.ptr, FILE_LIST_DIRECTORY, SHARE_ALL, null, OPEN_EXISTING, FLAG_BACKUP_SEMANTICS | FLAG_OVERLAPPED, null);
        if (h == w.INVALID_HANDLE_VALUE) {
            fail.* = switch (k32.GetLastError()) {
                2, 3 => .not_found,
                5 => .permission_denied,
                267 => .not_a_directory,
                else => .unknown,
            };
            gpa.free(root16);
            return error.Fail;
        }
        const ev = k32.CreateEventW(null, .TRUE, .FALSE, null) orelse {
            _ = k32.CloseHandle(h);
            gpa.free(root16);
            fail.* = .out_of_memory;
            return error.Fail;
        };
        const buf = gpa.alignedAlloc(u8, .@"4", buf_len) catch {
            _ = k32.CloseHandle(ev);
            _ = k32.CloseHandle(h);
            gpa.free(root16);
            fail.* = .out_of_memory;
            return error.Fail;
        };
        self.* = .{ .dir = h, .event = ev, .ov = .{ .event = ev }, .buf = buf, .root16 = root16, .recursive = recursive, .armed = false, .gone = false };
        if (!self.arm()) {
            self.deinit();
            fail.* = .unknown;
            return error.Fail;
        }
    }

    fn arm(self: *WinDir) bool {
        _ = k32.ResetEvent(self.event);
        self.ov = .{ .event = self.event };
        self.armed = k32.ReadDirectoryChangesW(self.dir, self.buf.ptr, buf_len, if (self.recursive) .TRUE else .FALSE, FILTER, null, &self.ov, null) != .FALSE;
        return self.armed;
    }

    fn deinit(self: *WinDir) void {
        if (self.armed) {
            _ = k32.CancelIoEx(self.dir, &self.ov);
            var n: DWORD = 0;
            _ = k32.GetOverlappedResult(self.dir, &self.ov, &n, .TRUE);
        }
        _ = k32.CloseHandle(self.event);
        _ = k32.CloseHandle(self.dir);
        gpa.free(self.buf);
        gpa.free(self.root16);
    }

    fn fd(_: *WinDir) i64 {
        return -1;
    }

    fn read(self: *WinDir, out: *Raw, ms: i64, fail: *Fail) FailError!void {
        if (self.gone or !self.armed) {
            // Nothing more comes. Still wait as asked, so that the caller does not run in a busy loop.
            if (ms > 0) k32.Sleep(@intCast(ms));
            return;
        }
        if (k32.WaitForSingleObject(self.event, @intCast(ms)) != 0) return;
        var n: DWORD = 0;
        if (k32.GetOverlappedResult(self.dir, &self.ov, &n, .FALSE) == .FALSE) {
            // The read failed. When the next read cannot start, the directory went away. Otherwise changes were lost.
            self.armed = false;
            if (self.arm()) {
                push(out, 'x', "") catch {};
            } else {
                self.gone = true;
                push(out, 'r', "") catch {};
            }
            return;
        }
        self.armed = false;
        if (n == 0) {
            // There were more changes than the buffer holds.
            push(out, 'x', "") catch {};
        } else {
            self.parse(out, n) catch {
                fail.* = .out_of_memory;
                return error.Fail;
            };
        }
        if (!self.arm()) {
            self.gone = true;
            push(out, 'r', "") catch {};
        }
    }

    fn isDir(self: *WinDir, name16: []const u16) error{OutOfMemory}!bool {
        // A `\\?\` path keeps a doubled separator, so none is added after a root such as `C:\`.
        const n_sep: usize = if (self.root16.len > 0 and self.root16[self.root16.len - 1] == '\\') 0 else 1;
        const full = try gpa.allocSentinel(u16, self.root16.len + n_sep + name16.len, 0);
        defer gpa.free(full);
        @memcpy(full[0..self.root16.len], self.root16);
        if (n_sep == 1) full[self.root16.len] = '\\';
        @memcpy(full[self.root16.len + n_sep ..], name16);
        const attrs = k32.GetFileAttributesW(full.ptr);
        return attrs != 0xFFFFFFFF and attrs & 0x10 != 0;
    }

    fn parse(self: *WinDir, out: *Raw, n: DWORD) error{OutOfMemory}!void {
        var off: usize = 0;
        while (off + 12 <= n) {
            const next = std.mem.readInt(u32, self.buf[off..][0..4], .little);
            const action = std.mem.readInt(u32, self.buf[off + 4 ..][0..4], .little);
            const name_len = std.mem.readInt(u32, self.buf[off + 8 ..][0..4], .little);
            const name_bytes = self.buf[off + 12 ..][0..name_len];
            const name16 = std.mem.bytesAsSlice(u16, @as([]align(2) u8, @alignCast(name_bytes)));
            const kind: u8 = switch (action) {
                1, 5 => 'c',
                2, 4 => 'r',
                3 => 'm',
                else => 0,
            };
            if (kind == 'm' and try self.isDir(name16)) {
                // A directory is `modified` when a path in it comes or goes. That change is reported for the path
                // itself, and Linux and macOS do not report the directory either.
            } else if (kind != 0) {
                // Convert straight into `out`. WTF-8 takes at most 3 bytes for each UTF-16 unit.
                try out.ensureUnusedCapacity(gpa, name16.len * 3 + 2);
                out.appendAssumeCapacity(kind);
                const len = std.unicode.wtf16LeToWtf8(out.unusedCapacitySlice(), name16);
                out.items.len += len;
                out.appendAssumeCapacity(0);
            }
            if (next == 0) break;
            off += next;
        }
    }
};
