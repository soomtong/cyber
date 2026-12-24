//! The generator of the `random` module: Xoshiro256++ seeded through SplitMix64, Lemire's method for integer ranges
//! and 53-bit floats. The algorithms are written here instead of using `std.Random`, because the manual
//! specifies the stream of a seed, which must not change with Zig. The checks of the arguments and
//! `choice` · `shuffle` are in `random.cy`.
const std = @import("std");
const stdx = @import("stdx");
const cy = @import("../cyber.zig");
const C = @import("../capi.zig");

const Src = @embedFile("random.cy");

comptime {
    @export(&bind, .{ .name = "cl_mod_bind_random", .linkage = .strong });
}

pub fn bind(_: *C.VM, mod: *C.Sym) callconv(.c) C.Bytes {
    cy.core.markBuiltinModule(mod);
    for (funcs) |e| {
        C.mod_add_func(mod, e.@"0", e.@"1");
    }
    return C.to_bytes(Src);
}

const zErrFunc = cy.core.zErrFunc;

/// Each function has two bindings: `t_<name>` uses the thread's generator, `<name>` takes the state of an `Rng`
/// as its first parameter, a span of four `int`.
const funcs = [_]struct { []const u8, C.BindFunc }{
    .{ "t_next_", zErrFunc(next(true)) },
    .{ "next_", zErrFunc(next(false)) },
    .{ "t_range_", zErrFunc(range(true)) },
    .{ "range_", zErrFunc(range(false)) },
    .{ "t_float_", zErrFunc(float(true)) },
    .{ "float_", zErrFunc(float(false)) },
    .{ "t_uniform_", zErrFunc(uniform(true)) },
    .{ "uniform_", zErrFunc(uniform(false)) },
    .{ "t_normal_", zErrFunc(normal(true)) },
    .{ "normal_", zErrFunc(normal(false)) },
    .{ "t_seed_", zErrFunc(seed(true)) },
    .{ "seed_", zErrFunc(seed(false)) },
    .{ "t_seed_os_", zErrFunc(seedOs(true)) },
    .{ "seed_os_", zErrFunc(seedOs(false)) },
    .{ "secure_fill_", zErrFunc(secureFill) },
};

pub const State = [4]u64;

pub fn splitMix64(x: *u64) u64 {
    x.* +%= 0x9e3779b97f4a7c15;
    var z = x.*;
    z = (z ^ (z >> 30)) *% 0xbf58476d1ce4e5b9;
    z = (z ^ (z >> 27)) *% 0x94d049bb133111eb;
    return z ^ (z >> 31);
}

/// Sets the state for `seed`: four outputs of SplitMix64 started at `seed`. It is never all zero.
pub fn seedState(s: *State, seed_val: u64) void {
    var x = seed_val;
    for (s) |*w| w.* = splitMix64(&x);
}

pub fn nextU64(s: *State) u64 {
    const res = std.math.rotl(u64, s[0] +% s[3], 23) +% s[0];
    const t = s[1] << 17;
    s[2] ^= s[0];
    s[3] ^= s[1];
    s[1] ^= s[2];
    s[0] ^= s[3];
    s[2] ^= t;
    s[3] = std.math.rotl(u64, s[3], 45);
    return res;
}

/// Returns a value in `[0, n)` without bias, for `n > 0` (Lemire, "Fast Random Integer Generation in an Interval",
/// 2019).
pub fn below(s: *State, n: u64) u64 {
    var m: u128 = @as(u128, nextU64(s)) * n;
    var low: u64 = @truncate(m);
    if (low < n) {
        const threshold = (0 -% n) % n;
        while (low < threshold) {
            m = @as(u128, nextU64(s)) * n;
            low = @truncate(m);
        }
    }
    return @intCast(m >> 64);
}

/// Returns a value in `[start, end)` for `start < end`.
pub fn rangeInt(s: *State, start: i64, end: i64) i64 {
    const n = @as(u64, @bitCast(end)) -% @as(u64, @bitCast(start));
    return @bitCast(@as(u64, @bitCast(start)) +% below(s, n));
}

/// Returns a value in `[0, 1)` from the top 53 bits.
pub fn floatU(s: *State) f64 {
    return @as(f64, @floatFromInt(nextU64(s) >> 11)) * 0x1.0p-53;
}

/// Returns a value in `[lo, hi)` for finite `lo < hi`, or `lo` when they are equal. The value is mixed from both ends,
/// so that a wide range does not overflow. A value that rounds up to `hi` is drawn again.
pub fn uniformF(s: *State, lo: f64, hi: f64) f64 {
    if (lo == hi) return lo;
    while (true) {
        const u = floatU(s);
        const x = lo * (1 - u) + hi * u;
        if (x >= lo and x < hi) return x;
    }
}

/// Returns a normally distributed value by Marsaglia's polar method. The second value of each pair is not kept, so a
/// value depends only on the state.
pub fn normalF(s: *State, mean: f64, sd: f64) f64 {
    while (true) {
        const u = 2 * floatU(s) - 1;
        const v = 2 * floatU(s) - 1;
        const q = u * u + v * v;
        if (q > 0 and q < 1) {
            return mean + sd * u * @sqrt(-2 * @log(q) / q);
        }
    }
}

fn osSeed() u64 {
    var buf: [8]u8 = undefined;
    std.Io.random(stdx.io(), &buf);
    return std.mem.readInt(u64, &buf, .little);
}

/// Returns the state of the thread's generator, which is seeded from the system on first use.
fn threadState(t: *cy.Thread) *State {
    if (t.rng == null) {
        var s: State = undefined;
        seedState(&s, osSeed());
        t.rng = s;
    }
    return &t.rng.?;
}

/// Returns the state for a binding: the thread's, or the span of an `Rng` that is the first parameter.
fn stateOf(comptime implicit: bool, t: *cy.Thread) *State {
    if (implicit) return threadState(t);
    const span = t.param(cy.heap.Span);
    std.debug.assert(span.len == 4);
    return @ptrCast(span.items(u64).ptr);
}

fn next(comptime implicit: bool) fn (*cy.Thread) anyerror!C.Ret {
    return struct {
        fn f(t: *cy.Thread) anyerror!C.Ret {
            const ret = t.ret(u64);
            ret.* = nextU64(stateOf(implicit, t));
            return C.RetOk;
        }
    }.f;
}

fn range(comptime implicit: bool) fn (*cy.Thread) anyerror!C.Ret {
    return struct {
        fn f(t: *cy.Thread) anyerror!C.Ret {
            const ret = t.ret(i64);
            const s = stateOf(implicit, t);
            const start = t.param(i64);
            const end = t.param(i64);
            ret.* = rangeInt(s, start, end);
            return C.RetOk;
        }
    }.f;
}

fn float(comptime implicit: bool) fn (*cy.Thread) anyerror!C.Ret {
    return struct {
        fn f(t: *cy.Thread) anyerror!C.Ret {
            const ret = t.ret(f64);
            ret.* = floatU(stateOf(implicit, t));
            return C.RetOk;
        }
    }.f;
}

fn uniform(comptime implicit: bool) fn (*cy.Thread) anyerror!C.Ret {
    return struct {
        fn f(t: *cy.Thread) anyerror!C.Ret {
            const ret = t.ret(f64);
            const s = stateOf(implicit, t);
            const lo = t.param(f64);
            const hi = t.param(f64);
            ret.* = uniformF(s, lo, hi);
            return C.RetOk;
        }
    }.f;
}

fn normal(comptime implicit: bool) fn (*cy.Thread) anyerror!C.Ret {
    return struct {
        fn f(t: *cy.Thread) anyerror!C.Ret {
            const ret = t.ret(f64);
            const s = stateOf(implicit, t);
            const mean = t.param(f64);
            const sd = t.param(f64);
            ret.* = normalF(s, mean, sd);
            return C.RetOk;
        }
    }.f;
}

fn seed(comptime implicit: bool) fn (*cy.Thread) anyerror!C.Ret {
    return struct {
        fn f(t: *cy.Thread) anyerror!C.Ret {
            const s = stateOf(implicit, t);
            seedState(s, @bitCast(t.param(i64)));
            return C.RetOk;
        }
    }.f;
}

fn seedOs(comptime implicit: bool) fn (*cy.Thread) anyerror!C.Ret {
    return struct {
        fn f(t: *cy.Thread) anyerror!C.Ret {
            const s = stateOf(implicit, t);
            seedState(s, osSeed());
            return C.RetOk;
        }
    }.f;
}

/// `fn secure_fill_(buf [&]byte) -> bool`: fills `buf` from the system's secure source, without a generator in
/// process memory. `false` when the system has none.
fn secureFill(t: *cy.Thread) anyerror!C.Ret {
    const ret = t.ret(bool);
    const span = t.param(cy.heap.Span);
    if (span.len == 0) {
        ret.* = true;
        return C.RetOk;
    }
    stdx.io().randomSecure(span.items(u8)) catch {
        ret.* = false;
        return C.RetOk;
    };
    ret.* = true;
    return C.RetOk;
}
