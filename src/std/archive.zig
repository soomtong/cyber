//! Kernels of the `archive` module: tar (plain, gzip, zstd, xz) and zip, read as a stream of entries and written
//! entry by entry. `docs/decisions/project_std_archive.md`.
//!
//! Only the formats are here. What an entry may do on the disk (its name, its links, the limits) is decided in
//! `archive.cy`, which calls `_save` to write the content of an entry to a file that it checked.
//!
//! The tar reader and writer are written here rather than taken from `std.tar`, which gives no mtime, fails on a hard
//! link, and writes no pax header. The compression is `std.compress`.

const std = @import("std");
const builtin = @import("builtin");
const stdx = @import("stdx");
const C = @import("../capi.zig");
const cli = @import("../cli.zig");
const zErrFunc = cli.zErrFunc;
const flate = std.compress.flate;
const zstd = std.compress.zstd;
const Crc32 = std.hash.Crc32;
const Io = std.Io;

pub const Src = @embedFile("archive.cy");

pub fn bind(_: ?*C.VM, mod: ?*C.Sym) callconv(.c) C.Bytes {
    C.mod_std(mod.?);
    for (funcs) |e| {
        C.mod_add_func(mod.?, e.@"0", e.@"1");
    }
    return C.to_bytes(Src);
}

const funcs = [_]struct { []const u8, C.BindFunc }{
    .{ "_open", zErrFunc(open) },
    .{ "_format", zErrFunc(format) },
    .{ "_next", zErrFunc(next) },
    .{ "_read", zErrFunc(read) },
    .{ "_save", zErrFunc(save) },
    .{ "_create", zErrFunc(create) },
    .{ "_add", zErrFunc(add) },
    .{ "_finish", zErrFunc(finish) },
    .{ "_free", zErrFunc(freeHandle) },
};

const gpa = std.heap.c_allocator;
const is_windows = builtin.os.tag == .windows;

/// Mirrored by `Format` in `archive.cy`.
const Format = enum(i64) {
    tar = 0,
    tar_gz = 1,
    tar_zst = 2,
    tar_xz = 3,
    zip = 4,
};

/// Mirrored by `Kind` in `archive.cy`.
const Kind = enum(i64) {
    end = 0,
    file = 1,
    dir = 2,
    symlink = 3,
    hardlink = 4,
    /// A device, a FIFO or a kind that is not known.
    other = 5,
};

/// Mirrored by `archive_error` in `archive.cy`.
const Fail = enum(i64) {
    none = 0,
    not_found = 1,
    permission_denied = 2,
    already_exists = 3,
    not_a_directory = 4,
    is_a_directory = 5,
    no_space = 6,
    name_too_long = 7,
    read_only = 8,
    out_of_memory = 9,
    invalid_argument = 10,
    unsupported = 11,
    unknown = 12,
    invalid_archive = 13,
    too_big = 14,
};

fn failOf(err: anyerror) Fail {
    return switch (err) {
        error.FileNotFound => .not_found,
        error.AccessDenied, error.PermissionDenied => .permission_denied,
        error.PathAlreadyExists => .already_exists,
        error.NotDir => .not_a_directory,
        error.IsDir => .is_a_directory,
        error.NoSpaceLeft, error.DiskQuota => .no_space,
        error.NameTooLong => .name_too_long,
        error.ReadOnlyFileSystem => .read_only,
        error.OutOfMemory => .out_of_memory,
        error.BadPathName, error.InvalidUtf8, error.InvalidWtf8, error.InvalidArgument => .invalid_argument,
        error.Unsupported => .unsupported,
        error.InvalidArchive => .invalid_archive,
        error.TooBig => .too_big,
        else => .unknown,
    };
}

fn failCode(err: anyerror) i64 {
    return @intFromEnum(failOf(err));
}

/// The most memory that xz takes. It unpacks a whole block at a time, and `xz` without `-T` writes one block for
/// the whole file, so a larger block is `error.TooBig`.
const xz_memory_max = 1 << 30;
/// The largest zstd window that is read, as in `compress`.
const zstd_window_max = 1 << 27;
/// The longest name of a GNU long name or long link entry, and the largest pax header.
const name_max = 64 * 1024;
const pax_max = 1024 * 1024;
/// The largest central directory of a zip that is read.
const central_max = 256 * 1024 * 1024;
/// The longest target of a symbolic link in a zip.
const zip_link_max = 4096;
/// How much of a tar stream is read after its end marker, so that the checksum of a gzip stream is checked.
const tail_max = 16 * 1024 * 1024;

// ---------------------------------------------------------------------------------------------------------------------
// Handles.

const Handle = union(enum) {
    reader: *Reader,
    writer: *Writer,

    fn destroy(h: Handle) void {
        switch (h) {
            .reader => |r| r.destroy(),
            .writer => |w| w.destroy(),
        }
    }
};

const Entry = struct {
    handle: Handle,
    vm: *C.VM,
    cleanup_id: u64,
};

var table: std.AutoHashMapUnmanaged(usize, Entry) = .empty;
var next_id: usize = 1;
var table_lock: Io.Mutex = .init;

fn get(id_n: i64) ?Handle {
    const id = std.math.cast(usize, id_n) orelse return null;
    const io = stdx.io();
    table_lock.lockUncancelable(io);
    defer table_lock.unlock(io);
    const e = table.get(id) orelse return null;
    return e.handle;
}

fn take(id: usize) ?Entry {
    const io = stdx.io();
    table_lock.lockUncancelable(io);
    defer table_lock.unlock(io);
    const e = table.fetchRemove(id) orelse return null;
    return e.value;
}

/// The cleanup of a handle that went away without its `@deinit` (a panic, an interrupt, the end of the VM).
fn cleanup(ctx: ?*anyopaque) callconv(.c) void {
    const e = take(@intFromPtr(ctx)) orelse return;
    e.handle.destroy();
}

/// Registers `h` and returns its id. Destroys `h` when it cannot.
fn register(t: *C.Thread, h: Handle) !usize {
    const io = stdx.io();
    table_lock.lockUncancelable(io);
    defer table_lock.unlock(io);
    const id = next_id;
    table.put(gpa, id, .{ .handle = h, .vm = C.thread_vm(t), .cleanup_id = 0 }) catch {
        h.destroy();
        return error.OutOfMemory;
    };
    next_id += 1;
    const cleanup_id = C.thread_add_cleanup(t, cleanup, @ptrFromInt(id));
    if (cleanup_id == 0) {
        _ = table.remove(id);
        h.destroy();
        return error.OutOfMemory;
    }
    table.getPtr(id).?.cleanup_id = cleanup_id;
    return id;
}

/// `fn _free(id int)`: the `@deinit` of a `Reader` or a `Writer`. A `Writer` that did not finish removes its file.
fn freeHandle(t: *C.Thread) anyerror!C.Ret {
    _ = C.thread_ret(t, void);
    const id = std.math.cast(usize, C.thread_int(t)) orelse return C.RetOk;
    const e = take(id) orelse return C.RetOk;
    C.vm_remove_cleanup(e.vm, e.cleanup_id);
    e.handle.destroy();
    return C.RetOk;
}

// ---------------------------------------------------------------------------------------------------------------------
// Reading.

const Dec = union(enum) {
    none,
    flate: flate.Decompress,
    zstd: zstd.Decompress,
    xz: std.compress.xz.Decompress,
};

const ZipEntry = struct {
    method: u16 = 0,
    crc: u32 = 0,
    csize: u32 = 0,
    usize: u32 = 0,
    offset: u32 = 0,
    name: []const u8 = "",
    encrypted: bool = false,
    /// A directory, which has no content to read.
    dir: bool = false,
};

const Reader = struct {
    file: Io.File,
    fr: Io.File.Reader,
    fr_buf: [64 * 1024]u8 = undefined,
    format: Format = .tar,
    /// Holds the memory of xz, which unpacks a whole block at a time.
    held: LimitedAllocator,
    window: []u8 = &.{},
    dec: Dec = .none,

    /// The bytes of the content of the current entry that were not read yet.
    remain: u64 = 0,
    /// tar: the padding after the content of the current entry.
    pad: u64 = 0,
    /// tar: the end marker was read.
    ended: bool = false,
    /// gzip: the checksum and length of the current member, which Zig reads without checking.
    crc: Crc32 = .init(),
    member_len: u64 = 0,
    name: std.ArrayList(u8) = .empty,
    link: std.ArrayList(u8) = .empty,

    /// zip: the central directory, where the next entry starts in it, and how many entries are left.
    central: []u8 = &.{},
    central_pos: usize = 0,
    central_left: u32 = 0,
    zentry: ZipEntry = .{},
    /// zip: the content of the current entry was positioned, and its checksum was checked.
    zstarted: bool = false,
    zchecked: bool = false,

    fn destroy(r: *Reader) void {
        switch (r.dec) {
            .xz => |*d| d.deinit(),
            else => {},
        }
        r.file.close(stdx.io());
        if (r.window.len > 0) gpa.free(r.window);
        if (r.central.len > 0) gpa.free(r.central);
        r.name.deinit(gpa);
        r.link.deinit(gpa);
        gpa.destroy(r);
    }

    /// The stream of the tar.
    fn src(r: *Reader) *Io.Reader {
        return switch (r.dec) {
            .none => &r.fr.interface,
            .flate => |*d| &d.reader,
            .zstd => |*d| &d.reader,
            .xz => |*d| &d.reader,
        };
    }

    /// The error of a failed read: the error of the file, or a damaged stream.
    fn readErr(r: *Reader) anyerror {
        if (r.fr.err) |e| return e;
        if (r.held.hit) return error.TooBig;
        return error.InvalidArchive;
    }

    /// Reads at most `buf.len` bytes of the tar stream. Returns 0 only at its end. The members of a gzip stream are
    /// checked and followed.
    fn pull(r: *Reader, buf: []u8) !usize {
        while (true) {
            const n = r.src().readSliceShort(buf) catch return r.readErr();
            if (r.dec == .flate) {
                r.crc.update(buf[0..n]);
                r.member_len += n;
            }
            if (n > 0 or buf.len == 0) return n;
            if (r.dec != .flate) return 0;
            const m = switch (r.dec.flate.container_metadata) {
                .gzip => |m| m,
                else => return error.InvalidArchive,
            };
            if (m.crc != r.crc.final() or m.count != @as(u32, @truncate(r.member_len))) return error.InvalidArchive;
            // Another member follows, as in files joined with `cat` or written by `bgzip`. Anything else after the
            // stream (the zeros of a tape block) is ignored, as `gzip -d` does.
            const b = r.fr.interface.peekByte() catch |err| switch (err) {
                error.EndOfStream => return 0,
                else => return r.readErr(),
            };
            if (b != 0x1f) return 0;
            r.dec = .{ .flate = .init(&r.fr.interface, .gzip, r.window) };
            r.crc = .init();
            r.member_len = 0;
        }
    }

    /// Fills `buf` from the tar stream. Returns less than `buf.len` only at its end.
    fn pullFull(r: *Reader, buf: []u8) !usize {
        var got: usize = 0;
        while (got < buf.len) {
            const n = try r.pull(buf[got..]);
            if (n == 0) break;
            got += n;
        }
        return got;
    }

    fn pullExact(r: *Reader, buf: []u8) !void {
        if (try r.pullFull(buf) != buf.len) return error.InvalidArchive;
    }

    fn discard(r: *Reader, n: u64) !void {
        var left = n;
        var scratch: [8192]u8 = undefined;
        while (left > 0) {
            const want: usize = @intCast(@min(left, scratch.len));
            try r.pullExact(scratch[0..want]);
            left -= want;
        }
    }
};

/// `fn _open(path str, limit int) -> int`: opens an archive for reading. Returns its id, or minus a `Fail`. `limit`
/// holds the memory of xz.
fn open(t: *C.Thread) anyerror!C.Ret {
    const ret = C.thread_ret(t, i64);
    const path = C.str_bytes(C.thread_str(t));
    const limit: usize = std.math.cast(usize, @max(0, C.thread_int(t))) orelse std.math.maxInt(usize);
    const r = openReader(path, limit) catch |err| {
        if (err == error.OutOfMemory) return err;
        ret.* = -failCode(err);
        return C.RetOk;
    };
    ret.* = @intCast(try register(t, .{ .reader = r }));
    return C.RetOk;
}

fn openReader(path: []const u8, limit: usize) !*Reader {
    const io = stdx.io();
    const file = try Io.Dir.cwd().openFile(io, path, .{});
    const r = gpa.create(Reader) catch |err| {
        file.close(io);
        return err;
    };
    r.* = .{
        .file = file,
        .fr = undefined,
        .held = .{ .cap = @min(limit +| limit +| (1 << 20), xz_memory_max) },
    };
    r.fr = Io.File.Reader.init(file, io, &r.fr_buf);
    errdefer r.destroy();

    const head = r.fr.interface.peek(6) catch |err| switch (err) {
        error.EndOfStream => r.fr.interface.buffered(),
        else => return r.readErr(),
    };
    if (head.len >= 4 and std.mem.eql(u8, head[0..2], "PK") and
        (std.mem.eql(u8, head[2..4], "\x03\x04") or std.mem.eql(u8, head[2..4], "\x05\x06")))
    {
        r.format = .zip;
        try zipOpen(r);
        return r;
    }
    if (head.len >= 2 and head[0] == 0x1f and head[1] == 0x8b) {
        r.format = .tar_gz;
        r.window = try gpa.alloc(u8, flate.max_window_len);
        r.dec = .{ .flate = .init(&r.fr.interface, .gzip, r.window) };
    } else if (head.len >= 4 and std.mem.eql(u8, head[0..4], "\x28\xb5\x2f\xfd")) {
        r.format = .tar_zst;
        r.window = try gpa.alloc(u8, zstd.default_window_len + zstd.block_size_max);
        r.dec = .{ .zstd = .init(&r.fr.interface, r.window, .{}) };
        _ = r.src().peek(1) catch {
            const oversize = if (r.dec.zstd.err) |e| e == error.WindowOversize else false;
            if (!oversize) return r.readErr();
            // The frame asks for a larger window, like those that `zstd --long` writes.
            gpa.free(r.window);
            r.window = &.{};
            r.window = try gpa.alloc(u8, zstd_window_max + zstd.block_size_max);
            try r.fr.seekTo(0);
            r.dec = .{ .zstd = .init(&r.fr.interface, r.window, .{ .window_len = zstd_window_max }) };
        };
    } else if (head.len >= 6 and std.mem.eql(u8, head[0..6], "\xfd7zXZ\x00")) {
        r.format = .tar_xz;
        const alloc = r.held.allocator();
        const buffer = try alloc.alloc(u8, 1 << 16);
        r.dec = .{ .xz = std.compress.xz.Decompress.init(&r.fr.interface, alloc, buffer) catch |err| {
            alloc.free(buffer);
            if (err == error.OutOfMemory) return err;
            return r.readErr();
        } };
    } else if (head.len >= 3 and std.mem.eql(u8, head[0..3], "BZh")) {
        return error.Unsupported;
    }
    // The first block must be a tar header, or the end marker of an empty tar.
    const block = r.src().peek(512) catch return r.readErr();
    if (!std.mem.allEqual(u8, block, 0) and !checksumOk(block[0..512])) return error.InvalidArchive;
    return r;
}

/// `fn _format(id int) -> int`.
fn format(t: *C.Thread) anyerror!C.Ret {
    const ret = C.thread_ret(t, i64);
    const h = get(C.thread_int(t)) orelse return C.thread_ret_panic(t, "The archive is closed.");
    ret.* = switch (h) {
        .reader => |r| @intFromEnum(r.format),
        .writer => |w| @intFromEnum(w.format),
    };
    return C.RetOk;
}

/// Mirrored by `RawEntry` in `archive.cy`.
const RawEntry = extern struct {
    name: C.str,
    link: C.str,
    kind: i64,
    size: i64,
    mode: i64,
    mtime: i64,
    fail: i64,
};

const EntryInfo = struct {
    kind: Kind = .end,
    size: u64 = 0,
    mode: u32 = 0,
    mtime: i64 = 0,
};

/// `fn _next(id int) -> RawEntry`: moves to the next entry. Its content is skipped when it was not read.
fn next(t: *C.Thread) anyerror!C.Ret {
    const ret = C.thread_ret(t, RawEntry);
    const h = get(C.thread_int(t)) orelse return C.thread_ret_panic(t, "The archive is closed.");
    const r = switch (h) {
        .reader => |r| r,
        .writer => return C.thread_ret_panic(t, "The archive is not open for reading."),
    };
    var info: EntryInfo = .{};
    const res = if (r.format == .zip) zipNext(r, &info) else tarNext(r, &info);
    res catch |err| {
        if (err == error.OutOfMemory) return err;
        ret.* = .{ .name = C.str_init(t, ""), .link = C.str_init(t, ""), .kind = 0, .size = 0, .mode = 0, .mtime = 0, .fail = failCode(err) };
        return C.RetOk;
    };
    ret.* = .{
        .name = C.str_init(t, r.name.items),
        .link = C.str_init(t, r.link.items),
        .kind = @intFromEnum(info.kind),
        .size = std.math.cast(i64, info.size) orelse std.math.maxInt(i64),
        .mode = info.mode,
        .mtime = info.mtime,
        .fail = 0,
    };
    return C.RetOk;
}

/// Mirrored by `RawBytes` in `archive.cy`.
const RawBytes = extern struct {
    data: C.Slice,
    fail: i64,
};

/// `fn _read(id int, max int) -> RawBytes`: reads at most `max` bytes of the content of the current entry. An empty
/// result is its end.
fn read(t: *C.Thread) anyerror!C.Ret {
    const ret = C.thread_ret(t, RawBytes);
    const h = get(C.thread_int(t)) orelse return C.thread_ret_panic(t, "The archive is closed.");
    const max: usize = std.math.cast(usize, @max(1, C.thread_int(t))) orelse 1 << 20;
    const r = switch (h) {
        .reader => |r| r,
        .writer => return C.thread_ret_panic(t, "The archive is not open for reading."),
    };
    const want: usize = @intCast(@min(@min(max, 1 << 20), @max(r.remain, 1)));
    const buf = try gpa.alloc(u8, want);
    defer gpa.free(buf);
    const n = readPart(r, buf) catch |err| {
        if (err == error.OutOfMemory) return err;
        ret.* = .{ .data = C.slice_init(t, 0, 1), .fail = failCode(err) };
        return C.RetOk;
    };
    const res = C.slice_init(t, n, 1);
    if (n > 0) @memcpy(C.slice_items(res, u8), buf[0..n]);
    ret.* = .{ .data = res, .fail = 0 };
    return C.RetOk;
}

fn readPart(r: *Reader, buf: []u8) !usize {
    if (r.format == .zip) return zipRead(r, buf);
    if (r.remain == 0) return 0;
    const want: usize = @intCast(@min(buf.len, r.remain));
    try r.pullExact(buf[0..want]);
    r.remain -= want;
    return want;
}

/// `fn _save(id int, path str, mode int, mtime int) -> int`: writes the rest of the content of the current entry to a
/// new file at `path`, which must not exist, with the permissions `mode` and the modification time `mtime`. Returns a
/// `Fail`. A file that fails is removed.
fn save(t: *C.Thread) anyerror!C.Ret {
    const ret = C.thread_ret(t, i64);
    const h = get(C.thread_int(t)) orelse return C.thread_ret_panic(t, "The archive is closed.");
    const path = C.str_bytes(C.thread_str(t));
    const mode = C.thread_int(t);
    const mtime = C.thread_int(t);
    const r = switch (h) {
        .reader => |r| r,
        .writer => return C.thread_ret_panic(t, "The archive is not open for reading."),
    };
    saveFile(r, path, mode, mtime) catch |err| {
        if (err == error.OutOfMemory) return err;
        ret.* = failCode(err);
        return C.RetOk;
    };
    ret.* = 0;
    return C.RetOk;
}

fn saveFile(r: *Reader, path: []const u8, mode: i64, mtime: i64) !void {
    const io = stdx.io();
    const perms: Io.File.Permissions = if (comptime Io.File.Permissions.has_executable_bit)
        .fromMode(@intCast(mode & 0o777))
    else
        .default_file;
    // `exclusive` creates the file, and does not follow a link in its place.
    const file = try Io.Dir.cwd().createFile(io, path, .{ .exclusive = true, .permissions = perms });
    var ok = false;
    defer {
        file.close(io);
        if (!ok) Io.Dir.cwd().deleteFile(io, path) catch {};
    }
    var wbuf: [64 * 1024]u8 = undefined;
    var fw = Io.File.Writer.init(file, io, &wbuf);
    var buf: [64 * 1024]u8 = undefined;
    while (true) {
        const n = try readPart(r, &buf);
        if (n == 0) break;
        fw.interface.writeAll(buf[0..n]) catch return fw.err orelse error.Unknown;
    }
    fw.interface.flush() catch return fw.err orelse error.Unknown;
    if (comptime Io.File.Permissions.has_executable_bit) {
        // The umask took bits of the mode away when the file was created.
        file.setPermissions(io, perms) catch {};
    }
    file.setTimestamps(io, .{
        .modify_timestamp = .{ .new = .{ .nanoseconds = @as(i96, mtime) * std.time.ns_per_s } },
    }) catch {};
    ok = true;
}

// ---------------------------------------------------------------------------------------------------------------------
// tar.

/// Whether the checksum of a tar header is right. Old tars summed signed bytes, so both sums are taken.
fn checksumOk(b: *const [512]u8) bool {
    const want = parseOctal(b[148..156]) catch return false;
    var unsigned: u64 = 0;
    var signed: i64 = 0;
    for (b, 0..) |c, i| {
        const v: u8 = if (i >= 148 and i < 156) ' ' else c;
        unsigned += v;
        signed += @as(i8, @bitCast(v));
    }
    return unsigned == want or signed == @as(i64, @intCast(want));
}

/// An octal number of a header field, between spaces and NULs.
fn parseOctal(field: []const u8) !u64 {
    var i: usize = 0;
    while (i < field.len and (field[i] == ' ' or field[i] == 0)) i += 1;
    var v: u64 = 0;
    while (i < field.len and field[i] != ' ' and field[i] != 0) : (i += 1) {
        const c = field[i];
        if (c < '0' or c > '7') return error.InvalidArchive;
        v = std.math.mul(u64, v, 8) catch return error.InvalidArchive;
        v += c - '0';
    }
    return v;
}

/// The largest size of an entry that is taken, far past any disk, so that sizes and their padding add up without
/// overflow.
const size_max: u64 = 1 << 62;

/// A number of a header field: octal, or the base-256 of GNU tar when its first bit is set. A negative number and one
/// past `size_max` fail.
fn parseNum(field: []const u8) !u64 {
    const v = try parseNumRaw(field);
    if (v > size_max) return error.InvalidArchive;
    return v;
}

fn parseNumRaw(field: []const u8) !u64 {
    if (field[0] & 0x80 == 0) return parseOctal(field);
    if (field[0] == 0xff) return error.InvalidArchive;
    var v: u64 = field[0] & 0x7f;
    for (field[1..]) |c| {
        v = std.math.mul(u64, v, 256) catch return error.InvalidArchive;
        v += c;
    }
    return v;
}

fn cstr(field: []const u8) []const u8 {
    return field[0 .. std.mem.indexOfScalar(u8, field, 0) orelse field.len];
}

fn endsWithSlash(r: *Reader, have_name: bool, block: *const [512]u8) bool {
    const name = if (have_name) r.name.items else cstr(block[0..100]);
    return name.len > 0 and name[name.len - 1] == '/';
}

fn padOf(size: u64) u64 {
    return (512 - size % 512) % 512;
}

fn tarNext(r: *Reader, info: *EntryInfo) !void {
    // The content of the entry before, when it was not read.
    try r.discard(r.remain + r.pad);
    r.remain = 0;
    r.pad = 0;
    r.name.clearRetainingCapacity();
    r.link.clearRetainingCapacity();
    info.* = .{};
    if (r.ended) return;

    var have_name = false;
    var have_link = false;
    var pax_size: ?u64 = null;
    var pax_mtime: ?i64 = null;
    var pending = false;
    var block: [512]u8 = undefined;
    while (true) {
        const got = try r.pullFull(&block);
        if (got == 0 or std.mem.allEqual(u8, block[0..got], 0)) {
            // The end. A tar that ends without its marker is taken, as GNU tar does, unless a header of the next
            // entry was read.
            if (pending or (got != 0 and got < 512)) return error.InvalidArchive;
            r.ended = true;
            try drainTail(r);
            return;
        }
        if (got < 512) return error.InvalidArchive;
        if (!checksumOk(&block)) return error.InvalidArchive;
        const size = try parseNum(block[124..136]);
        const flag = block[156];
        switch (flag) {
            'L', 'K' => {
                if (size > name_max) return error.InvalidArchive;
                const list = if (flag == 'L') &r.name else &r.link;
                list.clearRetainingCapacity();
                try list.resize(gpa, @intCast(size));
                try r.pullExact(list.items);
                try r.discard(padOf(size));
                list.shrinkRetainingCapacity(cstr(list.items).len);
                if (flag == 'L') have_name = true else have_link = true;
                pending = true;
                continue;
            },
            'x' => {
                if (size > pax_max) return error.InvalidArchive;
                const data = try gpa.alloc(u8, @intCast(size));
                defer gpa.free(data);
                try r.pullExact(data);
                try r.discard(padOf(size));
                try parsePax(r, data, &have_name, &have_link, &pax_size, &pax_mtime);
                pending = true;
                continue;
            },
            'g', 'V' => {
                // A global pax header and a volume label say nothing of the entries here.
                try r.discard(size + padOf(size));
                continue;
            },
            'S' => return error.Unsupported,
            else => {},
        }
        info.kind = switch (flag) {
            // An old tar marks a directory only by the `/` at the end of its name.
            '0', 0, '7' => if (endsWithSlash(r, have_name, &block)) .dir else .file,
            '1' => .hardlink,
            '2' => .symlink,
            '5', 'D' => .dir,
            else => .other,
        };
        if (!have_name) {
            const name = cstr(block[0..100]);
            // The prefix field of POSIX ustar. GNU tar (`ustar  `) keeps other fields there.
            const prefix = if (std.mem.eql(u8, block[257..263], "ustar\x00")) cstr(block[345..500]) else "";
            if (prefix.len > 0) {
                try r.name.appendSlice(gpa, prefix);
                try r.name.append(gpa, '/');
            }
            try r.name.appendSlice(gpa, name);
        }
        if (!have_link) try r.link.appendSlice(gpa, cstr(block[157..257]));
        const data_size = pax_size orelse size;
        info.size = if (info.kind == .file) data_size else 0;
        info.mode = @intCast((parseOctal(block[100..108]) catch 0) & 0o7777);
        info.mtime = pax_mtime orelse std.math.cast(i64, parseNum(block[136..148]) catch 0) orelse 0;
        r.remain = data_size;
        r.pad = padOf(data_size);
        return;
    }
}

/// Reads the rest of the stream after the end marker, so that a gzip stream reaches its checksum. More than
/// `tail_max` bytes are not read.
fn drainTail(r: *Reader) !void {
    var left: usize = tail_max;
    var scratch: [8192]u8 = undefined;
    while (left > 0) {
        const n = try r.pull(scratch[0..@min(left, scratch.len)]);
        if (n == 0) return;
        left -= n;
    }
}

/// The records of a pax header: `<length> <key>=<value>\n`.
fn parsePax(r: *Reader, data: []const u8, have_name: *bool, have_link: *bool, size: *?u64, mtime: *?i64) !void {
    var pos: usize = 0;
    while (pos < data.len) {
        const sp = std.mem.indexOfScalarPos(u8, data, pos, ' ') orelse return error.InvalidArchive;
        const len = std.fmt.parseInt(usize, data[pos..sp], 10) catch return error.InvalidArchive;
        if (len == 0 or len > data.len - pos or data[pos + len - 1] != '\n') return error.InvalidArchive;
        const rec = data[sp + 1 .. pos + len - 1];
        pos += len;
        const eq = std.mem.indexOfScalar(u8, rec, '=') orelse return error.InvalidArchive;
        const key = rec[0..eq];
        const value = rec[eq + 1 ..];
        if ((std.mem.eql(u8, key, "path") or std.mem.eql(u8, key, "linkpath")) and value.len > name_max) {
            return error.InvalidArchive;
        }
        if (std.mem.eql(u8, key, "path")) {
            r.name.clearRetainingCapacity();
            try r.name.appendSlice(gpa, value);
            have_name.* = true;
        } else if (std.mem.eql(u8, key, "linkpath")) {
            r.link.clearRetainingCapacity();
            try r.link.appendSlice(gpa, value);
            have_link.* = true;
        } else if (std.mem.eql(u8, key, "size")) {
            const v = std.fmt.parseInt(u64, value, 10) catch return error.InvalidArchive;
            if (v > size_max) return error.InvalidArchive;
            size.* = v;
        } else if (std.mem.eql(u8, key, "mtime")) {
            // Seconds with a fraction, which is dropped.
            const whole = value[0 .. std.mem.indexOfScalar(u8, value, '.') orelse value.len];
            mtime.* = std.fmt.parseInt(i64, whole, 10) catch null;
        }
    }
}

// ---------------------------------------------------------------------------------------------------------------------
// zip.

fn le16(b: []const u8) u16 {
    return std.mem.readInt(u16, b[0..2], .little);
}

fn le32(b: []const u8) u32 {
    return std.mem.readInt(u32, b[0..4], .little);
}

fn zipOpen(r: *Reader) !void {
    const size = r.fr.getSize() catch return r.readErr();
    const tail_len: usize = @intCast(@min(size, 65535 + 22));
    if (tail_len < 22) return error.InvalidArchive;
    const tail = try gpa.alloc(u8, tail_len);
    defer gpa.free(tail);
    r.fr.seekTo(size - tail_len) catch return r.readErr();
    r.fr.interface.readSliceAll(tail) catch return r.readErr();

    // The end of central directory record, found from the end. Its comment must fit in the file.
    var i: usize = tail_len - 22;
    const eocd = while (true) : (i -= 1) {
        if (le32(tail[i..]) == 0x06054b50 and i + 22 + le16(tail[i + 20 ..]) <= tail_len) break tail[i..];
        if (i == 0) return error.InvalidArchive;
    };
    const eocd_pos = size - tail_len + i;
    const disk = le16(eocd[4..]);
    const central_disk = le16(eocd[6..]);
    const n_disk = le16(eocd[8..]);
    const n = le16(eocd[10..]);
    const central_size = le32(eocd[12..]);
    const central_off = le32(eocd[16..]);
    // zip64 and archives split over disks.
    if (n == 0xffff or central_size == 0xffffffff or central_off == 0xffffffff) return error.Unsupported;
    if (disk != 0 or central_disk != 0 or n_disk != n) return error.Unsupported;
    if (@as(u64, central_off) + central_size > eocd_pos) return error.InvalidArchive;
    if (central_size > central_max) return error.TooBig;
    r.central = try gpa.alloc(u8, central_size);
    r.fr.seekTo(central_off) catch return r.readErr();
    r.fr.interface.readSliceAll(r.central) catch return r.readErr();
    r.central_left = n;
    r.window = try gpa.alloc(u8, flate.max_window_len);
}

fn zipNext(r: *Reader, info: *EntryInfo) !void {
    r.name.clearRetainingCapacity();
    r.link.clearRetainingCapacity();
    r.zstarted = false;
    r.zchecked = false;
    r.remain = 0;
    r.zentry = .{};
    info.* = .{};
    if (r.central_left == 0) return;
    r.central_left -= 1;
    const cd = r.central;
    const p = r.central_pos;
    if (cd.len - p < 46 or le32(cd[p..]) != 0x02014b50) return error.InvalidArchive;
    const h = cd[p..];
    const made_by = le16(h[4..]);
    const flags = le16(h[8..]);
    const method = le16(h[10..]);
    const dos_time = le16(h[12..]);
    const dos_date = le16(h[14..]);
    const crc = le32(h[16..]);
    const csize = le32(h[20..]);
    const usize_ = le32(h[24..]);
    // Widened before they are added: `u16` sums overflow.
    const name_len: usize = le16(h[28..]);
    const extra_len: usize = le16(h[30..]);
    const comment_len: usize = le16(h[32..]);
    const ext_attr = le32(h[38..]);
    const offset = le32(h[42..]);
    const total = 46 + name_len + extra_len + comment_len;
    if (cd.len - p < total) return error.InvalidArchive;
    r.central_pos += total;
    const name = h[46..][0..name_len];
    const extra = h[46 + name_len ..][0..extra_len];
    if (csize == 0xffffffff or usize_ == 0xffffffff or offset == 0xffffffff) return error.Unsupported;

    var mtime = dosToUnix(dos_date, dos_time);
    // The extended timestamp (`UT`) that Info-ZIP writes, in UTC.
    var x: usize = 0;
    while (x + 4 <= extra.len) {
        const tag = le16(extra[x..]);
        const len = le16(extra[x + 2 ..]);
        if (x + 4 + len > extra.len) break;
        const body = extra[x + 4 ..][0..len];
        if (tag == 0x5455 and len >= 5 and body[0] & 1 != 0) {
            mtime = @as(i32, @bitCast(le32(body[1..])));
        }
        x += 4 + len;
    }
    const unix_mode: u32 = if (made_by >> 8 == 3) ext_attr >> 16 else 0;
    const type_bits = unix_mode & 0o170000;
    info.kind = if (name.len > 0 and name[name.len - 1] == '/' or type_bits == 0o040000)
        .dir
    else if (type_bits == 0o120000)
        .symlink
    else
        .file;
    info.mode = if (unix_mode & 0o7777 != 0) unix_mode & 0o7777 else if (info.kind == .dir) 0o755 else 0o644;
    info.mtime = mtime;
    info.size = if (info.kind == .file) usize_ else 0;
    try r.name.appendSlice(gpa, name);
    r.zentry = .{
        .method = method,
        .crc = crc,
        .csize = csize,
        .usize = usize_,
        .offset = offset,
        .name = name,
        .encrypted = flags & 1 != 0,
        .dir = info.kind == .dir,
    };
    if (info.kind == .dir) return;
    r.remain = usize_;
    // An encrypted entry, and a method other than stored and deflate, fail when they are read (`zipStart`).
    if (info.kind == .symlink) {
        // The content of a link is its target.
        if (usize_ > zip_link_max) return error.InvalidArchive;
        var buf: [zip_link_max]u8 = undefined;
        var got: usize = 0;
        while (true) {
            const n = try zipRead(r, buf[got..]);
            if (n == 0) break;
            got += n;
        }
        try r.link.appendSlice(gpa, buf[0..got]);
    }
}

/// Moves to the content of the current entry, after its local header.
fn zipStart(r: *Reader) !void {
    const e = r.zentry;
    // Checked here too, since a caller can read after `next` failed with `error.Unsupported`.
    if (e.encrypted or (e.method != 0 and e.method != 8)) return error.Unsupported;
    r.fr.seekTo(e.offset) catch return r.readErr();
    var h: [30]u8 = undefined;
    r.fr.interface.readSliceAll(&h) catch return r.readErr();
    if (le32(&h) != 0x04034b50) return error.InvalidArchive;
    const name_len = le16(h[26..]);
    const extra_len = le16(h[28..]);
    // The local name must be the name of the central directory, which is the one that was checked.
    if (name_len != e.name.len) return error.InvalidArchive;
    var name_buf: [512]u8 = undefined;
    var left: usize = name_len;
    var at: usize = 0;
    while (left > 0) {
        const part = @min(left, name_buf.len);
        r.fr.interface.readSliceAll(name_buf[0..part]) catch return r.readErr();
        if (!std.mem.eql(u8, name_buf[0..part], e.name[at..][0..part])) return error.InvalidArchive;
        at += part;
        left -= part;
    }
    r.fr.interface.discardAll(extra_len) catch return r.readErr();
    if (e.method == 0 and e.csize != e.usize) return error.InvalidArchive;
    if (e.method == 8) r.dec = .{ .flate = .init(&r.fr.interface, .raw, r.window) };
    r.remain = e.usize;
    r.crc = .init();
    r.zstarted = true;
}

fn zipRead(r: *Reader, buf: []u8) !usize {
    if (r.zentry.dir or r.zentry.name.len == 0) return 0;
    if (!r.zstarted) try zipStart(r);
    const e = r.zentry;
    if (r.remain == 0) {
        if (!r.zchecked) {
            // Deflate data that goes on past the size of the directory, and a wrong checksum.
            if (e.method == 8 and r.dec == .flate) {
                var one: [1]u8 = undefined;
                const more = r.dec.flate.reader.readSliceShort(&one) catch return r.readErr();
                if (more != 0) return error.InvalidArchive;
            }
            if (r.crc.final() != e.crc) return error.InvalidArchive;
            r.zchecked = true;
        }
        return 0;
    }
    const want: usize = @intCast(@min(buf.len, r.remain));
    const n = switch (e.method) {
        0 => r.fr.interface.readSliceShort(buf[0..want]) catch return r.readErr(),
        8 => r.dec.flate.reader.readSliceShort(buf[0..want]) catch return r.readErr(),
        else => return error.Unsupported,
    };
    // Shorter than the size of the directory.
    if (n == 0) return error.InvalidArchive;
    r.crc.update(buf[0..n]);
    r.remain -= n;
    if (r.remain == 0) _ = try zipRead(r, buf[n..n]);
    return n;
}

/// Days from 1970-01-01 to a date of the proleptic Gregorian calendar (Howard Hinnant's `days_from_civil`).
fn daysFromCivil(y0: i64, m: i64, d: i64) i64 {
    const y = if (m <= 2) y0 - 1 else y0;
    const era = @divFloor(y, 400);
    const yoe = y - era * 400;
    const mp = @mod(m + 9, 12);
    const doy = @divFloor(153 * mp + 2, 5) + d - 1;
    const doe = yoe * 365 + @divFloor(yoe, 4) - @divFloor(yoe, 100) + doy;
    return era * 146097 + doe - 719468;
}

/// A DOS date and time, taken as UTC.
fn dosToUnix(date: u16, time: u16) i64 {
    const y: i64 = @as(i64, date >> 9) + 1980;
    const m: i64 = @max(1, @min(12, (date >> 5) & 0xf));
    const d: i64 = @max(1, date & 0x1f);
    const secs = @as(i64, time >> 11) * 3600 + @as(i64, (time >> 5) & 0x3f) * 60 + @as(i64, time & 0x1f) * 2;
    return daysFromCivil(y, m, d) * 86400 + secs;
}

fn unixToDos(mtime: i64) struct { date: u16, time: u16 } {
    // 1980-01-01 to 2107-12-31, the range of a DOS date.
    const s: u64 = @intCast(std.math.clamp(mtime, 315532800, 4354819199));
    const es: std.time.epoch.EpochSeconds = .{ .secs = s };
    const yd = es.getEpochDay().calculateYearDay();
    const md = yd.calculateMonthDay();
    const ds = es.getDaySeconds();
    return .{
        .date = @intCast((@as(u32, yd.year) - 1980) << 9 | @as(u32, md.month.numeric()) << 5 | (md.day_index + 1)),
        .time = @intCast(@as(u32, ds.getHoursIntoDay()) << 11 | @as(u32, ds.getMinutesIntoHour()) << 5 | ds.getSecondsIntoMinute() / 2),
    };
}

// ---------------------------------------------------------------------------------------------------------------------
// Writing.

const Writer = struct {
    file: Io.File,
    path: []u8,
    fw: Io.File.Writer,
    fw_buf: [64 * 1024]u8 = undefined,
    format: Format,
    level: flate.Compress.Options,
    window: []u8 = &.{},
    /// tar.gz: the compressor of the whole stream.
    gz: ?flate.Compress = null,
    /// zip: the central directory so far, and its number of entries.
    central: std.ArrayList(u8) = .empty,
    count: u32 = 0,
    finished: bool = false,
    closed: bool = false,
    /// The `Fail` of an `_add` that failed and may have written part of an entry. The next calls return it again.
    broken: i64 = 0,

    fn destroy(w: *Writer) void {
        const io = stdx.io();
        if (!w.closed) w.file.close(io);
        // A writer that did not finish leaves no archive that looks whole.
        if (!w.finished) Io.Dir.cwd().deleteFile(io, w.path) catch {};
        if (w.window.len > 0) gpa.free(w.window);
        w.central.deinit(gpa);
        gpa.free(w.path);
        gpa.destroy(w);
    }

    fn out(w: *Writer) *Io.Writer {
        if (w.gz) |*c| return &c.writer;
        return &w.fw.interface;
    }

    fn writeErr(w: *Writer) anyerror {
        return w.fw.err orelse error.Unknown;
    }

    fn put(w: *Writer, bytes: []const u8) !void {
        w.out().writeAll(bytes) catch return w.writeErr();
    }

    fn zeros(w: *Writer, n: usize) !void {
        w.out().splatByteAll(0, n) catch return w.writeErr();
    }
};

fn levelOptions(level: i64) flate.Compress.Options {
    return switch (level) {
        1 => .level_1,
        2 => .level_2,
        3 => .level_3,
        4 => .level_4,
        5 => .level_5,
        7 => .level_7,
        8 => .level_8,
        9 => .level_9,
        else => .level_6,
    };
}

/// `fn _create(path str, format int, level int) -> int`: creates an archive to write, replacing a file at `path`.
/// Returns its id, or minus a `Fail`.
fn create(t: *C.Thread) anyerror!C.Ret {
    const ret = C.thread_ret(t, i64);
    const path = C.str_bytes(C.thread_str(t));
    const fmt_n = C.thread_int(t);
    const level = C.thread_int(t);
    const fmt: Format = switch (fmt_n) {
        0 => .tar,
        1 => .tar_gz,
        4 => .zip,
        else => {
            ret.* = -@as(i64, @intFromEnum(Fail.unsupported));
            return C.RetOk;
        },
    };
    const w = createWriter(path, fmt, level) catch |err| {
        if (err == error.OutOfMemory) return err;
        ret.* = -failCode(err);
        return C.RetOk;
    };
    ret.* = @intCast(try register(t, .{ .writer = w }));
    return C.RetOk;
}

fn createWriter(path: []const u8, fmt: Format, level: i64) !*Writer {
    const io = stdx.io();
    const path_copy = try gpa.dupe(u8, path);
    errdefer gpa.free(path_copy);
    const file = try Io.Dir.cwd().createFile(io, path, .{});
    const w = gpa.create(Writer) catch |err| {
        file.close(io);
        Io.Dir.cwd().deleteFile(io, path) catch {};
        return err;
    };
    w.* = .{ .file = file, .path = path_copy, .fw = undefined, .format = fmt, .level = levelOptions(level) };
    w.fw = Io.File.Writer.init(file, io, &w.fw_buf);
    errdefer w.destroy();
    if (fmt != .tar) w.window = try gpa.alloc(u8, flate.max_window_len);
    if (fmt == .tar_gz) {
        w.gz = flate.Compress.init(&w.fw.interface, w.window, .gzip, w.level) catch return w.writeErr();
    }
    return w;
}

/// The kinds of `_add`. Mirrored in `archive.cy`.
const AddKind = enum(i64) {
    /// The content of the file at `src`.
    file = 1,
    dir = 2,
    /// A link to `src`.
    symlink = 3,
    /// The content of `data`.
    bytes = 6,
};

const Bytes = extern struct { ptr: [*]const u8, len: u64 };

/// `fn _add(id int, kind int, name str, src str, data [&const]byte, mode int, mtime int) -> int`: adds an entry.
/// Returns a `Fail`.
fn add(t: *C.Thread) anyerror!C.Ret {
    const ret = C.thread_ret(t, i64);
    const h = get(C.thread_int(t)) orelse return C.thread_ret_panic(t, "The archive is closed.");
    const kind_n = C.thread_int(t);
    const name = C.str_bytes(C.thread_str(t));
    const src_path = C.str_bytes(C.thread_str(t));
    const data_span = C.thread_param(t, Bytes);
    const mode = C.thread_int(t);
    const mtime = C.thread_int(t);
    const w = switch (h) {
        .writer => |w| w,
        .reader => return C.thread_ret_panic(t, "The archive is not open for writing."),
    };
    if (w.finished) return C.thread_ret_panic(t, "The archive was finished.");
    const kind: AddKind = switch (kind_n) {
        1, 2, 3, 6 => @enumFromInt(kind_n),
        else => return C.thread_ret_panic(t, "Unknown kind of entry."),
    };
    const data = data_span.ptr[0..@intCast(data_span.len)];
    if (w.broken != 0) {
        ret.* = w.broken;
        return C.RetOk;
    }
    const res = if (w.format == .zip)
        zipAdd(w, kind, name, src_path, data, mode, mtime)
    else
        tarAdd(w, kind, name, src_path, data, mode, mtime);
    res catch |err| {
        if (err == error.OutOfMemory) return err;
        ret.* = failCode(err);
        // An error before anything was written leaves the archive whole.
        if (err != error.FileNotFound and err != error.AccessDenied and err != error.PermissionDenied and
            err != error.InvalidArgument and err != error.Unsupported)
        {
            w.broken = ret.*;
        }
        return C.RetOk;
    };
    ret.* = 0;
    return C.RetOk;
}

/// `fn _finish(id int) -> int`: writes the end of the archive and closes its file. Returns a `Fail`.
fn finish(t: *C.Thread) anyerror!C.Ret {
    const ret = C.thread_ret(t, i64);
    const h = get(C.thread_int(t)) orelse return C.thread_ret_panic(t, "The archive is closed.");
    const w = switch (h) {
        .writer => |w| w,
        .reader => return C.thread_ret_panic(t, "The archive is not open for writing."),
    };
    if (w.finished) {
        ret.* = 0;
        return C.RetOk;
    }
    if (w.broken != 0) {
        ret.* = w.broken;
        return C.RetOk;
    }
    finishWriter(w) catch |err| {
        if (err == error.OutOfMemory) return err;
        ret.* = failCode(err);
        return C.RetOk;
    };
    w.finished = true;
    ret.* = 0;
    return C.RetOk;
}

fn finishWriter(w: *Writer) !void {
    if (w.format == .zip) {
        const central_off = w.fw.logicalPos();
        if (central_off > 0xffffffff or w.central.items.len > 0xffffffff) return error.TooBig;
        try w.put(w.central.items);
        var end: [22]u8 = @splat(0);
        std.mem.writeInt(u32, end[0..4], 0x06054b50, .little);
        std.mem.writeInt(u16, end[8..10], @intCast(w.count), .little);
        std.mem.writeInt(u16, end[10..12], @intCast(w.count), .little);
        std.mem.writeInt(u32, end[12..16], @intCast(w.central.items.len), .little);
        std.mem.writeInt(u32, end[16..20], @intCast(central_off), .little);
        try w.put(&end);
    } else {
        // Two zero blocks end a tar.
        try w.zeros(1024);
        if (w.gz) |*c| c.finish() catch return w.writeErr();
        w.gz = null;
    }
    w.fw.end() catch return w.writeErr();
    w.file.close(stdx.io());
    w.closed = true;
}

// tar writing.

fn writeOctal(field: []u8, value: u64) void {
    // The digits, with leading zeros, and a NUL.
    var v = value;
    var i = field.len - 1;
    field[i] = 0;
    while (i > 0) {
        i -= 1;
        field[i] = '0' + @as(u8, @intCast(v & 7));
        v >>= 3;
    }
}

/// Appends a pax record `<length> <key>=<value>\n`, whose length counts its own digits.
fn paxRecord(list: *std.ArrayList(u8), key: []const u8, value: []const u8) !void {
    const base = key.len + value.len + 3;
    var digits: usize = 1;
    while (std.math.log10_int(base + digits) + 1 != digits) digits += 1;
    var num: [24]u8 = undefined;
    const len_s = std.fmt.bufPrint(&num, "{d}", .{base + digits}) catch unreachable;
    try list.appendSlice(gpa, len_s);
    try list.append(gpa, ' ');
    try list.appendSlice(gpa, key);
    try list.append(gpa, '=');
    try list.appendSlice(gpa, value);
    try list.append(gpa, '\n');
}

/// Where a name is split into the prefix and name fields of ustar, or null when it does not fit.
fn ustarSplit(name: []const u8) ?usize {
    if (name.len <= 100) return 0;
    var i: usize = @min(name.len - 1, 155);
    while (i > 0) : (i -= 1) {
        if (name[i] == '/' and name.len - i - 1 <= 100 and name.len - i - 1 > 0) return i;
    }
    return null;
}

const octal11_max = 0o77777777777;

fn tarHeader(w: *Writer, flag: u8, name: []const u8, link: []const u8, size: u64, mode: i64, mtime: i64) !void {
    const split = ustarSplit(name);
    const mtime_u: u64 = @intCast(std.math.clamp(mtime, 0, octal11_max));
    var pax: std.ArrayList(u8) = .empty;
    defer pax.deinit(gpa);
    if (split == null) try paxRecord(&pax, "path", name);
    if (link.len > 100) try paxRecord(&pax, "linkpath", link);
    if (size > octal11_max) {
        var num: [24]u8 = undefined;
        try paxRecord(&pax, "size", std.fmt.bufPrint(&num, "{d}", .{size}) catch unreachable);
    }
    if (mtime < 0 or mtime > octal11_max) {
        var num: [24]u8 = undefined;
        try paxRecord(&pax, "mtime", std.fmt.bufPrint(&num, "{d}", .{mtime}) catch unreachable);
    }
    if (pax.items.len > 0) {
        try tarBlockFull(w, 'x', "PaxHeader", "", "", pax.items.len, 0o644, mtime_u);
        try w.put(pax.items);
        try w.zeros(@intCast(padOf(pax.items.len)));
    }
    const at = split orelse 0;
    const short_name = if (split == null) name[0..@min(name.len, 100)] else if (at == 0) name else name[at + 1 ..];
    const prefix = if (split != null and at > 0) name[0..at] else "";
    try tarBlockFull(w, flag, short_name, prefix, link[0..@min(link.len, 100)], @min(size, octal11_max), @intCast(mode & 0o7777), mtime_u);
}

fn tarBlockFull(w: *Writer, flag: u8, name: []const u8, prefix: []const u8, link: []const u8, size: u64, mode: u64, mtime: u64) !void {
    var b: [512]u8 = @splat(0);
    @memcpy(b[0..name.len], name);
    writeOctal(b[100..108], mode);
    writeOctal(b[108..116], 0);
    writeOctal(b[116..124], 0);
    writeOctal(b[124..136], size);
    writeOctal(b[136..148], mtime);
    b[156] = flag;
    @memcpy(b[157..][0..link.len], link);
    @memcpy(b[257..263], "ustar\x00");
    @memcpy(b[263..265], "00");
    @memcpy(b[345..][0..prefix.len], prefix);
    @memset(b[148..156], ' ');
    var sum: u64 = 0;
    for (b) |c| sum += c;
    writeOctal(b[148..155], sum);
    b[155] = ' ';
    try w.put(&b);
}

fn tarAdd(w: *Writer, kind: AddKind, name: []const u8, src_path: []const u8, data: []const u8, mode: i64, mtime: i64) !void {
    switch (kind) {
        .dir => {
            var buf: std.ArrayList(u8) = .empty;
            defer buf.deinit(gpa);
            try buf.appendSlice(gpa, name);
            try buf.append(gpa, '/');
            try tarHeader(w, '5', buf.items, "", 0, mode, mtime);
        },
        .symlink => try tarHeader(w, '2', name, src_path, 0, mode, mtime),
        .bytes => {
            try tarHeader(w, '0', name, "", data.len, mode, mtime);
            try w.put(data);
            try w.zeros(@intCast(padOf(data.len)));
        },
        .file => {
            const io = stdx.io();
            const file = try Io.Dir.cwd().openFile(io, src_path, .{});
            defer file.close(io);
            const st = try file.stat(io);
            if (st.kind != .file) return error.InvalidArgument;
            try tarHeader(w, '0', name, "", st.size, mode, mtime);
            var rbuf: [64 * 1024]u8 = undefined;
            var fr = Io.File.Reader.init(file, io, &rbuf);
            var left = st.size;
            while (left > 0) {
                const want: usize = @intCast(@min(left, rbuf.len));
                const chunk = fr.interface.take(want) catch |err| switch (err) {
                    // The file got shorter while it was read.
                    error.EndOfStream => return error.Unknown,
                    else => return fr.err orelse error.Unknown,
                };
                try w.put(chunk);
                left -= want;
            }
            try w.zeros(@intCast(padOf(st.size)));
        },
    }
}

// zip writing.

fn appendInt(list: *std.ArrayList(u8), comptime T: type, v: T) !void {
    var b: [@sizeOf(T)]u8 = undefined;
    std.mem.writeInt(T, &b, v, .little);
    try list.appendSlice(gpa, &b);
}

fn zipAdd(w: *Writer, kind: AddKind, name_in: []const u8, src_path: []const u8, data: []const u8, mode: i64, mtime: i64) !void {
    // 0xffff entries would read as zip64.
    if (w.count >= 0xfffe) return error.TooBig;
    const offset = w.fw.logicalPos();
    if (offset > 0xffffffff) return error.TooBig;
    var name_buf: std.ArrayList(u8) = .empty;
    defer name_buf.deinit(gpa);
    try name_buf.appendSlice(gpa, name_in);
    const is_dir = kind == .dir;
    if (is_dir) try name_buf.append(gpa, '/');
    const name = name_buf.items;
    if (name.len > 0xffff) return error.InvalidArgument;
    // A symbolic link is stored as the file it points to: many unzip programs make no links.
    if (kind == .symlink) return error.Unsupported;
    // The file opens before anything is written, so that a file that cannot be read leaves the archive whole.
    const io = stdx.io();
    var src_file: ?Io.File = null;
    defer if (src_file) |f| f.close(io);
    if (kind == .file) {
        const f = try Io.Dir.cwd().openFile(io, src_path, .{});
        src_file = f;
        const st = try f.stat(io);
        if (st.kind != .file) return error.InvalidArgument;
    }
    const dos = unixToDos(mtime);
    const method: u16 = if (is_dir) 0 else 8;
    // UTF-8 names, and sizes in a data descriptor after the data.
    const flags: u16 = if (is_dir) 0x0800 else 0x0808;
    const mtime32: u32 = @bitCast(@as(i32, @intCast(std.math.clamp(mtime, std.math.minInt(i32), std.math.maxInt(i32)))));

    var local: std.ArrayList(u8) = .empty;
    defer local.deinit(gpa);
    try appendInt(&local, u32, 0x04034b50);
    try appendInt(&local, u16, 20);
    try appendInt(&local, u16, flags);
    try appendInt(&local, u16, method);
    try appendInt(&local, u16, dos.time);
    try appendInt(&local, u16, dos.date);
    try appendInt(&local, u32, 0);
    try appendInt(&local, u32, 0);
    try appendInt(&local, u32, 0);
    try appendInt(&local, u16, @intCast(name.len));
    try appendInt(&local, u16, 9);
    try local.appendSlice(gpa, name);
    try appendInt(&local, u16, 0x5455);
    try appendInt(&local, u16, 5);
    try local.append(gpa, 1);
    try appendInt(&local, u32, mtime32);
    try w.put(local.items);

    var crc: Crc32 = .init();
    var usize_: u64 = 0;
    var csize: u64 = 0;
    if (!is_dir) {
        const start = w.fw.logicalPos();
        var c = flate.Compress.init(&w.fw.interface, w.window, .raw, w.level) catch return w.writeErr();
        if (kind == .bytes) {
            crc.update(data);
            usize_ = data.len;
            c.writer.writeAll(data) catch return w.writeErr();
        } else {
            var rbuf: [64 * 1024]u8 = undefined;
            var fr = Io.File.Reader.init(src_file.?, io, &rbuf);
            var chunk: [64 * 1024]u8 = undefined;
            while (true) {
                const n = fr.interface.readSliceShort(&chunk) catch return fr.err orelse error.Unknown;
                if (n == 0) break;
                crc.update(chunk[0..n]);
                usize_ += n;
                if (usize_ > 0xffffffff) return error.TooBig;
                c.writer.writeAll(chunk[0..n]) catch return w.writeErr();
            }
        }
        if (usize_ > 0xffffffff) return error.TooBig;
        c.finish() catch return w.writeErr();
        csize = w.fw.logicalPos() - start;
        if (csize > 0xffffffff) return error.TooBig;
        var desc: std.ArrayList(u8) = .empty;
        defer desc.deinit(gpa);
        try appendInt(&desc, u32, 0x08074b50);
        try appendInt(&desc, u32, crc.final());
        try appendInt(&desc, u32, @intCast(csize));
        try appendInt(&desc, u32, @intCast(usize_));
        try w.put(desc.items);
    }

    const type_bits: u32 = if (is_dir) 0o040000 else 0o100000;
    const ext: u32 = (type_bits | @as(u32, @intCast(mode & 0o7777))) << 16 | @as(u32, if (is_dir) 0x10 else 0);
    const cd = &w.central;
    try appendInt(cd, u32, 0x02014b50);
    try appendInt(cd, u16, (3 << 8) | 20);
    try appendInt(cd, u16, 20);
    try appendInt(cd, u16, flags);
    try appendInt(cd, u16, method);
    try appendInt(cd, u16, dos.time);
    try appendInt(cd, u16, dos.date);
    try appendInt(cd, u32, if (is_dir) 0 else crc.final());
    try appendInt(cd, u32, @intCast(csize));
    try appendInt(cd, u32, @intCast(usize_));
    try appendInt(cd, u16, @intCast(name.len));
    try appendInt(cd, u16, 9);
    try appendInt(cd, u16, 0);
    try appendInt(cd, u16, 0);
    try appendInt(cd, u16, 0);
    try appendInt(cd, u32, ext);
    try appendInt(cd, u32, @intCast(offset));
    try cd.appendSlice(gpa, name);
    try appendInt(cd, u16, 0x5455);
    try appendInt(cd, u16, 5);
    try cd.append(gpa, 1);
    try appendInt(cd, u32, mtime32);
    w.count += 1;
}

/// An allocator over `gpa` that fails when more than `cap` bytes would be held. `hit` records that it did.
const LimitedAllocator = struct {
    cap: usize,
    held: usize = 0,
    hit: bool = false,

    pub fn allocator(self: *LimitedAllocator) std.mem.Allocator {
        return .{ .ptr = self, .vtable = &.{
            .alloc = alloc,
            .resize = resize,
            .remap = remap,
            .free = free,
        } };
    }

    fn take(self: *LimitedAllocator, n: usize) bool {
        if (n > self.cap - self.held) {
            self.hit = true;
            return false;
        }
        self.held += n;
        return true;
    }

    fn alloc(ctx: *anyopaque, len: usize, a: std.mem.Alignment, ra: usize) ?[*]u8 {
        const self: *LimitedAllocator = @ptrCast(@alignCast(ctx));
        if (!self.take(len)) return null;
        const p = gpa.rawAlloc(len, a, ra) orelse {
            self.held -= len;
            return null;
        };
        return p;
    }

    fn resize(ctx: *anyopaque, mem: []u8, a: std.mem.Alignment, new_len: usize, ra: usize) bool {
        const self: *LimitedAllocator = @ptrCast(@alignCast(ctx));
        if (new_len > mem.len and !self.take(new_len - mem.len)) return false;
        if (!gpa.rawResize(mem, a, new_len, ra)) {
            if (new_len > mem.len) self.held -= new_len - mem.len;
            return false;
        }
        if (new_len < mem.len) self.held -= mem.len - new_len;
        return true;
    }

    fn remap(ctx: *anyopaque, mem: []u8, a: std.mem.Alignment, new_len: usize, ra: usize) ?[*]u8 {
        const self: *LimitedAllocator = @ptrCast(@alignCast(ctx));
        if (new_len > mem.len and !self.take(new_len - mem.len)) return null;
        const p = gpa.rawRemap(mem, a, new_len, ra) orelse {
            if (new_len > mem.len) self.held -= new_len - mem.len;
            return null;
        };
        if (new_len < mem.len) self.held -= mem.len - new_len;
        return p;
    }

    fn free(ctx: *anyopaque, mem: []u8, a: std.mem.Alignment, ra: usize) void {
        const self: *LimitedAllocator = @ptrCast(@alignCast(ctx));
        self.held -= mem.len;
        gpa.rawFree(mem, a, ra);
    }
};
