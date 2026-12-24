//! Kernels of the `compress` module, on `std.compress` of Zig: deflate, zlib and gzip both ways, zstd and xz
//! unpacking only. The results are `[]byte` made here.
//!
//! The kernels also do what Zig's decoders leave out:
//! - The CRC32 and length of each gzip member and the Adler32 of zlib are checked. Zig reads them without comparing.
//! - An xz stream must reach its end.
//! - The memory of xz, which unpacks a whole block at a time, is held to the limit by its allocator.

const std = @import("std");
const cy = @import("../cyber.zig");
const C = @import("../capi.zig");
const flate = std.compress.flate;
const zstd = std.compress.zstd;

pub const Src = @embedFile("compress.cy");

pub fn bind(_: *C.VM, mod: *C.Sym) callconv(.c) C.Bytes {
    cy.core.markBuiltinModule(mod);
    for (funcs) |e| {
        C.mod_add_func(mod, e.@"0", e.@"1");
    }
    return C.to_bytes(Src);
}

comptime {
    @export(&bind, .{ .name = "cl_mod_bind_compress", .linkage = .strong });
}

const zErrFunc = cy.core.zErrFunc;

const funcs = [_]struct { []const u8, C.BindFunc }{
    .{ "pack_", zErrFunc(pack) },
    .{ "unpack_", zErrFunc(unpack) },
};

/// Mirrored by `Format` in `compress.cy`.
const Format = enum(i64) {
    gzip = 0,
    zlib = 1,
    deflate = 2,
    zstd = 3,
    xz = 4,
};

/// Mirrored by `RawResult` in `compress.cy`.
const RawResult = extern struct {
    out: cy.heap.Slice,
    /// 0, or the `Fail` that `compress.cy` maps to `compress.Error`.
    fail: i64,
};

const Fail = enum(i64) {
    none = 0,
    /// The data is not in the format, or it is cut short or damaged.
    corrupt = 1,
    /// The unpacked data would be longer than the limit.
    too_big = 2,
    out_of_memory = 3,
};

const gpa = std.heap.c_allocator;

/// The largest zstd window that is read: 128 MiB, the same as the `zstd` program reads without `--memory`.
const zstd_window_max = 1 << 27;

fn container(f: Format) flate.Container {
    return switch (f) {
        .gzip => .gzip,
        .zlib => .zlib,
        else => .raw,
    };
}

/// Returns a `[]byte` of the VM with a copy of `bytes`.
fn newBytes(t: *cy.Thread, bytes: []const u8) !cy.heap.Slice {
    if (bytes.len == 0) {
        // An empty slice without a buffer, like `[]byte{}`.
        var res: cy.heap.Slice = undefined;
        const words: *[4]u64 = @ptrCast(&res);
        words.* = .{ 0, 0, 0, 1 << 63 };
        return res;
    }
    const res = try t.heap.init_slice_undef(t.c.vm.sema.raw_buffer_byte_t.id(), bytes.len, 1);
    @memcpy(res.items(u8), bytes);
    return res;
}

/// `fn pack_(data [&]byte, format int, level int) -> []byte`: deflate, zlib or gzip at `level` from 1 to 9.
fn pack(t: *cy.Thread) anyerror!C.Ret {
    const ret = t.ret(cy.heap.Slice);
    const data = t.param(cy.heap.Span).items(u8);
    const format: Format = @enumFromInt(t.param(i64));
    const level = t.param(i64);

    var out: std.Io.Writer.Allocating = try .initCapacity(gpa, @max(64, data.len / 2));
    defer out.deinit();
    const window = try gpa.alloc(u8, flate.max_window_len);
    defer gpa.free(window);
    const opts: flate.Compress.Options = switch (level) {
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
    var c = try flate.Compress.init(&out.writer, window, container(format), opts);
    try c.writer.writeAll(data);
    try c.finish();
    ret.* = try newBytes(t, out.written());
    return C.RetOk;
}

/// `fn unpack_(data [&]byte, format int, limit int) -> RawResult`: unpacks `data`. `limit` (0 or more) is the
/// largest number of bytes that the result can have.
fn unpack(t: *cy.Thread) anyerror!C.Ret {
    const ret = t.ret(RawResult);
    const data = t.param(cy.heap.Span).items(u8);
    const format: Format = @enumFromInt(t.param(i64));
    const limit: usize = std.math.cast(usize, @max(0, t.param(i64))) orelse std.math.maxInt(usize);

    var out: std.Io.Writer.Allocating = .init(gpa);
    defer out.deinit();
    var fail: Fail = .none;
    unpackInto(&out, data, format, limit) catch |err| {
        fail = switch (err) {
            error.TooBig => .too_big,
            error.OutOfMemory => .out_of_memory,
            else => .corrupt,
        };
    };
    ret.* = .{
        .out = try newBytes(t, if (fail == .none) out.written() else ""),
        .fail = @intFromEnum(fail),
    };
    return C.RetOk;
}

fn unpackInto(out: *std.Io.Writer.Allocating, data: []const u8, format: Format, limit: usize) !void {
    var in: std.Io.Reader = .fixed(data);
    switch (format) {
        .gzip, .zlib, .deflate => try unpackFlate(out, &in, format, limit),
        .zstd => {
            // A zstd stream holds at least one frame; `zstd -d` rejects an empty input.
            if (data.len == 0) return error.Corrupt;
            unpackZstd(out, &in, limit, zstd.default_window_len) catch |err| switch (err) {
                // The frame asks for a larger window, like those that `zstd --long` and `--ultra` write. Unpack again
                // with the largest window that is read.
                error.WindowOversize => {
                    out.clearRetainingCapacity();
                    in = .fixed(data);
                    try unpackZstd(out, &in, limit, zstd_window_max);
                },
                else => |e| return e,
            };
        },
        .xz => try unpackXz(out, &in, limit),
    }
}

fn unpackFlate(out: *std.Io.Writer.Allocating, in: *std.Io.Reader, format: Format, limit: usize) !void {
    const window = try gpa.alloc(u8, flate.max_window_len);
    defer gpa.free(window);
    while (true) {
        const start = out.written().len;
        var d: flate.Decompress = .init(in, container(format), window);
        try streamLimited(&d.reader, out, limit);
        // Zig reads the footer without checking it.
        const got = out.written()[start..];
        switch (d.container_metadata) {
            .gzip => |m| {
                if (m.crc != std.hash.Crc32.hash(got) or m.count != @as(u32, @truncate(got.len))) return error.Corrupt;
            },
            .zlib => |m| {
                if (m.adler != std.hash.Adler32.hash(got)) return error.Corrupt;
            },
            .raw => {},
        }
        // More data can only be another gzip member, as in files joined with `cat`.
        if (format != .gzip or in.seek >= in.end) break;
        // Zeros at the end, such as the padding of a tape block, are ignored like `gzip -d` does.
        if (std.mem.allEqual(u8, in.buffer[in.seek..in.end], 0)) return;
    }
    if (in.seek < in.end) return error.Corrupt;
}

fn unpackZstd(out: *std.Io.Writer.Allocating, in: *std.Io.Reader, limit: usize, window_len: u32) !void {
    const window = try gpa.alloc(u8, window_len + zstd.block_size_max);
    defer gpa.free(window);
    var d: zstd.Decompress = .init(in, window, .{ .window_len = window_len });
    streamLimited(&d.reader, out, limit) catch |err| {
        if (d.err) |e| if (e == error.WindowOversize) return error.WindowOversize;
        return err;
    };
}

fn unpackXz(out: *std.Io.Writer.Allocating, in: *std.Io.Reader, limit: usize) !void {
    // xz unpacks a whole block into its buffer before it returns any of the data, so its memory is held to the limit.
    // The cap is about twice the limit, because the buffer grows by doubling.
    var held: LimitedAllocator = .{ .cap = limit +| limit +| (1 << 20) };
    const alloc = held.allocator();
    while (true) {
        const buffer = try alloc.alloc(u8, 1 << 16);
        var d = std.compress.xz.Decompress.init(in, alloc, buffer) catch |err| {
            alloc.free(buffer);
            return err;
        };
        defer d.deinit();
        streamLimited(&d.reader, out, limit) catch |err| {
            if (held.hit) return error.TooBig;
            return err;
        };
        if (held.hit) return error.TooBig;
        // The input can end within a block. Only a stream that reached its index and footer is whole.
        if (d.err != null or d.block_count != std.math.maxInt(usize)) return error.Corrupt;
        // More streams can follow, with zeros between them in groups of four (stream padding).
        while (in.seek + 4 <= in.end and std.mem.allEqual(u8, in.buffer[in.seek..][0..4], 0)) in.seek += 4;
        if (in.seek >= in.end) return;
        if (!std.mem.startsWith(u8, in.buffer[in.seek..in.end], &.{ 0xFD, '7', 'z', 'X', 'Z', 0x00 })) return error.Corrupt;
    }
}

/// Reads `r` to its end into `out`. Fails with `error.TooBig` when `out` would hold more than `limit` bytes.
fn streamLimited(r: *std.Io.Reader, out: *std.Io.Writer.Allocating, limit: usize) !void {
    while (true) {
        const room = limit - out.written().len;
        _ = r.stream(&out.writer, .limited(room +| 1)) catch |err| switch (err) {
            error.EndOfStream => return,
            else => |e| return e,
        };
        if (out.written().len > limit) return error.TooBig;
    }
}

/// An allocator over `gpa` that fails when more than `cap` bytes would be held. `hit` records that it did.
const LimitedAllocator = struct {
    cap: usize,
    held: usize = 0,
    hit: bool = false,

    fn allocator(self: *LimitedAllocator) std.mem.Allocator {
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
