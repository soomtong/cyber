//! Kernels of the `hash` module over `std.crypto`. The state of a `Hasher` lives in a `[]int` of `hash.cy`, so it
//! needs no handle. Each call copies the state into an aligned local, works on it and copies it back. A copy is a
//! complete state, because the states of the hashes of `std.crypto` hold no pointers.

const std = @import("std");
const cy = @import("../cyber.zig");
const C = @import("../capi.zig");
const crypto = std.crypto;

pub const Src = @embedFile("hash.cy");

pub fn bind(_: *C.VM, mod: *C.Sym) callconv(.c) C.Bytes {
    cy.core.markBuiltinModule(mod);
    for (funcs) |e| {
        C.mod_add_func(mod, e.@"0", e.@"1");
    }
    return C.to_bytes(Src);
}

comptime {
    @export(&bind, .{ .name = "cl_mod_bind_hash", .linkage = .strong });
}

const zErrFunc = cy.core.zErrFunc;

const funcs = [_]struct { []const u8, C.BindFunc }{
    .{ "state_words_", zErrFunc(stateWords) },
    .{ "digest_len_", zErrFunc(digestLen) },
    .{ "init_", zErrFunc(init) },
    .{ "update_str_", zErrFunc(updateStr) },
    .{ "update_bytes_", zErrFunc(updateBytes) },
    .{ "final_", zErrFunc(final) },
    .{ "hmac_", zErrFunc(hmac) },
    .{ "pbkdf2_", zErrFunc(pbkdf2) },
    .{ "equal_", zErrFunc(equal) },
};

/// The algorithms in the order of the cases of `hash.Algorithm`.
const Algs = [_]type{
    crypto.hash.Md5,
    crypto.hash.Sha1,
    crypto.hash.sha2.Sha224,
    crypto.hash.sha2.Sha256,
    crypto.hash.sha2.Sha384,
    crypto.hash.sha2.Sha512,
    crypto.hash.sha3.Sha3_256,
    crypto.hash.sha3.Sha3_512,
    crypto.hash.Blake3,
};

fn wordsOf(comptime T: type) usize {
    return (@sizeOf(T) + 7) / 8;
}

/// `fn state_words_(alg int) -> int`: the number of words of a state.
fn stateWords(t: *cy.Thread) anyerror!C.Ret {
    const ret = t.ret(i64);
    const alg = t.param(i64);
    ret.* = 0;
    inline for (Algs, 0..) |T, i| {
        if (alg == i) ret.* = @intCast(wordsOf(T));
    }
    if (ret.* == 0) return error.BadAlgorithm;
    return C.RetOk;
}

/// `fn digest_len_(alg int) -> int`
fn digestLen(t: *cy.Thread) anyerror!C.Ret {
    const ret = t.ret(i64);
    const alg = t.param(i64);
    ret.* = 0;
    inline for (Algs, 0..) |T, i| {
        if (alg == i) ret.* = T.digest_length;
    }
    if (ret.* == 0) return error.BadAlgorithm;
    return C.RetOk;
}

fn stateBytes(comptime T: type, span: cy.heap.Span) ![]u8 {
    const words = span.items(u64);
    if (words.len < wordsOf(T)) return error.BadState;
    return std.mem.sliceAsBytes(words)[0..@sizeOf(T)];
}

/// `fn init_(alg int, state [&]int)`
fn init(t: *cy.Thread) anyerror!C.Ret {
    const alg = t.param(i64);
    const span = t.param(cy.heap.Span);
    inline for (Algs, 0..) |T, i| {
        if (alg == i) {
            const h = T.init(.{});
            @memcpy(try stateBytes(T, span), std.mem.asBytes(&h));
            return C.RetOk;
        }
    }
    return error.BadAlgorithm;
}

fn update(alg: i64, span: cy.heap.Span, data: []const u8) !void {
    inline for (Algs, 0..) |T, i| {
        if (alg == i) {
            const bytes = try stateBytes(T, span);
            var h: T = undefined;
            @memcpy(std.mem.asBytes(&h), bytes);
            h.update(data);
            @memcpy(bytes, std.mem.asBytes(&h));
            return;
        }
    }
    return error.BadAlgorithm;
}

/// `fn update_str_(alg int, state [&]int, data str)`
fn updateStr(t: *cy.Thread) anyerror!C.Ret {
    const alg = t.param(i64);
    const span = t.param(cy.heap.Span);
    const data = t.param(cy.heap.Str);
    try update(alg, span, data.slice());
    return C.RetOk;
}

/// `fn update_bytes_(alg int, state [&]int, data [&]byte)`
fn updateBytes(t: *cy.Thread) anyerror!C.Ret {
    const alg = t.param(i64);
    const span = t.param(cy.heap.Span);
    const data = t.param(cy.heap.Span);
    try update(alg, span, data.items(u8));
    return C.RetOk;
}

/// `fn final_(alg int, state [&]int, out [&]byte)`: writes the digest to `out`, which holds `digest_len_(alg)`
/// bytes. The state does not change, so more data can follow.
fn final(t: *cy.Thread) anyerror!C.Ret {
    const alg = t.param(i64);
    const span = t.param(cy.heap.Span);
    const out = t.param(cy.heap.Span).items(u8);
    inline for (Algs, 0..) |T, i| {
        if (alg == i) {
            if (out.len != T.digest_length) return error.BadState;
            var h: T = undefined;
            @memcpy(std.mem.asBytes(&h), try stateBytes(T, span));
            h.final(out[0..T.digest_length]);
            return C.RetOk;
        }
    }
    return error.BadAlgorithm;
}

/// The index of BLAKE3 in `Algs`. BLAKE3 has a keyed mode of its own instead of HMAC.
const Blake3Index = Algs.len - 1;

/// `fn hmac_(alg int, key [&]byte, msg [&]byte, out [&]byte)`: HMAC of RFC 2104 over the algorithm. `out` holds
/// `digest_len_(alg)` bytes.
fn hmac(t: *cy.Thread) anyerror!C.Ret {
    const alg = t.param(i64);
    const key = t.param(cy.heap.Span).items(u8);
    const msg = t.param(cy.heap.Span).items(u8);
    const out = t.param(cy.heap.Span).items(u8);
    inline for (Algs, 0..) |T, i| {
        if (i != Blake3Index and alg == i) {
            const M = crypto.auth.hmac.Hmac(T);
            if (out.len != M.mac_length) return error.BadState;
            M.create(out[0..M.mac_length], msg, key);
            return C.RetOk;
        }
    }
    return error.BadAlgorithm;
}

/// `fn pbkdf2_(alg int, password [&]byte, salt [&]byte, rounds int, out [&]byte)`: PBKDF2 of RFC 8018 with HMAC over
/// the algorithm, filling all of `out`. `hash.cy` checks `rounds` and the length of `out`.
fn pbkdf2(t: *cy.Thread) anyerror!C.Ret {
    const alg = t.param(i64);
    const password = t.param(cy.heap.Span).items(u8);
    const salt = t.param(cy.heap.Span).items(u8);
    const rounds = t.param(i64);
    const out = t.param(cy.heap.Span).items(u8);
    if (rounds < 1 or rounds > std.math.maxInt(u32)) return error.BadState;
    inline for (Algs, 0..) |T, i| {
        if (i != Blake3Index and alg == i) {
            try crypto.pwhash.pbkdf2(out, password, salt, @intCast(rounds), crypto.auth.hmac.Hmac(T));
            return C.RetOk;
        }
    }
    return error.BadAlgorithm;
}

/// `fn equal_(a [&]byte, b [&]byte) -> bool`: compares in a time that depends only on the length.
fn equal(t: *cy.Thread) anyerror!C.Ret {
    const ret = t.ret(bool);
    const a = t.param(cy.heap.Span).items(u8);
    const b = t.param(cy.heap.Span).items(u8);
    if (a.len != b.len) {
        ret.* = false;
        return C.RetOk;
    }
    var diff: u8 = 0;
    for (a, b) |x, y| diff |= x ^ y;
    std.mem.doNotOptimizeAway(diff);
    ret.* = diff == 0;
    return C.RetOk;
}
