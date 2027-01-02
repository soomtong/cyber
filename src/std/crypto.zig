//! Kernels of the `crypto` module over `std.crypto`: AEAD, signatures, password hashes and HKDF. `crypto.cy` checks
//! the lengths of keys and nonces and the costs of password hashes before it calls them, and makes the buffers of the
//! results.

const std = @import("std");
const stdx = @import("stdx");
const cy = @import("../cyber.zig");
const C = @import("../capi.zig");
const crypto = std.crypto;

pub const Src = @embedFile("crypto.cy");

pub fn bind(_: *C.VM, mod: *C.Sym) callconv(.c) C.Bytes {
    cy.core.markBuiltinModule(mod);
    for (funcs) |e| {
        C.mod_add_func(mod, e.@"0", e.@"1");
    }
    return C.to_bytes(Src);
}

comptime {
    @export(&bind, .{ .name = "cl_mod_bind_crypto", .linkage = .strong });
}

const zErrFunc = cy.core.zErrFunc;

const funcs = [_]struct { []const u8, C.BindFunc }{
    .{ "aead_seal_", zErrFunc(aeadSeal) },
    .{ "aead_open_", zErrFunc(aeadOpen) },
    .{ "sign_public_", zErrFunc(signPublic) },
    .{ "sign_", zErrFunc(sign) },
    .{ "verify_", zErrFunc(verify) },
    .{ "password_hash_", zErrFunc(passwordHash) },
    .{ "password_verify_", zErrFunc(passwordVerify) },
    .{ "hkdf_", zErrFunc(hkdf) },
    .{ "password_key_", zErrFunc(passwordKey) },
    .{ "password_info_", zErrFunc(passwordInfo) },
};

/// The ciphers in the order of the cases of `crypto.Cipher`.
const Ciphers = [_]type{
    crypto.aead.chacha_poly.XChaCha20Poly1305,
    crypto.aead.chacha_poly.ChaCha20Poly1305,
    crypto.aead.aes_gcm.Aes256Gcm,
};

const tag_length = 16;

/// `fn aead_seal_(cipher int, key [&]byte, nonce [&]byte, plain [&]byte, ad [&]byte, out [&]byte)`: writes the
/// ciphertext and then the tag of 16 bytes to `out`, which holds `plain.len + 16` bytes.
fn aeadSeal(t: *cy.Thread) anyerror!C.Ret {
    const cipher = t.param(i64);
    const key = t.param(cy.heap.Span).items(u8);
    const nonce = t.param(cy.heap.Span).items(u8);
    const plain = t.param(cy.heap.Span).items(u8);
    const ad = t.param(cy.heap.Span).items(u8);
    const out = t.param(cy.heap.Span).items(u8);
    inline for (Ciphers, 0..) |A, i| {
        if (cipher == i) {
            if (key.len != A.key_length or nonce.len != A.nonce_length or out.len != plain.len + tag_length) {
                return error.BadLength;
            }
            A.encrypt(out[0..plain.len], out[plain.len..][0..tag_length], plain, ad, nonce[0..A.nonce_length].*, key[0..A.key_length].*);
            return C.RetOk;
        }
    }
    return error.BadAlgorithm;
}

/// `fn aead_open_(cipher int, key [&]byte, nonce [&]byte, sealed [&]byte, ad [&]byte, out [&]byte) -> bool`: checks the
/// tag at the end of `sealed` and writes the plaintext to `out`, which holds `sealed.len - 16` bytes. Returns false,
/// with `out` zeroed, when the tag does not match.
fn aeadOpen(t: *cy.Thread) anyerror!C.Ret {
    const ret = t.ret(bool);
    const cipher = t.param(i64);
    const key = t.param(cy.heap.Span).items(u8);
    const nonce = t.param(cy.heap.Span).items(u8);
    const sealed = t.param(cy.heap.Span).items(u8);
    const ad = t.param(cy.heap.Span).items(u8);
    const out = t.param(cy.heap.Span).items(u8);
    inline for (Ciphers, 0..) |A, i| {
        if (cipher == i) {
            if (key.len != A.key_length or nonce.len != A.nonce_length or sealed.len < tag_length or out.len != sealed.len - tag_length) {
                return error.BadLength;
            }
            const n = sealed.len - tag_length;
            A.decrypt(out, sealed[0..n], sealed[n..][0..tag_length].*, ad, nonce[0..A.nonce_length].*, key[0..A.key_length].*) catch {
                @memset(out, 0);
                ret.* = false;
                return C.RetOk;
            };
            ret.* = true;
            return C.RetOk;
        }
    }
    return error.BadAlgorithm;
}

const Ed25519 = crypto.sign.Ed25519;
const EcdsaP256 = crypto.sign.ecdsa.EcdsaP256Sha256;

fn ed25519Pair(secret: []const u8) ?Ed25519.KeyPair {
    if (secret.len != 32) return null;
    return Ed25519.KeyPair.generateDeterministic(secret[0..32].*) catch null;
}

fn ecdsaPair(secret: []const u8) ?EcdsaP256.KeyPair {
    if (secret.len != 32) return null;
    // `fromBytes` takes any 32 bytes. A scalar must be below the order of the curve and not 0.
    const scalar = crypto.ecc.P256.scalar.Scalar.fromBytes(secret[0..32].*, .big) catch return null;
    if (scalar.isZero()) return null;
    const sk = EcdsaP256.SecretKey.fromBytes(secret[0..32].*) catch return null;
    return EcdsaP256.KeyPair.fromSecretKey(sk) catch null;
}

/// `fn sign_public_(alg int, secret [&]byte, out [&]byte) -> bool`: the public key of a secret key: 32 bytes for
/// Ed25519, 65 bytes of uncompressed SEC1 for ECDSA P-256. False for a secret key that is not valid (a scalar of 0 or
/// not below the order of the curve).
fn signPublic(t: *cy.Thread) anyerror!C.Ret {
    const ret = t.ret(bool);
    const alg = t.param(i64);
    const secret = t.param(cy.heap.Span).items(u8);
    const out = t.param(cy.heap.Span).items(u8);
    ret.* = false;
    switch (alg) {
        0 => if (ed25519Pair(secret)) |kp| {
            if (out.len != 32) return error.BadLength;
            @memcpy(out, &kp.public_key.toBytes());
            ret.* = true;
        },
        1 => if (ecdsaPair(secret)) |kp| {
            if (out.len != 65) return error.BadLength;
            @memcpy(out, &kp.public_key.toUncompressedSec1());
            ret.* = true;
        },
        else => return error.BadAlgorithm,
    }
    return C.RetOk;
}

/// `fn sign_(alg int, secret [&]byte, public [&]byte, msg [&]byte, out [&]byte) -> bool`: the signature of 64
/// bytes, deterministic for both algorithms. False when `secret` is not valid or its public key is not `public`, so
/// that a `KeyPair` whose fields were changed does not sign with another algorithm or key. ECDSA writes `r` and then
/// `s`, as JWS does, with the low `s` of the two that verify (BIP 62, as libsecp256k1 and Go do).
fn sign(t: *cy.Thread) anyerror!C.Ret {
    const ret = t.ret(bool);
    const alg = t.param(i64);
    const secret = t.param(cy.heap.Span).items(u8);
    const public = t.param(cy.heap.Span).items(u8);
    const msg = t.param(cy.heap.Span).items(u8);
    const out = t.param(cy.heap.Span).items(u8);
    if (out.len != 64) return error.BadLength;
    ret.* = false;
    switch (alg) {
        0 => if (ed25519Pair(secret)) |kp| {
            if (!ctEql(&kp.public_key.toBytes(), public)) return C.RetOk;
            const sig = kp.sign(msg, null) catch return C.RetOk;
            @memcpy(out, &sig.toBytes());
            ret.* = true;
        },
        1 => if (ecdsaPair(secret)) |kp| {
            if (!ctEql(&kp.public_key.toUncompressedSec1(), public)) return C.RetOk;
            const sig = kp.sign(msg, null) catch return C.RetOk;
            var bytes = sig.toBytes();
            lowS(bytes[32..64]);
            @memcpy(out, &bytes);
            ret.* = true;
        },
        else => return error.BadAlgorithm,
    }
    return C.RetOk;
}

/// Replaces the `s` of an ECDSA signature by `n - s` when that is smaller. A signature is public, so the comparison
/// need not take constant time.
fn lowS(s: *[32]u8) void {
    const neg = crypto.ecc.P256.scalar.neg(s.*, .big) catch return;
    if (std.mem.order(u8, &neg, s) == .lt) s.* = neg;
}

/// `fn verify_(alg int, public [&]byte, msg [&]byte, sig [&]byte) -> bool`: false also for a public key or a
/// signature that cannot be read.
fn verify(t: *cy.Thread) anyerror!C.Ret {
    const ret = t.ret(bool);
    const alg = t.param(i64);
    const public = t.param(cy.heap.Span).items(u8);
    const msg = t.param(cy.heap.Span).items(u8);
    const sig = t.param(cy.heap.Span).items(u8);
    ret.* = false;
    if (sig.len != 64) return C.RetOk;
    switch (alg) {
        0 => {
            if (public.len != 32) return C.RetOk;
            const pk = Ed25519.PublicKey.fromBytes(public[0..32].*) catch return C.RetOk;
            const s = Ed25519.Signature.fromBytes(sig[0..64].*);
            s.verify(msg, pk) catch return C.RetOk;
            ret.* = true;
        },
        1 => {
            if (public.len != 65) return C.RetOk;
            const pk = EcdsaP256.PublicKey.fromSec1(public) catch return C.RetOk;
            const s = EcdsaP256.Signature.fromBytes(sig[0..64].*);
            s.verify(msg, pk) catch return C.RetOk;
            ret.* = true;
        },
        else => return error.BadAlgorithm,
    }
    return C.RetOk;
}

/// `fn password_hash_(alg int, password str, a int, b int, c int) -> str`: the PHC string of argon2id (`a` passes,
/// `b` KiB of memory, `c` lanes), or the crypt string of bcrypt (`a` the log2 of the rounds) or the PHC string of
/// scrypt (`a` the log2 of N, `b` r, `c` p). A bcrypt password is at most 72 bytes (`crypto.cy` checks it).
fn passwordHash(t: *cy.Thread) anyerror!C.Ret {
    const ret = t.ret(cy.heap.Str);
    const alg = t.param(i64);
    const password = t.param(cy.heap.Str).slice();
    const a = t.param(i64);
    const b = t.param(i64);
    const c = t.param(i64);
    if (a < 0 or b < 0 or c < 0) return error.BadCost;
    const ok = switch (alg) {
        0 => argon2Ok(@intCast(b), @intCast(a), @intCast(c)),
        1 => a >= Limits.bcrypt_rounds_log_min and a <= Limits.bcrypt_rounds_log_max and password.len <= 72,
        2 => scryptOk(@intCast(a), @intCast(b), @intCast(c)),
        else => false,
    };
    if (!ok) return error.BadCost;
    var buf: [256]u8 = undefined;
    const io = stdx.io();
    const text = switch (alg) {
        0 => try crypto.pwhash.argon2.strHash(password, .{
            .allocator = t.alloc,
            .params = .{ .t = @intCast(a), .m = @intCast(b), .p = @intCast(c) },
            .mode = .argon2id,
        }, &buf, io),
        1 => try crypto.pwhash.bcrypt.strHash(password, .{
            .params = .{ .rounds_log = @intCast(a), .silently_truncate_password = true },
            .encoding = .crypt,
        }, &buf, io),
        2 => try crypto.pwhash.scrypt.strHash(password, .{
            .allocator = t.alloc,
            .params = .{ .ln = @intCast(a), .r = @intCast(b), .p = @intCast(c) },
            .encoding = .phc,
        }, &buf, io),
        else => return error.BadAlgorithm,
    };
    ret.* = try t.heap.init_str(text);
    return C.RetOk;
}

/// The limits of the costs of a password hash, for `password_hash_` and for the strings that `password_verify_`
/// reads. A stored string cannot ask for more memory than 1 GiB or for a check of minutes.
pub const Limits = struct {
    pub const argon2_memory_kib = 1 << 20;
    pub const argon2_passes = 32;
    /// KiB times passes: 1 GiB with 4 passes, about 2 s.
    pub const argon2_work = 4 << 20;
    pub const lanes = 64;
    pub const bcrypt_rounds_log_min = 4;
    /// 2^16 rounds, about 3 s.
    pub const bcrypt_rounds_log_max = 16;
    pub const scrypt_memory = 1 << 30;
    /// 128 * r * N * p: 2 GiB, about 3 s.
    pub const scrypt_work = 2 << 30;
    pub const scrypt_r = 32;
    pub const scrypt_p = 16;
};

const Argon2Result = struct {
    alg_id: []const u8,
    alg_version: ?u32,
    m: u32,
    t: u32,
    p: u24,
    salt: crypto.pwhash.phc_format.BinValue(64),
    hash: crypto.pwhash.phc_format.BinValue(64),
};

const ScryptResult = struct {
    alg_id: []const u8,
    ln: u6,
    r: u30,
    p: u30,
    salt: crypto.pwhash.phc_format.BinValue(64),
    hash: crypto.pwhash.phc_format.BinValue(64),
};

const bcrypt_alphabet = "./ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789".*;

/// Compares in a time that depends only on the lengths.
fn ctEql(a: []const u8, b: []const u8) bool {
    if (a.len != b.len) return false;
    var diff: u8 = 0;
    for (a, b) |x, y| diff |= x ^ y;
    std.mem.doNotOptimizeAway(diff);
    return diff == 0;
}

fn scryptOk(ln: u64, r: u64, p: u64) bool {
    if (ln < 1 or ln > 30 or r < 1 or r > Limits.scrypt_r or p < 1 or p > Limits.scrypt_p) return false;
    const mem = 128 * r * (@as(u64, 1) << @intCast(ln));
    return mem <= Limits.scrypt_memory and mem * p <= Limits.scrypt_work;
}

fn argon2Ok(m: u64, t: u64, p: u64) bool {
    return t >= 1 and t <= Limits.argon2_passes and p >= 1 and p <= Limits.lanes and
        m >= 8 * p and m <= Limits.argon2_memory_kib and m * t <= Limits.argon2_work;
}

/// `fn password_verify_(stored str, password str) -> int`: 1 when the password matches, 0 when it does not, -1 when
/// `stored` cannot be read or asks for costs above `Limits`. Reads argon2id, argon2i and argon2d (PHC, version 19),
/// bcrypt (`$2a$`, `$2b$`, `$2y$`) and scrypt (PHC). The derived hash is compared in constant time.
fn passwordVerify(t: *cy.Thread) anyerror!C.Ret {
    const ret = t.ret(i64);
    const stored = t.param(cy.heap.Str).slice();
    const password = t.param(cy.heap.Str).slice();
    ret.* = verifyStored(t.alloc, stored, password) catch |err| switch (err) {
        error.OutOfMemory => return err,
        else => -1,
    };
    return C.RetOk;
}

/// A stored password hash that `password_verify_` and `password_info_` read, with the limits of `Limits` checked.
const Stored = union(enum) {
    argon2: struct { mode: crypto.pwhash.argon2.Mode, r: Argon2Result },
    scrypt: ScryptResult,
    bcrypt: struct { variant: u8, rounds: u6, salt: [crypto.pwhash.bcrypt.salt_length]u8 },
};

fn parseStored(stored: []const u8) !Stored {
    if (std.mem.startsWith(u8, stored, "$argon2")) {
        const r = try crypto.pwhash.phc_format.deserialize(Argon2Result, stored);
        const mode = std.meta.stringToEnum(crypto.pwhash.argon2.Mode, r.alg_id) orelse return error.Format;
        // A string without a version is of version 16, which `std.crypto` does not compute.
        if (r.alg_version != 19) return error.Format;
        if (!argon2Ok(r.m, r.t, r.p)) return error.Format;
        if (r.hash.constSlice().len < 4) return error.Format;
        return .{ .argon2 = .{ .mode = mode, .r = r } };
    }
    if (std.mem.startsWith(u8, stored, "$scrypt$")) {
        const r = try crypto.pwhash.phc_format.deserialize(ScryptResult, stored);
        if (!std.mem.eql(u8, r.alg_id, "scrypt")) return error.Format;
        if (!scryptOk(r.ln, r.r, r.p)) return error.Format;
        if (r.hash.constSlice().len < 16) return error.Format;
        return .{ .scrypt = r };
    }
    if (stored.len == 60 and stored[0] == '$' and stored[1] == '2' and stored[3] == '$' and stored[6] == '$' and
        (stored[2] == 'a' or stored[2] == 'b' or stored[2] == 'y'))
    {
        if (!std.ascii.isDigit(stored[4]) or !std.ascii.isDigit(stored[5])) return error.Format;
        const rounds = std.fmt.parseUnsigned(u6, stored[4..6], 10) catch return error.Format;
        if (rounds < Limits.bcrypt_rounds_log_min or rounds > Limits.bcrypt_rounds_log_max) return error.Format;
        const dec = std.base64.Base64Decoder.init(bcrypt_alphabet, null);
        // The last of the 22 characters holds 2 bits of the salt. Other systems ignore its other 4 bits, so clear
        // them before the strict decoder sees them.
        var salt_str = stored[7..29].*;
        const last = std.mem.indexOfScalar(u8, &bcrypt_alphabet, salt_str[21]) orelse return error.Format;
        salt_str[21] = bcrypt_alphabet[last & 0x30];
        var salt: [crypto.pwhash.bcrypt.salt_length]u8 = undefined;
        dec.decode(&salt, &salt_str) catch return error.Format;
        for (stored[29..]) |ch| {
            if (std.mem.indexOfScalar(u8, &bcrypt_alphabet, ch) == null) return error.Format;
        }
        return .{ .bcrypt = .{ .variant = stored[2], .rounds = rounds, .salt = salt } };
    }
    return error.Format;
}

fn verifyStored(alloc: std.mem.Allocator, stored: []const u8, password: []const u8) !i64 {
    var buf: [64]u8 = undefined;
    defer crypto.secureZero(u8, &buf);
    switch (try parseStored(stored)) {
        .argon2 => |a| {
            const r = a.r;
            const want = r.hash.constSlice();
            const got = buf[0..want.len];
            try crypto.pwhash.argon2.kdf(alloc, got, password, r.salt.constSlice(), .{ .t = r.t, .m = r.m, .p = r.p }, a.mode, stdx.io());
            return @intFromBool(ctEql(got, want));
        },
        .scrypt => |r| {
            const want = r.hash.constSlice();
            const got = buf[0..want.len];
            try crypto.pwhash.scrypt.kdf(alloc, got, password, r.salt.constSlice(), .{ .ln = r.ln, .r = r.r, .p = r.p });
            return @intFromBool(ctEql(got, want));
        },
        .bcrypt => |b| {
            var out: [60]u8 = undefined;
            defer crypto.secureZero(u8, &out);
            // Other systems read only the first 72 bytes of a password, so a hash that they made verifies here.
            const s = try crypto.pwhash.bcrypt.strHashWithSalt(password, .{
                .params = .{ .rounds_log = b.rounds, .silently_truncate_password = true },
                .encoding = .crypt,
            }, &out, b.salt);
            // `$2a$`, `$2b$` and `$2y$` compute the same for passwords of at most 72 bytes. The rounds and the salt
            // were read from `stored`, so only the hash after them is compared.
            return @intFromBool(ctEql(s[29..], stored[29..]));
        },
    }
}

/// `fn password_info_(stored str, out [&]int) -> int`: what `stored` was made with, for `needs_rehash`: 0 for
/// argon2id (`out` gets m, t, p), 1 for bcrypt `$2b$` (the log2 of the rounds), 2 for scrypt (ln, r, p), 3 for the
/// other variants (argon2i, argon2d, `$2a$`, `$2y$`), and -1 for a string that `password_verify_` cannot read.
fn passwordInfo(t: *cy.Thread) anyerror!C.Ret {
    const ret = t.ret(i64);
    const stored = t.param(cy.heap.Str).slice();
    const out = t.param(cy.heap.Span).items(i64);
    if (out.len != 3) return error.BadLength;
    @memset(out, 0);
    const info = parseStored(stored) catch {
        ret.* = -1;
        return C.RetOk;
    };
    ret.* = switch (info) {
        .argon2 => |a| blk: {
            out[0] = a.r.m;
            out[1] = a.r.t;
            out[2] = a.r.p;
            break :blk if (a.mode == .argon2id) 0 else 3;
        },
        .bcrypt => |b| blk: {
            out[0] = b.rounds;
            break :blk if (b.variant == 'b') 1 else 3;
        },
        .scrypt => |r| blk: {
            out[0] = r.ln;
            out[1] = r.r;
            out[2] = r.p;
            break :blk 2;
        },
    };
    return C.RetOk;
}

/// The hashes of HKDF in the order of the cases of `hash.Algorithm` that have one.
const HkdfAlgs = [_]struct { i64, type }{
    .{ 3, crypto.hash.sha2.Sha256 },
    .{ 4, crypto.hash.sha2.Sha384 },
    .{ 5, crypto.hash.sha2.Sha512 },
};

/// `fn password_key_(password str, salt [&]byte, t int, m int, p int, out [&]byte)`: the raw argon2id of `password`
/// and `salt` with `t` passes, `m` KiB and `p` lanes, filling `out` (`crypto.cy` checks the costs and the lengths).
fn passwordKey(t: *cy.Thread) anyerror!C.Ret {
    const password = t.param(cy.heap.Str).slice();
    const salt = t.param(cy.heap.Span).items(u8);
    const passes = t.param(i64);
    const mem = t.param(i64);
    const lanes = t.param(i64);
    const out = t.param(cy.heap.Span).items(u8);
    if (passes < 0 or mem < 0 or lanes < 0) return error.BadCost;
    if (!argon2Ok(@intCast(mem), @intCast(passes), @intCast(lanes))) return error.BadCost;
    if (salt.len < 8 or out.len != 32) return error.BadLength;
    try crypto.pwhash.argon2.kdf(t.alloc, out, password, salt, .{
        .t = @intCast(passes),
        .m = @intCast(mem),
        .p = @intCast(lanes),
    }, .argon2id, stdx.io());
    return C.RetOk;
}

/// `fn hkdf_(alg int, ikm [&]byte, salt [&]byte, info [&]byte, out [&]byte)`: HKDF of RFC 5869 over SHA-256,
/// SHA-384 or SHA-512 (`alg` is the case of `hash.Algorithm`), filling `out`.
fn hkdf(t: *cy.Thread) anyerror!C.Ret {
    const alg = t.param(i64);
    const ikm = t.param(cy.heap.Span).items(u8);
    const salt = t.param(cy.heap.Span).items(u8);
    const info = t.param(cy.heap.Span).items(u8);
    const out = t.param(cy.heap.Span).items(u8);
    inline for (HkdfAlgs) |e| {
        if (alg == e.@"0") {
            const K = crypto.kdf.hkdf.Hkdf(crypto.auth.hmac.Hmac(e.@"1"));
            if (out.len > 255 * K.prk_length) return error.BadLength;
            K.expand(out, info, K.extract(salt, ikm));
            return C.RetOk;
        }
    }
    return error.BadAlgorithm;
}
