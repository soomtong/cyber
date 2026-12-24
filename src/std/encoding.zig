//! Kernels of the `encoding` module: base64 and hex. Encoding makes the ASCII `str` directly. Decoding fills a
//! buffer that `encoding.cy` sized and returns the length, or a negative error code.

const std = @import("std");
const cy = @import("../cyber.zig");
const C = @import("../capi.zig");

pub const Src = @embedFile("encoding.cy");

pub fn bind(_: *C.VM, mod: *C.Sym) callconv(.c) C.Bytes {
    cy.core.markBuiltinModule(mod);
    for (funcs) |e| {
        C.mod_add_func(mod, e.@"0", e.@"1");
    }
    return C.to_bytes(Src);
}

comptime {
    @export(&bind, .{ .name = "cl_mod_bind_encoding", .linkage = .strong });
}

const zErrFunc = cy.core.zErrFunc;

const funcs = [_]struct { []const u8, C.BindFunc }{
    .{ "b64_encode_str_", zErrFunc(b64EncodeStr) },
    .{ "b64_encode_bytes_", zErrFunc(b64EncodeBytes) },
    .{ "b64_decode_", zErrFunc(b64Decode) },
    .{ "hex_encode_str_", zErrFunc(hexEncodeStr) },
    .{ "hex_encode_bytes_", zErrFunc(hexEncodeBytes) },
    .{ "hex_decode_", zErrFunc(hexDecode) },
};

// The negative results of the decoders. `encoding.cy` maps them to `encoding.Error`.
const ErrCharacter: i64 = -1;
const ErrLength: i64 = -2;
const ErrPadding: i64 = -3;

const StdAlphabet = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
const UrlAlphabet = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_";

/// The length of the base64 text of `n` bytes.
fn b64Len(n: usize, pad: bool) usize {
    if (pad) return (n + 2) / 3 * 4;
    const tail: usize = switch (n % 3) {
        0 => 0,
        1 => 2,
        else => 3,
    };
    return n / 3 * 4 + tail;
}

fn b64Encode(t: *cy.Thread, ret: *cy.heap.Str, src: []const u8, url: bool, pad: bool) !void {
    const len = b64Len(src.len, pad);
    if (len == 0) {
        ret.* = try t.heap.init_empty_str();
        return;
    }
    ret.* = try t.heap.init_astr_undef(len);
    const out: []u8 = @constCast(ret.slice());
    const abc = if (url) UrlAlphabet else StdAlphabet;
    var i: usize = 0;
    var o: usize = 0;
    while (i + 3 <= src.len) : (i += 3) {
        const v = (@as(u32, src[i]) << 16) | (@as(u32, src[i + 1]) << 8) | src[i + 2];
        out[o] = abc[v >> 18];
        out[o + 1] = abc[(v >> 12) & 63];
        out[o + 2] = abc[(v >> 6) & 63];
        out[o + 3] = abc[v & 63];
        o += 4;
    }
    const rest = src.len - i;
    if (rest > 0) {
        var v = @as(u32, src[i]) << 16;
        if (rest == 2) v |= @as(u32, src[i + 1]) << 8;
        out[o] = abc[v >> 18];
        out[o + 1] = abc[(v >> 12) & 63];
        o += 2;
        if (rest == 2) {
            out[o] = abc[(v >> 6) & 63];
            o += 1;
        } else if (pad) {
            out[o] = '=';
            o += 1;
        }
        if (pad) {
            out[o] = '=';
            o += 1;
        }
    }
    std.debug.assert(o == len);
}

/// `fn b64_encode_str_(src str, url bool, pad bool) -> str`
fn b64EncodeStr(t: *cy.Thread) anyerror!C.Ret {
    const ret = t.ret(cy.heap.Str);
    const src = t.param(cy.heap.Str);
    defer t.heap.destructStr(&src);
    const url = t.param(bool);
    const pad = t.param(bool);
    try b64Encode(t, ret, src.slice(), url, pad);
    return C.RetOk;
}

/// `fn b64_encode_bytes_(src [&]byte, url bool, pad bool) -> str`
fn b64EncodeBytes(t: *cy.Thread) anyerror!C.Ret {
    const ret = t.ret(cy.heap.Str);
    const src = t.param(cy.heap.Span);
    const url = t.param(bool);
    const pad = t.param(bool);
    try b64Encode(t, ret, src.items(u8), url, pad);
    return C.RetOk;
}

fn isSpace(c: u8) bool {
    return c == ' ' or c == '\t' or c == '\n' or c == '\r' or c == 0x0b or c == 0x0c;
}

fn b64Value(c: u8, url: bool) ?u32 {
    return switch (c) {
        'A'...'Z' => c - 'A',
        'a'...'z' => c - 'a' + 26,
        '0'...'9' => c - '0' + 52,
        '+' => if (url) null else 62,
        '/' => if (url) null else 63,
        '-' => if (url) 62 else null,
        '_' => if (url) 63 else null,
        else => null,
    };
}

/// Decodes base64 `src` into `dst`, which holds at least `src.len / 4 * 3 + 2` bytes. Returns the length or a negative
/// error code. ASCII white space is skipped. The padding is optional. When it is there, it must fill the last group to
/// 4 characters, and only white space may follow it. The bits after the last byte are not checked, like in Go, Python
/// and JavaScript.
pub fn b64DecodeSlice(src: []const u8, dst: []u8, url: bool) i64 {
    var acc: u32 = 0;
    // Characters of the current group.
    var n: usize = 0;
    var o: usize = 0;
    var i: usize = 0;
    while (i < src.len) : (i += 1) {
        const c = src[i];
        if (isSpace(c)) continue;
        if (c == '=') break;
        const v = b64Value(c, url) orelse return ErrCharacter;
        acc = (acc << 6) | v;
        n += 1;
        if (n == 4) {
            dst[o] = @truncate(acc >> 16);
            dst[o + 1] = @truncate(acc >> 8);
            dst[o + 2] = @truncate(acc);
            o += 3;
            acc = 0;
            n = 0;
        }
    }
    if (n == 1) return ErrLength;
    if (i < src.len) {
        // From the first `=` on, there must be as many `=` as fill the group, and besides them only white space.
        if (n == 0) return ErrPadding;
        var pads: usize = 0;
        while (i < src.len) : (i += 1) {
            const c = src[i];
            if (isSpace(c)) continue;
            if (c != '=') return ErrPadding;
            pads += 1;
        }
        if (n + pads != 4) return ErrPadding;
    }
    if (n == 2) {
        dst[o] = @truncate(acc >> 4);
        o += 1;
    } else if (n == 3) {
        dst[o] = @truncate(acc >> 10);
        dst[o + 1] = @truncate(acc >> 2);
        o += 2;
    }
    return @intCast(o);
}

/// `fn b64_decode_(src str, dst [&]byte, url bool) -> int`
fn b64Decode(t: *cy.Thread) anyerror!C.Ret {
    const ret = t.ret(i64);
    const src = t.param(cy.heap.Str);
    defer t.heap.destructStr(&src);
    const dst = t.param(cy.heap.Span);
    const url = t.param(bool);
    const s = src.slice();
    const out = dst.items(u8);
    if (out.len < s.len / 4 * 3 + 2) return error.BufferTooSmall;
    ret.* = b64DecodeSlice(s, out, url);
    return C.RetOk;
}

fn hexEncode(t: *cy.Thread, ret: *cy.heap.Str, src: []const u8, upper: bool) !void {
    if (src.len == 0) {
        ret.* = try t.heap.init_empty_str();
        return;
    }
    ret.* = try t.heap.init_astr_undef(src.len * 2);
    const out: []u8 = @constCast(ret.slice());
    const digits = if (upper) "0123456789ABCDEF" else "0123456789abcdef";
    for (src, 0..) |b, i| {
        out[2 * i] = digits[b >> 4];
        out[2 * i + 1] = digits[b & 15];
    }
}

/// `fn hex_encode_str_(src str, upper bool) -> str`
fn hexEncodeStr(t: *cy.Thread) anyerror!C.Ret {
    const ret = t.ret(cy.heap.Str);
    const src = t.param(cy.heap.Str);
    defer t.heap.destructStr(&src);
    const upper = t.param(bool);
    try hexEncode(t, ret, src.slice(), upper);
    return C.RetOk;
}

/// `fn hex_encode_bytes_(src [&]byte, upper bool) -> str`
fn hexEncodeBytes(t: *cy.Thread) anyerror!C.Ret {
    const ret = t.ret(cy.heap.Str);
    const src = t.param(cy.heap.Span);
    const upper = t.param(bool);
    try hexEncode(t, ret, src.items(u8), upper);
    return C.RetOk;
}

fn hexValue(c: u8) ?u8 {
    return switch (c) {
        '0'...'9' => c - '0',
        'a'...'f' => c - 'a' + 10,
        'A'...'F' => c - 'A' + 10,
        else => null,
    };
}

/// Decodes hex digits of either case into `dst`, which holds at least `src.len / 2` bytes. Returns the length or a
/// negative error code. ASCII white space between two bytes is skipped, like in Python's `bytes.fromhex`. A digit
/// followed by white space or the end instead of a second digit gives `ErrLength`. So an odd count gives that error
/// also when a line break comes after it.
pub fn hexDecodeSlice(src: []const u8, dst: []u8) i64 {
    var o: usize = 0;
    var i: usize = 0;
    while (i < src.len) {
        const c = src[i];
        if (isSpace(c)) {
            i += 1;
            continue;
        }
        const hi = hexValue(c) orelse return ErrCharacter;
        if (i + 1 >= src.len or isSpace(src[i + 1])) return ErrLength;
        const lo = hexValue(src[i + 1]) orelse return ErrCharacter;
        dst[o] = (hi << 4) | lo;
        o += 1;
        i += 2;
    }
    return @intCast(o);
}

/// `fn hex_decode_(src str, dst [&]byte) -> int`
fn hexDecode(t: *cy.Thread) anyerror!C.Ret {
    const ret = t.ret(i64);
    const src = t.param(cy.heap.Str);
    defer t.heap.destructStr(&src);
    const dst = t.param(cy.heap.Span);
    const s = src.slice();
    const out = dst.items(u8);
    if (out.len < s.len / 2) return error.BufferTooSmall;
    ret.* = hexDecodeSlice(s, out);
    return C.RetOk;
}
