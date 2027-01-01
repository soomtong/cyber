//! Kernel of the `diff` module: the shortest edit script of two sequences of ids, by the linear-space variant of Myers'
//! O(ND) algorithm ("An O(ND) Difference Algorithm and Its Variations", 1986, section 4b). `diff.cy` turns lines or
//! items into ids and the marks into edits.

const std = @import("std");
const cy = @import("../cyber.zig");
const C = @import("../capi.zig");

pub const Src = @embedFile("diff.cy");

pub fn bind(_: *C.VM, mod: *C.Sym) callconv(.c) C.Bytes {
    cy.core.markBuiltinModule(mod);
    for (funcs) |e| {
        C.mod_add_func(mod, e.@"0", e.@"1");
    }
    return C.to_bytes(Src);
}

comptime {
    @export(&bind, .{ .name = "cl_mod_bind_diff", .linkage = .strong });
}

const zErrFunc = cy.core.zErrFunc;

const funcs = [_]struct { []const u8, C.BindFunc }{
    .{ "marks_", zErrFunc(marks) },
};

/// `fn marks_(a [&]int, b [&]int, del [&]int, ins [&]int)`: sets `del[i]` to 1 for each id of `a` that the script
/// deletes, and `ins[j]` for each of `b` that it inserts. The others are common to both.
fn marks(t: *cy.Thread) anyerror!C.Ret {
    const a = t.param(cy.heap.Span).items(i64);
    const b = t.param(cy.heap.Span).items(i64);
    const del = t.param(cy.heap.Span).items(i64);
    const ins = t.param(cy.heap.Span).items(i64);
    if (del.len != a.len or ins.len != b.len) return t.ret_panic("Bad marks.");
    try diffMarks(t.alloc, a, b, del, ins);
    return C.RetOk;
}

const Range = struct { a_lo: usize, a_hi: usize, b_lo: usize, b_hi: usize };

pub fn diffMarks(alloc: std.mem.Allocator, a: []const i64, b: []const i64, del: []i64, ins: []i64) !void {
    @memset(del, 0);
    @memset(ins, 0);
    // One buffer for both frontiers, big enough for the whole problem; each part uses its front.
    const max_d = (a.len + b.len + 1) / 2 + 1;
    const v = try alloc.alloc(isize, 4 * max_d + 4);
    defer alloc.free(v);
    // A stack instead of recursion: the parts can nest as deep as the script is long.
    var stack: std.ArrayList(Range) = .empty;
    defer stack.deinit(alloc);
    try stack.append(alloc, .{ .a_lo = 0, .a_hi = a.len, .b_lo = 0, .b_hi = b.len });
    while (stack.pop()) |r0| {
        var r = r0;
        // The common start and end are in no script.
        while (r.a_lo < r.a_hi and r.b_lo < r.b_hi and a[r.a_lo] == b[r.b_lo]) {
            r.a_lo += 1;
            r.b_lo += 1;
        }
        while (r.a_lo < r.a_hi and r.b_lo < r.b_hi and a[r.a_hi - 1] == b[r.b_hi - 1]) {
            r.a_hi -= 1;
            r.b_hi -= 1;
        }
        if (r.a_lo == r.a_hi) {
            @memset(ins[r.b_lo..r.b_hi], 1);
            continue;
        }
        if (r.b_lo == r.b_hi) {
            @memset(del[r.a_lo..r.a_hi], 1);
            continue;
        }
        const sa = a[r.a_lo..r.a_hi];
        const sb = b[r.b_lo..r.b_hi];
        if (bisect(sa, sb, v)) |mid| {
            try stack.append(alloc, .{ .a_lo = r.a_lo + mid[0], .a_hi = r.a_hi, .b_lo = r.b_lo + mid[1], .b_hi = r.b_hi });
            try stack.append(alloc, .{ .a_lo = r.a_lo, .a_hi = r.a_lo + mid[0], .b_lo = r.b_lo, .b_hi = r.b_lo + mid[1] });
        } else {
            @memset(del[r.a_lo..r.a_hi], 1);
            @memset(ins[r.b_lo..r.b_hi], 1);
        }
    }
}

/// Finds a point `{x, y}` on a shortest path from `{0, 0}` to `{a.len, b.len}` that splits it into two smaller
/// problems, by searching from both ends until the paths meet. `null` when the sequences have nothing in common.
/// Both are non-empty. It follows the bisection of diff-match-patch, which skips diagonals that left the grid.
fn bisect(a: []const i64, b: []const i64, v: []isize) ?[2]usize {
    const n: isize = @intCast(a.len);
    const m: isize = @intCast(b.len);
    const max_d: isize = @divTrunc(n + m + 1, 2);
    const off = max_d;
    const len: usize = @intCast(2 * max_d + 2);
    const v1 = v[0..len];
    const v2 = v[len .. 2 * len];
    @memset(v1, -1);
    @memset(v2, -1);
    v1[@intCast(off + 1)] = 0;
    v2[@intCast(off + 1)] = 0;
    const delta = n - m;
    // When the difference of the lengths is odd, the forward path meets the reverse one; else the reverse meets it.
    const front = @mod(delta, 2) != 0;
    var k1start: isize = 0;
    var k1end: isize = 0;
    var k2start: isize = 0;
    var k2end: isize = 0;
    var d: isize = 0;
    while (d < max_d) : (d += 1) {
        var k1 = -d + k1start;
        while (k1 <= d - k1end) : (k1 += 2) {
            const k1o: usize = @intCast(off + k1);
            var x1 = if (k1 == -d or (k1 != d and v1[k1o - 1] < v1[k1o + 1])) v1[k1o + 1] else v1[k1o - 1] + 1;
            var y1 = x1 - k1;
            while (x1 < n and y1 < m and a[@intCast(x1)] == b[@intCast(y1)]) {
                x1 += 1;
                y1 += 1;
            }
            v1[k1o] = x1;
            if (x1 > n) {
                k1end += 2;
            } else if (y1 > m) {
                k1start += 2;
            } else if (front) {
                const k2o = off + delta - k1;
                if (k2o >= 0 and k2o < len and v2[@intCast(k2o)] != -1) {
                    const x2 = n - v2[@intCast(k2o)];
                    if (x1 >= x2) return .{ @intCast(x1), @intCast(y1) };
                }
            }
        }
        var k2 = -d + k2start;
        while (k2 <= d - k2end) : (k2 += 2) {
            const k2o: usize = @intCast(off + k2);
            var x2 = if (k2 == -d or (k2 != d and v2[k2o - 1] < v2[k2o + 1])) v2[k2o + 1] else v2[k2o - 1] + 1;
            var y2 = x2 - k2;
            while (x2 < n and y2 < m and a[@intCast(n - x2 - 1)] == b[@intCast(m - y2 - 1)]) {
                x2 += 1;
                y2 += 1;
            }
            v2[k2o] = x2;
            if (x2 > n) {
                k2end += 2;
            } else if (y2 > m) {
                k2start += 2;
            } else if (!front) {
                const k1o = off + delta - k2;
                if (k1o >= 0 and k1o < len and v1[@intCast(k1o)] != -1) {
                    const x1 = v1[@intCast(k1o)];
                    const y1 = off + x1 - k1o;
                    if (x1 >= n - x2) return .{ @intCast(x1), @intCast(y1) };
                }
            }
        }
    }
    return null;
}
