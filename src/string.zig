const std = @import("std");
const builtin = @import("builtin");
const stdx = @import("stdx");
const t = stdx.testing;
const cy = @import("cyber.zig");
const rt = cy.rt;
const bt = cy.types.BuiltinTypes;
const log = cy.log.scoped(.string);

fn isAstringScalar(str: []const u8) bool {
    for (str) |ch| {
        if (ch & 0x80 > 0) {
            return false;
        }
    }
    return true;
}

pub fn isAstring(str: []const u8) bool {
    if (comptime std.simd.suggestVectorLength(u8)) |VecSize| {
        var vbuf: @Vector(VecSize, u8) = undefined;
        var i: usize = 0;
        while (i + VecSize <= str.len) : (i += VecSize) {
            vbuf = str[i..i+VecSize][0..VecSize].*;
            const res = @reduce(.Or, vbuf);
            if (res & 0x80 > 0) {
                // Found non ascii char.
                return false;
            }
        }
        if (i < str.len) {
            // Remaining use cpu.
            return isAstringScalar(str[i..]);
        }
        return true;
    } else {
        return isAstringScalar(str);
    }
}

/// Validates a UTF-8 string and returns the char length.
/// If the char length returned is the same as the byte len, it's also a valid ascii string.
/// TODO: Implement SIMD version.
pub fn validateUtf8(s: []const u8) ?usize {
    var charLen: usize = 0;
    var i: usize = 0;
    while (i < s.len) {
        const cp_len = std.unicode.utf8ByteSequenceLength(s[i]) catch return null;
        if (i + cp_len > s.len) {
            return null;
        }
        _ = stdx.utf8Decode(s[i .. i + cp_len]) catch {
            return null;
        };
        i += cp_len;
        charLen += 1;
    }
    return charLen;
}

pub fn countRunes(s: []const u8) usize {
    var len: usize = 0;
    var i: usize = 0;
    while (i < s.len) {
        const cp_len = std.unicode.utf8ByteSequenceLength(s[i]) catch {
            i += 1;
            len += 1;
            continue;
        };
        i += cp_len;
        len += 1;
    }
    return len;
}

pub fn utf8CharSliceAt(str: []const u8, idx: usize) ?[]const u8 {
    const cp_len = std.unicode.utf8ByteSequenceLength(str[idx]) catch return null;
    if (idx + cp_len > str.len) {
        return null;
    }
    const slice = str[idx .. idx + cp_len];
    _ = stdx.utf8Decode(slice) catch {
        return null;
    };
    return slice;
}

/// `out_bad_byte` can be used to determine if it's an ascii string.
pub fn ustringSeekByRuneIndex(str: []const u8, byte_idx: usize, rune_idx: usize, target_rune_idx: usize, out_bad_byte: *bool) !usize {
    var i: usize = 0;
    var curCharIdx: usize = 0;
    var bad_byte = false;
    if (target_rune_idx >= rune_idx) {
        i = byte_idx;
        curCharIdx = rune_idx;
    }
    while (true) {
        if (curCharIdx == target_rune_idx) {
            out_bad_byte.* = bad_byte;
            return i;
        } else {
            if (i >= str.len) {
                return error.OutOfBounds;
            }
            const len = std.unicode.utf8ByteSequenceLength(str[i]) catch {
                i += 1;
                curCharIdx += 1;
                bad_byte = true;
                continue;
            };
            i += len;
            curCharIdx += 1;
        }
    }
}

fn indexOfCharScalar(buf: []const u8, needle: u8) ?usize {
    for (buf, 0..) |ch, i| {
        if (ch == needle) {
            return i;
        }
    }
    return null;
}

fn indexOfCharSimdRemain(comptime VecSize: usize, buf: []const u8, needle: u8) ?usize {
    const MaskInt = @Int(.unsigned, VecSize);
    const vbuf = cy.simd.load(VecSize, u8, buf);
    const mask: MaskInt = (@as(MaskInt, 1) << @intCast(buf.len)) - 1;
    const hitMask = @as(MaskInt, @bitCast(vbuf == @as(@Vector(VecSize, u8), @splat(needle)))) & mask;
    if (hitMask > 0) {
        return @ctz(hitMask);
    }
    return null;
}

/// Returns the index of the first `needle` in the part of `buf` that whole groups of four vectors cover. Compares four
/// vectors per step, and looks for the vector with the first hit only when one of the four has a hit.
///
/// This used to be inline asm for AVX2, which had two bugs. It returned `i + 128` for a hit in the fourth vector,
/// because the mask of the third, 0, went to `@ctz`. It also read `ymm1`..`ymm3` in later asm statements that did not
/// own them. LLVM emits the same `vpcmpeqb` / `vpor` / `vpmovmskb` sequence for this code.
fn indexOfCharSimdFixed4(comptime VecSize: usize, buf: []const u8, needle: u8) ?usize {
    const MaskInt = @Int(.unsigned, VecSize);
    const vneedle: @Vector(VecSize, u8) = @splat(needle);
    var i: usize = 0;
    while (i + VecSize * 4 <= buf.len) : (i += VecSize * 4) {
        var masks: [4]MaskInt = undefined;
        inline for (0..4) |k| {
            const v: @Vector(VecSize, u8) = buf[i + k * VecSize ..][0..VecSize].*;
            masks[k] = @bitCast(v == vneedle);
        }
        if ((masks[0] | masks[1] | masks[2] | masks[3]) != 0) {
            inline for (0..4) |k| {
                if (masks[k] != 0) return i + k * VecSize + @ctz(masks[k]);
            }
        }
    }
    return null;
}

fn indexOfCharSimdFixed(comptime VecSize: usize, buf: []const u8, needle: u8) ?usize {
    const MaskInt = @Int(.unsigned, VecSize);
    var vbuf: @Vector(VecSize, u8) = undefined;
    const vneedle: @Vector(VecSize, u8) = @splat(needle);
    var i: usize = 0;
    while (i + VecSize <= buf.len) : (i += VecSize) {
        vbuf = buf[i..i+VecSize][0..VecSize].*;
        const hitMask: MaskInt = @bitCast(vbuf == vneedle);
        if (hitMask > 0) {
            const bitIdx = @ctz(hitMask);
            return i + bitIdx;
        }
    }
    return null;
}

const hasAvx2 = std.Target.x86.featureSetHasAny(builtin.target.cpu.features, .{ .avx2 });
const NullId = std.math.maxInt(u32);

fn indexOfScalar(str: []const u8, needle: []const u8) ?usize {
    return std.mem.find(u8, str, needle);
}

/// `needle` can be any UTF-8 string.
/// `str` is assumed to have `needle.len` additional bytes so that an offset buffer can be loaded without bounds check.
fn indexOfSimdFixed(comptime VecSize: usize, str: []const u8, needle: []const u8) ?usize {
    const MaskInt = @Int(.unsigned, VecSize);
    // Algorithm based on: http://0x80.pl/articles/simd-strfind.html.

    // Set up hashing. Hash end is currently always the last char position in needle.
    const offset = needle.len - 1;
    const first: @Vector(VecSize, u8) = @splat(needle[0]);
    const last: @Vector(VecSize, u8) = @splat(needle[needle.len-1]);

    var i: usize = 0;

    // Scan `Unroll` vectors per step in two stages, without bitmasks until a candidate shows up.
    // Bitmasks are slow on targets without a movemask instruction (aarch64).
    // 1. A byte of `buf1 ^ first` is 0 where the first byte matches. When no byte in the block
    //    matches, the block is skipped after one load per vector, like memchr.
    // 2. A byte of `(buf1 ^ first) | (buf2 ^ last)` is 0 only where the first and the last byte match.
    //    This drops most candidates when the first byte is common.
    const Vec = @Vector(VecSize, u8);
    const zero: Vec = @splat(0);
    const Unroll = 8;
    const Block = VecSize * Unroll;
    while (i + Block <= str.len) : (i += Block) {
        var firsts: [Unroll]Vec = undefined;
        inline for (0..Unroll) |k| {
            const b1: Vec = str[i + k * VecSize ..][0..VecSize].*;
            firsts[k] = b1 ^ first;
        }
        if (@reduce(.Min, minAll(Unroll, Vec, firsts)) != 0) {
            continue;
        }
        var cands: [Unroll]Vec = undefined;
        inline for (0..Unroll) |k| {
            const b2: Vec = @as([*]const u8, @ptrCast(str.ptr + i + k * VecSize + offset))[0..VecSize].*;
            cands[k] = firsts[k] | (b2 ^ last);
        }
        if (@reduce(.Min, minAll(Unroll, Vec, cands)) != 0) {
            continue;
        }
        inline for (0..Unroll) |k| {
            const at = i + k * VecSize;
            var hitMask: MaskInt = @bitCast(cands[k] == zero);
            while (hitMask > 0) {
                const idx = @ctz(hitMask);
                if (std.mem.eql(u8, @as([*]const u8, @ptrCast(str.ptr + at + idx))[0..needle.len], needle)) {
                    return at + idx;
                }
                hitMask = unsetLowestBit(hitMask, idx);
            }
        }
    }

    while (i + VecSize <= str.len) : (i += VecSize) {
        const buf1: @Vector(VecSize, u8) = str[i..i + VecSize][0..VecSize].*;
        const firstMask: MaskInt = @bitCast(buf1 == first);
        if (firstMask > 0) {
            const buf2: @Vector(VecSize, u8) = @as([*]const u8, @ptrCast(str.ptr + i + offset))[0..VecSize].*;
            const lastMask: MaskInt = @bitCast(buf2 == last);
            if (lastMask > 0) {
                var hitMask = firstMask & lastMask;
                // Visit each potential substring match until a match is found.
                while (hitMask > 0) {
                    const idx = @ctz(hitMask);
                    if (std.mem.eql(u8, @as([*]const u8, @ptrCast(str.ptr + i + idx))[0..needle.len], needle)) {
                        return i + idx;
                    }
                    hitMask = unsetLowestBit(hitMask, idx);
                }
            }
        }
    }
    return null;
}

/// `str.len` can be assumed to be >= 1 and < VecSize + needle.len.
fn indexOfSimdRemain(comptime VecSize: usize, str_: []const u8, needle: []const u8) ?usize {
    const MaskInt = @Int(.unsigned, VecSize);

    // This will check up to `VecSize` bytes and any extras after that
    // can be discarded since the length will be < `needle.len`.
    const str = if (str_.len > VecSize) str_[0..VecSize] else str_;

    // Algorithm based on: http://0x80.pl/articles/simd-strfind.html.

    // Set up hashing. Hash end is currently always the last char position in needle.
    const offset = needle.len - 1;
    const first: @Vector(VecSize, u8) = @splat(needle[0]);
    const last: @Vector(VecSize, u8) = @splat(needle[needle.len-1]);

    // `load` fills the lanes past the end with 0, which a needle with a NUL byte would match. So only the starts where
    // the whole needle fits in `str_` count.
    const starts = @min(str_.len - needle.len + 1, VecSize);
    const remainMask: MaskInt = if (starts == VecSize) ~@as(MaskInt, 0) else (@as(MaskInt, 1) << @intCast(starts)) - 1;
    const buf1 = cy.simd.load(VecSize, u8, str);
    const firstMask: MaskInt = @as(MaskInt, @bitCast(buf1 == first)) & remainMask;
    if (firstMask > 0) {
        const buf2 = cy.simd.load(VecSize, u8, str_[offset..]);
        const lastMask: MaskInt = @bitCast(buf2 == last);
        if (lastMask > 0) {
            var hitMask = firstMask & lastMask;
            // Visit each potential substring match until a match is found.
            while (hitMask > 0) {
                const idx = @ctz(hitMask);
                if (std.mem.eql(u8, @as([*]const u8, @ptrCast(str.ptr + idx))[0..needle.len], needle)) {
                    return idx;
                }
                hitMask = unsetLowestBit(hitMask, idx);
            }
        }
    }
    return null;
}

inline fn minAll(comptime N: usize, comptime V: type, vs: [N]V) V {
    var m = vs[0];
    inline for (1..N) |k| m = @min(m, vs[k]);
    return m;
}

inline fn unsetLowestBit(mask: anytype, idx: anytype) @TypeOf(mask) {
    const Mask = @TypeOf(mask);
    // const MaskShiftInt = @Int(.unsigned, std.math.log2(@bitSizeOf(Mask)));
    return mask & ~(@as(Mask, 1) << @intCast(idx));
}

/// Returns the index of the first `needle` in `str`, or `null`. The result is `null` for an empty needle and for a
/// needle longer than `str`.
pub fn indexOf(str: []const u8, needle: []const u8) ?usize {
    // The searches below take `str.len - needle.len` and `needle.len - 1`.
    if (needle.len == 0 or needle.len > str.len) return null;
    if (comptime std.simd.suggestVectorLength(u8)) |VecSize| {
        return indexOfSimd(VecSize, str, needle);
    } else {
        return indexOfScalar(str, needle);
    }
}

/// Same as `indexOf` for a given vector size, so that tests can check the sizes of other targets (32 for AVX2, 64 for
/// AVX-512).
/// `needle.len` is assumed to be at least 1 and at most `str.len`.
fn indexOfSimd(comptime VecSize: usize, str: []const u8, needle: []const u8) ?usize {
    var i: usize = 0;
    // Ensure that there is `needle.len` additional bytes after the fixed width.
    const iters = @divTrunc(str.len - needle.len, VecSize);
    if (iters > 0) {
        if (indexOfSimdFixed(VecSize, str[0..iters * VecSize], needle)) |idx| {
            return idx;
        }
        i += iters * VecSize;
    }
    if (i < str.len) {
        if (indexOfSimdRemain(VecSize, str[i..], needle)) |idx| {
            return i + idx;
        }
    }
    return null;
}

fn indexOfAsciiSetScalar(str: []const u8, set: []const u8) ?usize {
    for (str, 0..) |code, i| {
        if (indexOfChar(set, code) != null) {
            return i;
        }
    }
    return null;
}

pub fn indexOfAsciiSetSimdRemain(comptime VecSize: usize, str: []const u8, set: []const u8) ?usize {
    const MaskInt = @Int(.unsigned, VecSize);
    // const MaskShiftInt = @Int(.unsigned, std.math.log2(@bitSizeOf(MaskInt)));

    if (VecSize == 32 and hasAvx2 and builtin.target.cpu.arch == .x86_64) {
        // Same as SimdFixed version with a mask at the end.

        // Construct the LUT.
        // Since it's ASCII, the upper needle mask can have at most 8 bits.
        // Built as an array first: Zig 0.17 only allows comptime indices when storing into a vector.
        var lut_arr: [VecSize]u8 = @splat(0);
        for (set) |code| {
            const lower = code & 0xF;
            const upper = code >> 4; // At most 7.
            // OR: codes that share a lower nibble keep each other's upper bit.
            lut_arr[lower] |= @as(u8, 1) << @intCast(upper);
            // Dupe to upper offset 128 for 256bit vpshufb.
            lut_arr[16 + lower] |= @as(u8, 1) << @intCast(upper);
        }
        const lut: @Vector(VecSize, u8) = lut_arr;

        var upperMaskLut: @Vector(VecSize, u8) = @splat(@as(u8, 0));
        inline for (0..8) |j| {
            upperMaskLut[j] = 1 << j;
            upperMaskLut[8 + j] = 255;
            // Dupe to upper offset 128 for 256bit vpshufb.
            upperMaskLut[16 + j] = 1 << j;
            upperMaskLut[24 + j] = 255;
        }

        const buf = cy.simd.load(VecSize, u8, str);
        const lower: @Vector(VecSize, u8) = buf & @as(@Vector(VecSize, u8), @splat(@as(u8, 0xF)));
        const upper: @Vector(VecSize, u8) = buf >> @splat(@as(u8, 4));

        const needle = asm (
            \\vpshufb %%ymm3, %%ymm0, %%ymm5
            : [ret] "={ymm5}" (-> @Vector(VecSize, u8))
            : [lut] "{ymm0}" (lut),
              [lower] "{ymm3}" (lower),
        );

        const upperMask = asm (
            \\vpshufb %%ymm4, %%ymm1, %%ymm6
            : [ret] "={ymm6}" (-> @Vector(VecSize, u8))
            : [upperMaskLut] "{ymm1}" (upperMaskLut),
              [upper] "{ymm4}" (upper),
        );

        const remainMask: MaskInt = (@as(MaskInt, 1) << @intCast(str.len)) - 1;
        var hitMask = @as(MaskInt, @bitCast((needle & upperMask) == upperMask)) & remainMask;
        if (hitMask > 0) {
            var res = @ctz(hitMask);
            if (str[res] & 0x80 == 0) {
                return res;
            } else {
                // Non-ascii result. Move to next bit in `hitMask`.
                hitMask = unsetLowestBit(hitMask, res);
                while (hitMask > 0) {
                    res = @ctz(hitMask);
                    if (str[res] & 0x80 == 0) {
                        return res;
                    }
                    hitMask = unsetLowestBit(hitMask, res);
                }
            }
        }
        return null;
    } else {
        return indexOfAsciiSetScalar(str, set);
    }
}

pub fn indexOfAsciiSetSimdFixed(comptime VecSize: usize, str: []const u8, set: []const u8) ?usize {
    const MaskInt = @Int(.unsigned, VecSize);

    if (VecSize == 32 and hasAvx2 and builtin.target.cpu.arch == .x86_64) {
        // Based on the algorithm: http://0x80.pl/articles/simd-byte-lookup.html

        // Construct the LUT.
        // Since it's ASCII, the upper needle mask can have at most 8 bits.
        // Built as an array first: Zig 0.17 only allows comptime indices when storing into a vector.
        var lut_arr: [VecSize]u8 = @splat(0);
        for (set) |code| {
            const lower = code & 0xF;
            const upper = code >> 4; // At most 7.
            // OR: codes that share a lower nibble keep each other's upper bit.
            lut_arr[lower] |= @as(u8, 1) << @intCast(upper);
            // Dupe to upper offset 128 for 256bit vpshufb.
            lut_arr[16 + lower] |= @as(u8, 1) << @intCast(upper);
        }
        const lut: @Vector(VecSize, u8) = lut_arr;

        var upperMaskLut: @Vector(VecSize, u8) = @splat(@as(u8, 0));
        inline for (0..8) |j| {
            upperMaskLut[j] = 1 << j;
            // Non-ascii maps to full mask.
            // This is unlikely to match the `lut` but if it does, the final resulting char is validated. 
            upperMaskLut[8 + j] = 255;
            // Dupe to upper offset 128 for 256bit vpshufb.
            upperMaskLut[16 + j] = 1 << j;
            upperMaskLut[24 + j] = 255;
        }

        var i: usize = 0;
        while (i + VecSize <= str.len) : (i += VecSize) {
            const buf: @Vector(VecSize, u8) = str[i..i+VecSize][0..VecSize].*;
            const lower: @Vector(VecSize, u8) = buf & @as(@Vector(VecSize, u8), @splat(@as(u8, 0xF)));
            const upper: @Vector(VecSize, u8) = buf >> @splat(@as(u8, 4));

            const needle = asm (
                \\vpshufb %%ymm3, %%ymm0, %%ymm5
                : [ret] "={ymm5}" (-> @Vector(VecSize, u8))
                : [lut] "{ymm0}" (lut),
                  [lower] "{ymm3}" (lower),
            );

            const upperMask = asm (
                \\vpshufb %%ymm4, %%ymm1, %%ymm6
                : [ret] "={ymm6}" (-> @Vector(VecSize, u8))
                : [upperMaskLut] "{ymm1}" (upperMaskLut),
                  [upper] "{ymm4}" (upper),
            );

            var hitMask: MaskInt = @bitCast((needle & upperMask) == upperMask);
            // `hitMask` bits are relative to `i`.
            while (hitMask > 0) {
                const bit = @ctz(hitMask);
                if (str[i + bit] & 0x80 == 0) {
                    return i + bit;
                }
                // Non-ascii result. Move to next bit in `hitMask`.
                hitMask = unsetLowestBit(hitMask, bit);
            }
        }
        return null;
    } else {
        return indexOfAsciiSetScalar(str, set);
    }
}

pub fn indexOfAsciiSet(str: []const u8, set: []const u8) ?usize {
    if (comptime std.simd.suggestVectorLength(u8)) |VecSize| {
        var i: usize = 0;
        const iters = @divTrunc(str.len, VecSize);
        if (iters > 0) {
            if (indexOfAsciiSetSimdFixed(VecSize, str[i..i + iters * VecSize], set)) |idx| {
                return i + idx;
            }
            i += iters * VecSize;
        }
        if (i < str.len) {
            if (indexOfAsciiSetSimdRemain(VecSize, str[i..], set)) |idx| {
                return i + idx;
            }
        }
        return null;
    } else {
        return indexOfAsciiSetScalar(str, set);
    }
}

/// For Ascii needle.
pub fn indexOfChar(buf: []const u8, needle: u8) ?usize {
    // SIMD is approx 5x faster than scalar.
    if (comptime std.simd.suggestVectorLength(u8)) |VecSize| {
        var i: usize = 0;
        var iters = @divTrunc(buf.len, VecSize * 4);
        if (iters > 0) {
            if (indexOfCharSimdFixed4(VecSize, buf[0..iters * VecSize * 4], needle)) |idx| {
                return idx;
            }
            i += iters * VecSize * 4;
        }
        iters = @divTrunc(buf.len - i, VecSize);
        if (iters > 0) {
            if (indexOfCharSimdFixed(VecSize, buf[i..i + iters * VecSize], needle)) |idx| {
                return i + idx;
            }
            i += iters * VecSize;
        }
        if (i < buf.len) {
            if (indexOfCharSimdRemain(VecSize, buf[i..], needle)) |idx| {
                return i + idx;
            }
        }
        return null;
    } else {
        return indexOfCharScalar(buf, needle);
    }
}

pub fn toUtf8CharIdx(str: []const u8, idx: usize) usize {
    var charIdx: usize = 0;
    var i: usize = 0;
    while (i < idx) {
        const cpLen = std.unicode.utf8ByteSequenceLength(str[i]) catch cy.fatal();
        i += cpLen;
        charIdx += 1;
    }
    return charIdx;
}

pub fn charIndexOfCodepoint(str: []const u8, needle: u21) ?usize {
    var charIdx: usize = 0;
    var i: usize = 0;
    while (i < str.len) {
        const cpLen = std.unicode.utf8ByteSequenceLength(str[i]) catch cy.fatal();
        const cp = stdx.utf8Decode(str[i..i+cpLen]) catch cy.fatal();
        if (cp == needle) {
            return charIdx;
        }
        i += cpLen;
        charIdx += 1;
    }
    return null;
}

fn indexOfNewLineCpu(buf: []const u8) ?usize {
    for (buf, 0..) |ch, i| {
        if (ch == '\n' or ch == '\r') {
            return i;
        }
    }
    return null;
}

test "prepReplacement records usize idxes." {
    const alloc = std.testing.allocator;
    var idxes: std.ArrayList(usize) = .empty;
    defer idxes.deinit(alloc);
    const src = "a--b--c";
    const new_len = try prepReplacement(alloc, src, "--", "+", &idxes);
    try std.testing.expectEqual(5, new_len);
    try std.testing.expectEqualSlices(usize, &.{ 1, 4 }, idxes.items);
    var dst: [5]u8 = undefined;
    replaceAtIdxes(&dst, src, 2, "+", idxes.items);
    try std.testing.expectEqualStrings("a+b+c", &dst);
}

test "ustringSeekByRuneIndex takes usize indexes." {
    var bad_byte: bool = undefined;
    const s = "a\u{e9}b";
    try std.testing.expectEqual(0, try ustringSeekByRuneIndex(s, 0, 0, 0, &bad_byte));
    try std.testing.expectEqual(3, try ustringSeekByRuneIndex(s, 0, 0, 2, &bad_byte));
    try std.testing.expectEqual(4, try ustringSeekByRuneIndex(s, 0, 0, 3, &bad_byte));
    try std.testing.expectError(error.OutOfBounds, ustringSeekByRuneIndex(s, 0, 0, 4, &bad_byte));
    // An index past `u32` gives an error, not a cast abort. A 32-bit `usize` cannot hold it.
    if (@bitSizeOf(usize) >= 64) {
        const big: usize = @intCast(@as(u64, 1) << 33);
        try std.testing.expectError(error.OutOfBounds, ustringSeekByRuneIndex(s, 0, 0, big, &bad_byte));
    }
}

test "string.indexOf matches std.mem.find." {
    const find = struct {
        fn check(str: []const u8, needle: []const u8) !void {
            if (needle.len == 0 or needle.len > str.len) return;
            const exp = std.mem.find(u8, str, needle);
            try t.eq(exp, indexOf(str, needle));
            // Vector sizes of other targets: NEON/SSE, AVX2, AVX-512.
            inline for (.{ 16, 32, 64 }) |vec_size| {
                try t.eq(exp, indexOfSimd(vec_size, str, needle));
            }
        }
    };

    // A needle at every position, across the vector and unrolled block boundaries.
    var buf: [400]u8 = @splat('a');
    for (0..buf.len - 5) |pos| {
        @memcpy(buf[pos..][0..5], "xyzzy");
        try find.check(&buf, "xyzzy");
        try find.check(buf[0 .. pos + 5], "xyzzy");
        try find.check(&buf, "xyzz!");
        @memset(buf[pos..][0..5], 'a');
    }

    // Random text over a small alphabet, so first and last byte candidates are common.
    var prng = std.Random.DefaultPrng.init(0xc0ffee);
    const rand = prng.random();
    var str: [700]u8 = undefined;
    var needle: [70]u8 = undefined;
    for (0..3000) |_| {
        const len = rand.uintAtMost(usize, str.len);
        for (str[0..len]) |*ch| ch.* = 'a' + rand.uintLessThan(u8, 3);
        const nlen = 1 + rand.uintLessThan(usize, needle.len);
        if (len >= nlen and rand.boolean()) {
            const at = rand.uintAtMost(usize, len - nlen);
            @memcpy(needle[0..nlen], str[at..][0..nlen]);
        } else {
            for (needle[0..nlen]) |*ch| ch.* = 'a' + rand.uintLessThan(u8, 3);
        }
        try find.check(str[0..len], needle[0..nlen]);
    }

    // NUL bytes. `cy.simd.load` fills the lanes past the end with them, and a needle with a NUL byte used to match
    // there.
    for (0..3000) |_| {
        const len = rand.uintAtMost(usize, 300);
        for (str[0..len]) |*ch| ch.* = if (rand.uintLessThan(u8, 4) == 0) 0 else 'a';
        // Also longer than a vector.
        const nlen = 1 + rand.uintLessThan(usize, if (rand.boolean()) 4 else needle.len);
        for (needle[0..nlen]) |*ch| ch.* = if (rand.boolean()) 0 else 'a';
        try find.check(str[0..len], needle[0..nlen]);
    }
}

test "indexOfAsciiSet matches the scalar search." {
    // Codes that share a lower nibble (`,` 0x2C and `<` 0x3C) and non-ascii bytes after the first vector.
    var prng = std.Random.DefaultPrng.init(0x5e7);
    const rand = prng.random();
    const alphabet = "ab,<L\\|\x80\xc3";
    const sets = [_][]const u8{ ",<", "<,", ",", "<", "L|\\", "z", ",<L|" };
    var str: [300]u8 = undefined;
    for (0..3000) |_| {
        const len = rand.uintAtMost(usize, str.len);
        for (str[0..len]) |*ch| {
            // Mostly filler so hits land in later vectors.
            ch.* = if (rand.uintLessThan(u8, 8) == 0) alphabet[rand.uintLessThan(usize, alphabet.len)] else 'x';
        }
        for (sets) |set| {
            try t.eq(indexOfAsciiSetScalar(str[0..len], set), indexOfAsciiSet(str[0..len], set));
        }
    }
}

test "indexOfNewLineCpu()" {
    const str = "abcxyz\nfoobar\rdeadbeef\r\nzzz";
    try t.eq(indexOfNewLineCpu(str).?, 6);
    try t.eq(indexOfNewLineCpu(str[7..]).?, 6);
    try t.eq(indexOfNewLineCpu(str[14..]).?, 8);
    try t.eq(indexOfNewLineCpu(str[24..]), null);
}

pub fn indexOfNewLine(buf: []const u8) ?usize {
    if (comptime std.simd.suggestVectorLength(u8)) |VecSize| {
        const MaskInt = @Int(.unsigned, VecSize);
        var vbuf: @Vector(VecSize, u8) = undefined;
        const lfNeedle: @Vector(VecSize, u8) = @splat(@as(u8, '\n'));
        const crNeedle: @Vector(VecSize, u8) = @splat(@as(u8, '\r'));
        var i: usize = 0;
        while (i + VecSize <= buf.len) : (i += VecSize) {
            vbuf = buf[i..i+VecSize][0..VecSize].*;
            const lfHits: MaskInt = @bitCast(vbuf == lfNeedle);
            const crHits: MaskInt = @bitCast(vbuf == crNeedle);
            const bitIdx = @ctz(lfHits | crHits);
            if (bitIdx < VecSize) {
                // Found.
                return i + bitIdx;
            }
        }
        if (i < buf.len) {
            // Remaining use cpu.
            if (indexOfNewLineCpu(buf[i..])) |res| {
                return i + res;
            }
        }
        return null;
    } else {
        return indexOfNewLineCpu(buf);
    }
}

/// Like std.mem.replacementSize but also records the idxes.
/// The idxes are `usize`, so a string past 4 GB works.
pub fn prepReplacement(alloc: std.mem.Allocator, str: []const u8, needle: []const u8, replacement: []const u8, idxes: *std.ArrayList(usize)) !usize {
    if (needle.len == 0) {
        return str.len;
    }
    var i: usize = 0;
    var size: usize = str.len;
    while (i < str.len) {
        if (std.mem.startsWith(u8, str[i..], needle)) {
            size = size - needle.len + replacement.len;
            try idxes.append(alloc, i);
            i += needle.len;
        } else {
            i += 1;
        }
    }
    return size;
}

pub fn replaceAtIdxes(dst: []u8, src: []const u8, needleLen: usize, replacement: []const u8, idxes: []const usize) void {
    var dstIdx: usize = 0;
    var srcIdx: usize = 0;
    for (idxes) |idx| {
        // First copy segment between last `idx` and this `idx`.
        const preSegmentLen = idx - srcIdx;
        @memcpy(dst[dstIdx..dstIdx + preSegmentLen], src[srcIdx..idx]);
        dstIdx += preSegmentLen;

        // Copy replacement.
        @memcpy(dst[dstIdx..dstIdx + replacement.len], replacement);
        dstIdx += replacement.len;
        srcIdx = idx + needleLen;
    }
    // Copy end segment.
    @memcpy(dst[dstIdx..], src[srcIdx..]);
}

pub fn utf8CodeAtNoCheck(str: []const u8, idx: usize) u21 {
    const len = std.unicode.utf8ByteSequenceLength(str[idx]) catch cy.fatal();
    return stdx.utf8Decode(str[idx..idx+len]) catch cy.fatal();
}

pub fn runeSliceAt(str: []const u8, idx: usize, out_bad_byte: *bool) []const u8 {
    const len = std.unicode.utf8ByteSequenceLength(str[idx]) catch {
        out_bad_byte.* = true;
        return str[idx..idx+1];
    };
    if (idx + len > str.len) {
        // A sequence cut off by the end of the string.
        out_bad_byte.* = true;
        return str[idx..idx+1];
    }
    out_bad_byte.* = false;
    return str[idx..idx+len];
}

const ReplacementCharSlice = &.{0xEF, 0xBF, 0xBD};
