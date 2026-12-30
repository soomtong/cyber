//! Kernels of the `numeric` module. An array comes as its buffer and a layout: the offset of the first element and the
//! steps between rows and between columns, in elements. A vector is one row. Every kernel checks that the layout stays
//! inside the buffer before it touches an element, so a mistake in `numeric.cy` cannot read or write outside of it.
//!
//! The kernels take time in proportion to the elements that the script allocated, so they do not look at the interrupt
//! request of the VM. `matmul` can take much longer than that. It looks, and counts fuel.

const std = @import("std");
const cy = @import("../cyber.zig");
const C = @import("../capi.zig");

pub const Src = @embedFile("numeric.cy");

pub fn bind(_: *C.VM, mod: *C.Sym) callconv(.c) C.Bytes {
    cy.core.markBuiltinModule(mod);
    for (funcs) |e| {
        C.mod_add_func(mod, e.@"0", e.@"1");
    }
    return C.to_bytes(Src);
}

comptime {
    @export(&bind, .{ .name = "cl_mod_bind_numeric", .linkage = .strong });
}

const zErrFunc = cy.core.zErrFunc;

const funcs = [_]struct { []const u8, C.BindFunc }{
    .{ "binary_", zErrFunc(binary(f64)) },
    .{ "binary_f32_", zErrFunc(binary(f32)) },
    .{ "binary_int_", zErrFunc(binary(i64)) },
    .{ "scalar_", zErrFunc(scalar(f64)) },
    .{ "scalar_f32_", zErrFunc(scalar(f32)) },
    .{ "scalar_int_", zErrFunc(scalar(i64)) },
    .{ "f32_to_float_", zErrFunc(convert(f32, f64)) },
    .{ "int_to_float_", zErrFunc(convert(i64, f64)) },
    .{ "mask_to_float_", zErrFunc(convert(u8, f64)) },
    .{ "float_to_f32_", zErrFunc(convert(f64, f32)) },
    .{ "int_to_f32_", zErrFunc(convert(i64, f32)) },
    .{ "mask_to_f32_", zErrFunc(convert(u8, f32)) },
    .{ "float_to_int_", zErrFunc(convert(f64, i64)) },
    .{ "f32_to_int_", zErrFunc(convert(f32, i64)) },
    .{ "mask_to_int_", zErrFunc(convert(u8, i64)) },
    .{ "take_", zErrFunc(take(f64)) },
    .{ "take_f32_", zErrFunc(take(f32)) },
    .{ "take_int_", zErrFunc(take(i64)) },
    .{ "reduce_int_", zErrFunc(reduceInt) },
    .{ "arg_extreme_int_", zErrFunc(argExtremeInt) },
    .{ "cumsum_int_", zErrFunc(cumsumInt) },
    .{ "ramp_", zErrFunc(ramp) },
    .{ "overlaps_", zErrFunc(overlaps(f64)) },
    .{ "overlaps_f32_", zErrFunc(overlaps(f32)) },
    .{ "overlaps_int_", zErrFunc(overlaps(i64)) },
    .{ "sum_", zErrFunc(sum) },
    .{ "reduce_axis_", zErrFunc(reduceAxis) },
    .{ "variance_", zErrFunc(varianceAll) },
    .{ "extreme_", zErrFunc(extremeAll) },
    .{ "arg_extreme_", zErrFunc(argExtreme) },
    .{ "dot_", zErrFunc(dot) },
    .{ "matmul_", zErrFunc(matmul) },
    .{ "cumsum_", zErrFunc(cumsum) },
    .{ "histogram_", zErrFunc(histogram) },
    .{ "sort_", zErrFunc(sort(f64)) },
    .{ "sort_int_", zErrFunc(sort(i64)) },
    .{ "argsort_", zErrFunc(argsort(f64)) },
    .{ "argsort_int_", zErrFunc(argsort(i64)) },
    .{ "quantile_", zErrFunc(quantile) },
    .{ "compare_", zErrFunc(compare(f64)) },
    .{ "compare_f32_", zErrFunc(compare(f32)) },
    .{ "compare_int_", zErrFunc(compare(i64)) },
    .{ "compare_scalar_", zErrFunc(compareScalar(f64)) },
    .{ "compare_scalar_f32_", zErrFunc(compareScalar(f32)) },
    .{ "compare_scalar_int_", zErrFunc(compareScalar(i64)) },
    .{ "logic_", zErrFunc(logic) },
    .{ "count_", zErrFunc(countTrue) },
    .{ "select_", zErrFunc(select(f64)) },
    .{ "select_f32_", zErrFunc(select(f32)) },
    .{ "select_int_", zErrFunc(select(i64)) },
    .{ "where_", zErrFunc(where(f64)) },
    .{ "where_f32_", zErrFunc(where(f32)) },
    .{ "where_int_", zErrFunc(where(i64)) },
    .{ "unary_", zErrFunc(unary) },
    .{ "text_", zErrFunc(text(f64)) },
    .{ "text_f32_", zErrFunc(text(f32)) },
    .{ "text_int_", zErrFunc(text(i64)) },
    .{ "text_mask_", zErrFunc(text(u8)) },
};

/// The width of the vectors. It is the same on every target, so that a sum has the same last digit everywhere.
const Lanes = 8;
const V = @Vector(Lanes, f64);

/// An array of numbers.
const View = ViewOf(f64);

/// A mask. An element is a `bool` of the script, 0 or 1.
const Mask = ViewOf(u8);

/// An array of `rows` x `cols` elements.
fn ViewOf(comptime T: type) type {
    return struct {
        const Self = @This();

        ptr: [*]T,
        rows: usize,
        cols: usize,
        row_step: usize,
        col_step: usize,

        /// Reads the buffer, the offset and the two steps from the parameters.
        fn param(t: *cy.Thread, rows: usize, cols: usize) !Self {
            const buf = t.param(cy.heap.Span).items(T);
            const offset = try index(t.param(i64));
            const row_step = try index(t.param(i64));
            const col_step = try index(t.param(i64));
            if (rows != 0 and cols != 0) {
                const down = try std.math.mul(usize, rows - 1, row_step);
                const right = try std.math.mul(usize, cols - 1, col_step);
                const last = try std.math.add(usize, offset, try std.math.add(usize, down, right));
                if (last >= buf.len) return error.OutOfBounds;
                return .{ .ptr = buf.ptr + offset, .rows = rows, .cols = cols, .row_step = row_step, .col_step = col_step };
            }
            return .{ .ptr = buf.ptr, .rows = rows, .cols = cols, .row_step = 0, .col_step = 0 };
        }

        fn row(self: Self, r: usize) [*]T {
            return self.ptr + r * self.row_step;
        }
    };
}

fn index(n: i64) !usize {
    return std.math.cast(usize, n) orelse error.InvalidArgument;
}

/// Reads the rows and columns for a kernel that goes over the elements. An array without elements is 0 x 0 here: its
/// other dimension can be as long as an `int`, with no memory to bound it, and a loop over that would not end.
fn shapeOf(t: *cy.Thread) !struct { usize, usize } {
    const rows = try index(t.param(i64));
    const cols = try index(t.param(i64));
    return if (rows == 0 or cols == 0) .{ 0, 0 } else .{ rows, cols };
}

/// The operations in the order of `Op` in `numeric.cy`.
const Op = enum(i64) { add, sub, mul, div, pow, second };

fn opOf(n: i64) !Op {
    return std.enums.fromInt(Op, n) orelse error.InvalidArgument;
}

/// `T` is a float or a vector of them.
inline fn eval(comptime op: Op, comptime T: type, a: T, b: T) T {
    return switch (op) {
        .add => a + b,
        .sub => a - b,
        .mul => a * b,
        .div => a / b,
        .pow => if (@typeInfo(T) == .float) std.math.pow(T, a, b) else blk: {
            const E = std.meta.Child(T);
            const x: [Lanes]E = a;
            const y: [Lanes]E = b;
            var res: [Lanes]E = undefined;
            for (&res, x, y) |*z, i, j| z.* = std.math.pow(E, i, j);
            break :blk res;
        },
        .second => b,
    };
}

inline fn load(comptime T: type, p: [*]const T, comptime repeat: bool) @Vector(Lanes, T) {
    return if (repeat) @splat(p[0]) else p[0..Lanes].*;
}

/// A row whose numbers lie side by side in `out`, and in `a` and `b` unless one number repeats.
fn denseRow(
    comptime T: type,
    comptime op: Op,
    comptime rep_a: bool,
    comptime rep_b: bool,
    n: usize,
    a: [*]const T,
    b: [*]const T,
    out: [*]T,
) void {
    var i: usize = 0;
    while (i + Lanes <= n) : (i += Lanes) {
        const x = load(T, if (rep_a) a else a + i, rep_a);
        const y = load(T, if (rep_b) b else b + i, rep_b);
        out[i..][0..Lanes].* = eval(op, @Vector(Lanes, T), x, y);
    }
    while (i < n) : (i += 1) {
        out[i] = eval(op, T, a[if (rep_a) 0 else i], b[if (rep_b) 0 else i]);
    }
}

fn applyFloat(comptime T: type, op: Op, a: ViewOf(T), b: ViewOf(T), out: ViewOf(T)) void {
    switch (op) {
        inline else => |o| {
            for (0..out.rows) |r| {
                const x = a.row(r);
                const y = b.row(r);
                const z = out.row(r);
                if (out.col_step == 1 and a.col_step == 1 and b.col_step == 1) {
                    denseRow(T, o, false, false, out.cols, x, y, z);
                } else if (out.col_step == 1 and a.col_step == 1 and b.col_step == 0) {
                    denseRow(T, o, false, true, out.cols, x, y, z);
                } else if (out.col_step == 1 and a.col_step == 0 and b.col_step == 1) {
                    denseRow(T, o, true, false, out.cols, x, y, z);
                } else {
                    for (0..out.cols) |c| {
                        z[c * out.col_step] = eval(o, T, x[c * a.col_step], y[c * b.col_step]);
                    }
                }
            }
        },
    }
}

/// What stops a kernel of `int`, in the words of the same operation on two numbers.
const Fault = enum {
    overflow,
    zero_div,

    fn panic(self: Fault, t: *cy.Thread) C.Ret {
        return t.ret_panic(switch (self) {
            .overflow => "Integer overflow.",
            .zero_div => "Division by zero.",
        });
    }
};

/// One row of `int`. The steps are constants for the usual rows, which lets the compiler use vectors.
inline fn intRow(comptime op: Op, n: usize, a: [*]const i64, a_step: usize, b: [*]const i64, b_step: usize, out: [*]i64, out_step: usize) ?Fault {
    var lost: u1 = 0;
    for (0..n) |i| {
        const x = a[i * a_step];
        const y = b[i * b_step];
        out[i * out_step] = switch (op) {
            .add, .sub, .mul => blk: {
                const res, const bit = switch (op) {
                    .add => @addWithOverflow(x, y),
                    .sub => @subWithOverflow(x, y),
                    else => @mulWithOverflow(x, y),
                };
                lost |= bit;
                break :blk res;
            },
            .div => blk: {
                if (y == 0) return .zero_div;
                if (y == -1 and x == std.math.minInt(i64)) return .overflow;
                break :blk @divTrunc(x, y);
            },
            .pow => cy.cte.evalIntPow(i64, x, y) orelse return .overflow,
            .second => y,
        };
    }
    return if (lost != 0) .overflow else null;
}

fn applyInt(op: Op, a: ViewOf(i64), b: ViewOf(i64), out: ViewOf(i64)) ?Fault {
    switch (op) {
        inline else => |o| for (0..out.rows) |r| {
            const x = a.row(r);
            const y = b.row(r);
            const z = out.row(r);
            const dense = out.col_step == 1 and a.col_step == 1;
            const fault = if (dense and b.col_step == 1)
                intRow(o, out.cols, x, 1, y, 1, z, 1)
            else if (dense and b.col_step == 0)
                intRow(o, out.cols, x, 1, y, 0, z, 1)
            else
                intRow(o, out.cols, x, a.col_step, y, b.col_step, z, out.col_step);
            if (fault) |f| return f;
        },
    }
    return null;
}

fn apply(comptime T: type, t: *cy.Thread, op: Op, a: ViewOf(T), b: ViewOf(T), out: ViewOf(T)) C.Ret {
    if (T == i64) {
        if (applyInt(op, a, b, out)) |fault| return fault.panic(t);
    } else applyFloat(T, op, a, b, out);
    return C.RetOk;
}

/// `fn binary_(op int, rows int, cols int, a..., b..., out...)`: `out = a op b`. An input is the same view as `out` or
/// does not overlap it.
fn binary(comptime T: type) fn (*cy.Thread) anyerror!C.Ret {
    return struct {
        fn run(t: *cy.Thread) anyerror!C.Ret {
            const op = try opOf(t.param(i64));
            const rows, const cols = try shapeOf(t);
            const a = try ViewOf(T).param(t, rows, cols);
            const b = try ViewOf(T).param(t, rows, cols);
            const out = try ViewOf(T).param(t, rows, cols);
            return apply(T, t, op, a, b, out);
        }
    }.run;
}

/// `fn scalar_(op int, rows int, cols int, a..., k T, left bool, out...)`: `out = a op k`, or `k op a` with `left`.
fn scalar(comptime T: type) fn (*cy.Thread) anyerror!C.Ret {
    return struct {
        fn run(t: *cy.Thread) anyerror!C.Ret {
            const op = try opOf(t.param(i64));
            const rows, const cols = try shapeOf(t);
            const a = try ViewOf(T).param(t, rows, cols);
            var num = t.param(T);
            const left = t.param(bool);
            const out = try ViewOf(T).param(t, rows, cols);
            const k = repeated(T, &num, rows, cols);
            return if (left) apply(T, t, op, k, a, out) else apply(T, t, op, a, k, out);
        }
    }.run;
}

/// A view with the number `num` in every place.
fn repeated(comptime T: type, num: *T, rows: usize, cols: usize) ViewOf(T) {
    return .{ .ptr = @ptrCast(num), .rows = rows, .cols = cols, .row_step = 0, .col_step = 0 };
}

/// `fn float_to_int_(rows int, cols int, a..., out [&]int)` and the like: the elements row by row in another type. A mask
/// gives 0 and 1.
fn convert(comptime From: type, comptime To: type) fn (*cy.Thread) anyerror!C.Ret {
    return struct {
        fn run(t: *cy.Thread) anyerror!C.Ret {
            const rows, const cols = try shapeOf(t);
            const a = try ViewOf(From).param(t, rows, cols);
            const out = t.param(cy.heap.Span).items(To);
            if (out.len != rows * cols) return error.InvalidArgument;
            for (0..rows) |r| {
                const x = a.row(r);
                for (out[r * cols ..][0..cols], 0..) |*y, c| {
                    const n = x[c * a.col_step];
                    y.* = if (@typeInfo(From) == .int)
                        (if (To == i64) n else @floatFromInt(n))
                    else if (To == i64) blk: {
                        if (std.math.isNan(n) or n < -0x1p63 or n >= 0x1p63) {
                            return t.ret_panic("The float is NaN or out of the range of `int`.");
                        }
                        break :blk @intFromFloat(n);
                    } else @floatCast(n);
                }
            }
            return C.RetOk;
        }
    }.run;
}

/// `fn take_(rows int, cols int, a..., idx [&]int, out [&]T) -> int`: copies the rows with the indexes `idx`, in that
/// order. Gives the place in `idx` of the first index that is not a row, or -1.
fn take(comptime T: type) fn (*cy.Thread) anyerror!C.Ret {
    return struct {
        fn run(t: *cy.Thread) anyerror!C.Ret {
            const ret = t.ret(i64);
            // Not `shapeOf`: the indexes are checked also for rows without a column.
            const rows = try index(t.param(i64));
            const cols = try index(t.param(i64));
            const a = try ViewOf(T).param(t, rows, cols);
            const idx = t.param(cy.heap.Span).items(i64);
            const out = t.param(cy.heap.Span).items(T);
            if (out.len != try std.math.mul(usize, idx.len, cols)) return error.InvalidArgument;
            for (idx, 0..) |i, n| {
                if (i < 0 or i >= rows) {
                    ret.* = @intCast(n);
                    return C.RetOk;
                }
                const x = a.row(@intCast(i));
                const y = out[n * cols ..][0..cols];
                if (a.col_step == 1) @memcpy(y, x[0..cols]) else for (y, 0..) |*z, c| z.* = x[c * a.col_step];
            }
            ret.* = -1;
            return C.RetOk;
        }
    }.run;
}

/// `fn reduce_int_(op int, axis int, rows int, cols int, a [&]int..., out [&]int)`: the sum, the least or the greatest
/// number of each column (axis 0) or row (axis 1), with the operations of `Reduce`. A sum overflows only when the total
/// does not fit, whatever the order of the numbers.
fn reduceInt(t: *cy.Thread) anyerror!C.Ret {
    const op = std.enums.fromInt(Reduce, t.param(i64)) orelse return error.InvalidArgument;
    const axis = t.param(i64);
    const rows = try index(t.param(i64));
    const cols = try index(t.param(i64));
    const a = try ViewOf(i64).param(t, rows, cols);
    const out = t.param(cy.heap.Span).items(i64);
    const by_col = axis == 0;
    if (out.len != if (by_col) cols else rows) return error.InvalidArgument;
    const len = if (by_col) rows else cols;
    if (len == 0) {
        if (op != .sum and out.len != 0) return error.InvalidArgument;
        @memset(out, 0);
        return C.RetOk;
    }
    const step = if (by_col) a.row_step else a.col_step;
    for (out, 0..) |*res, i| {
        const line = a.ptr + i * (if (by_col) a.col_step else a.row_step);
        switch (op) {
            .sum => {
                var total: i128 = 0;
                for (0..len) |j| total += line[j * step];
                res.* = std.math.cast(i64, total) orelse return Fault.overflow.panic(t);
            },
            .min, .max => {
                var best = line[0];
                for (1..len) |j| best = if (op == .min) @min(best, line[j * step]) else @max(best, line[j * step]);
                res.* = best;
            },
            else => return error.InvalidArgument,
        }
    }
    return C.RetOk;
}

/// `fn arg_extreme_int_(greatest bool, n int, a [&]int...) -> int`: the index of the first of the equal numbers.
fn argExtremeInt(t: *cy.Thread) anyerror!C.Ret {
    const ret = t.ret(i64);
    const greatest = t.param(bool);
    const n = try index(t.param(i64));
    const a = try ViewOf(i64).param(t, 1, n);
    if (n == 0) return error.InvalidArgument;
    var best: usize = 0;
    for (1..n) |i| {
        const x = a.ptr[i * a.col_step];
        const y = a.ptr[best * a.col_step];
        if (if (greatest) x > y else x < y) best = i;
    }
    ret.* = @intCast(best);
    return C.RetOk;
}

/// `fn cumsum_int_(n int, a [&]int..., out [&]int)`
fn cumsumInt(t: *cy.Thread) anyerror!C.Ret {
    const n = try index(t.param(i64));
    const a = try ViewOf(i64).param(t, 1, n);
    const out = t.param(cy.heap.Span).items(i64);
    if (out.len != n) return error.InvalidArgument;
    var total: i64 = 0;
    for (out, 0..) |*x, i| {
        total = std.math.add(i64, total, a.ptr[i * a.col_step]) catch return Fault.overflow.panic(t);
        x.* = total;
    }
    return C.RetOk;
}

/// `fn ramp_(out [&]float, start float, step float)`: `out[i] = start + i * step`.
fn ramp(t: *cy.Thread) anyerror!C.Ret {
    const out = t.param(cy.heap.Span).items(f64);
    const start = t.param(f64);
    const step = t.param(f64);
    for (out, 0..) |*x, i| x.* = start + @as(f64, @floatFromInt(i)) * step;
    return C.RetOk;
}

/// `fn overlaps_(rows int, cols int, a..., out...) -> bool`: whether writing `out` in order could change a number of
/// `a` before it is read. It compares the memory from the first to the last element, so two columns of one matrix
/// count as an overlap. The same view does not.
fn overlaps(comptime T: type) fn (*cy.Thread) anyerror!C.Ret {
    return struct {
        fn run(t: *cy.Thread) anyerror!C.Ret {
            const ret = t.ret(bool);
            const rows, const cols = try shapeOf(t);
            const a = try ViewOf(T).param(t, rows, cols);
            const out = try ViewOf(T).param(t, rows, cols);
            ret.* = false;
            if (rows == 0 or cols == 0) return C.RetOk;
            const same = a.ptr == out.ptr and a.row_step == out.row_step and a.col_step == out.col_step;
            if (!same) {
                const a_last = a.row(rows - 1) + (cols - 1) * a.col_step;
                const out_last = out.row(rows - 1) + (cols - 1) * out.col_step;
                ret.* = @intFromPtr(a.ptr) <= @intFromPtr(out_last) and @intFromPtr(out.ptr) <= @intFromPtr(a_last);
            }
            return C.RetOk;
        }
    }.run;
}

/// `Lanes` numbers that are `step` apart.
inline fn gather(p: [*]const f64, step: usize) V {
    var x: [Lanes]f64 = undefined;
    for (&x, 0..) |*y, i| y.* = p[i * step];
    return x;
}

/// Lists of at most this many numbers are added one after another. Longer ones are split in halves, which keeps the
/// rounding error of a sum small.
const SumBlock = 256;

/// What a sum adds for each number.
const Term = struct {
    /// NaN counts as 0.
    skip_nan: bool = false,
    /// The square of the distance from the mean.
    square_dev: bool = false,

    inline fn of(comptime self: Term, x: V, mean: f64) V {
        const m: V = @splat(mean);
        const y = if (self.square_dev) (x - m) * (x - m) else x;
        return if (self.skip_nan) @select(f64, x == x, y, @as(V, @splat(0))) else y;
    }
};

/// The length of the left part of a sum that is split. It is whole vectors.
fn half(n: usize) usize {
    return n / 2 / Lanes * Lanes;
}

fn sumLine(comptime term: Term, p: [*]const f64, n: usize, step: usize, mean: f64) f64 {
    if (n > SumBlock) {
        const h = half(n);
        return sumLine(term, p, h, step, mean) + sumLine(term, p + h * step, n - h, step, mean);
    }
    var acc: V = @splat(0);
    var i: usize = 0;
    while (i + Lanes <= n) : (i += Lanes) {
        const x: V = if (step == 1) p[i..][0..Lanes].* else gather(p + i * step, step);
        acc += term.of(x, mean);
    }
    var res = addLanes(acc);
    while (i < n) : (i += 1) res += term.of(@splat(p[i * step]), mean)[0];
    return res;
}

fn addLanes(acc: V) f64 {
    const xs: [Lanes]f64 = acc;
    var res = xs[0];
    for (xs[1..]) |x| res += x;
    return res;
}

/// The sums of the rows are added in halves too. No sum depends on the steps, so a view and its copy have the same
/// sum, and so have a column and the sum of the axis at that column.
fn sumRows(comptime term: Term, a: View, from: usize, to: usize, mean: f64) f64 {
    if (to - from == 1) return sumLine(term, a.row(from), a.cols, a.col_step, mean);
    const mid = from + (to - from) / 2;
    return sumRows(term, a, from, mid, mean) + sumRows(term, a, mid, to, mean);
}

fn isEmpty(a: View) bool {
    return a.rows == 0 or a.cols == 0;
}

/// `fn sum_(rows int, cols int, a...) -> float`
fn sum(t: *cy.Thread) anyerror!C.Ret {
    const ret = t.ret(f64);
    const rows, const cols = try shapeOf(t);
    const a = try View.param(t, rows, cols);
    ret.* = if (isEmpty(a)) 0 else sumRows(.{}, a, 0, rows, 0);
    return C.RetOk;
}

/// Adds up `Lanes` columns at once, which reads each cache line one time. Each column is added in the order of
/// `sumLine`.
fn sumColumns(p: [*]const f64, n: usize, row_step: usize, col_step: usize) V {
    if (n > SumBlock) {
        const h = half(n);
        return sumColumns(p, h, row_step, col_step) + sumColumns(p + h * row_step, n - h, row_step, col_step);
    }
    // `acc[i]` holds lane `i` of each column.
    var acc: [Lanes]V = @splat(@splat(0));
    var r: usize = 0;
    while (r + Lanes <= n) : (r += Lanes) {
        for (&acc, 0..) |*lane, i| lane.* += loadRow(p + (r + i) * row_step, col_step);
    }
    var res = acc[0];
    for (acc[1..]) |lane| res += lane;
    while (r < n) : (r += 1) res += loadRow(p + r * row_step, col_step);
    return res;
}

inline fn loadRow(p: [*]const f64, step: usize) V {
    return if (step == 1) p[0..Lanes].* else gather(p, step);
}

/// The rows or the columns of an array, one after another. An axis is 0 for the columns, 1 for the rows.
const Lines = struct {
    a: View,
    axis: i64,

    /// The number of lines.
    fn count(self: Lines) usize {
        return if (self.axis == 0) self.a.cols else self.a.rows;
    }

    /// The length of a line.
    fn len(self: Lines) usize {
        return if (self.axis == 0) self.a.rows else self.a.cols;
    }

    fn line(self: Lines, i: usize) [*]const f64 {
        return self.a.ptr + i * (if (self.axis == 0) self.a.col_step else self.a.row_step);
    }

    fn step(self: Lines) usize {
        return if (self.axis == 0) self.a.row_step else self.a.col_step;
    }
};

/// The operations of `reduce_` in the order of `Reduce` in `numeric.cy`.
const Reduce = enum(i64) { sum, mean, variance, min, max };

/// The number of elements that a reduction takes.
fn countLine(skip_nan: bool, p: [*]const f64, n: usize, step: usize) usize {
    if (!skip_nan) return n;
    var res: usize = 0;
    for (0..n) |i| res += @intFromBool(!std.math.isNan(p[i * step]));
    return res;
}

/// The least or the greatest number. A NaN gives NaN unless it is skipped. NaN when there is no number.
fn extreme(comptime greatest: bool, skip_nan: bool, p: [*]const f64, n: usize, step: usize) f64 {
    var res = std.math.nan(f64);
    var i: usize = 0;
    if (step == 1 and n >= Lanes) {
        // `@min` and `@max` give the other operand for a NaN.
        var acc: V = @splat(res);
        var has_nan: @Vector(Lanes, bool) = @splat(false);
        while (i + Lanes <= n) : (i += Lanes) {
            const x: V = p[i..][0..Lanes].*;
            has_nan = @select(bool, x != x, x != x, has_nan);
            acc = if (greatest) @max(acc, x) else @min(acc, x);
        }
        if (!skip_nan and @reduce(.Or, has_nan)) return res;
        // A lane without a number is still NaN.
        for (@as([Lanes]f64, acc)) |x| {
            if (std.math.isNan(res) or (if (greatest) x > res else x < res)) res = x;
        }
    }
    while (i < n) : (i += 1) {
        const x = p[i * step];
        if (std.math.isNan(x)) {
            if (skip_nan) continue;
            return x;
        }
        if (std.math.isNan(res) or (if (greatest) x > res else x < res)) res = x;
    }
    return res;
}

fn reduceLine(op: Reduce, ddof: f64, skip_nan: bool, p: [*]const f64, n: usize, step: usize) f64 {
    switch (op) {
        .min => return extreme(false, skip_nan, p, n, step),
        .max => return extreme(true, skip_nan, p, n, step),
        else => {},
    }
    const total = if (skip_nan) sumLine(.{ .skip_nan = true }, p, n, step, 0) else sumLine(.{}, p, n, step, 0);
    if (op == .sum) return total;
    const num: f64 = @floatFromInt(countLine(skip_nan, p, n, step));
    const mean = total / num;
    if (op == .mean) return mean;
    const squares = if (skip_nan)
        sumLine(.{ .skip_nan = true, .square_dev = true }, p, n, step, mean)
    else
        sumLine(.{ .square_dev = true }, p, n, step, mean);
    return variance(squares, num, ddof);
}

fn variance(squares: f64, num: f64, ddof: f64) f64 {
    return if (num - ddof <= 0) std.math.nan(f64) else squares / (num - ddof);
}

/// `fn reduce_axis_(op int, axis int, ddof int, skip_nan bool, rows int, cols int, a..., out [&]float)`: a number for each
/// column (axis 0) or row (axis 1).
fn reduceAxis(t: *cy.Thread) anyerror!C.Ret {
    const op = std.enums.fromInt(Reduce, t.param(i64)) orelse return error.InvalidArgument;
    const axis = t.param(i64);
    const ddof: f64 = @floatFromInt(t.param(i64));
    const skip_nan = t.param(bool);
    const rows = try index(t.param(i64));
    const cols = try index(t.param(i64));
    const a = try View.param(t, rows, cols);
    const out = t.param(cy.heap.Span).items(f64);
    const lines: Lines = .{ .a = a, .axis = axis };
    if (out.len != lines.count()) return error.InvalidArgument;
    if (isEmpty(a)) {
        @memset(out, if (op == .sum) 0 else std.math.nan(f64));
        return C.RetOk;
    }
    var i: usize = 0;
    if (axis == 0 and !skip_nan and (op == .sum or op == .mean)) {
        const num: V = @splat(if (op == .mean) @floatFromInt(rows) else 1);
        while (i + Lanes <= cols) : (i += Lanes) {
            out[i..][0..Lanes].* = sumColumns(a.ptr + i * a.col_step, rows, a.row_step, a.col_step) / num;
        }
    }
    while (i < out.len) : (i += 1) {
        out[i] = reduceLine(op, ddof, skip_nan, lines.line(i), lines.len(), lines.step());
    }
    return C.RetOk;
}

/// `fn variance_(ddof int, rows int, cols int, a...) -> float`: the variance of all numbers.
fn varianceAll(t: *cy.Thread) anyerror!C.Ret {
    const ret = t.ret(f64);
    const ddof: f64 = @floatFromInt(t.param(i64));
    const rows, const cols = try shapeOf(t);
    const a = try View.param(t, rows, cols);
    ret.* = std.math.nan(f64);
    if (isEmpty(a)) return C.RetOk;
    const num = @as(f64, @floatFromInt(rows)) * @as(f64, @floatFromInt(cols));
    const mean = sumRows(.{}, a, 0, rows, 0) / num;
    ret.* = variance(sumRows(.{ .square_dev = true }, a, 0, rows, mean), num, ddof);
    return C.RetOk;
}

/// `fn extreme_(greatest bool, rows int, cols int, a...) -> float`: NaN when one of the numbers is.
fn extremeAll(t: *cy.Thread) anyerror!C.Ret {
    const ret = t.ret(f64);
    const greatest = t.param(bool);
    const rows, const cols = try shapeOf(t);
    const a = try View.param(t, rows, cols);
    var res = std.math.nan(f64);
    if (!isEmpty(a)) {
        for (0..rows) |r| {
            const x = if (greatest)
                extreme(true, false, a.row(r), cols, a.col_step)
            else
                extreme(false, false, a.row(r), cols, a.col_step);
            if (std.math.isNan(x)) {
                res = x;
                break;
            }
            if (r == 0 or (if (greatest) x > res else x < res)) res = x;
        }
    }
    ret.* = res;
    return C.RetOk;
}

/// `fn arg_extreme_(greatest bool, n int, a...) -> int`: the index of the first such number, or of the first NaN.
fn argExtreme(t: *cy.Thread) anyerror!C.Ret {
    const ret = t.ret(i64);
    const greatest = t.param(bool);
    const n = try index(t.param(i64));
    const a = try View.param(t, 1, n);
    var best: usize = 0;
    for (0..n) |i| {
        const x = a.ptr[i * a.col_step];
        if (std.math.isNan(x)) {
            best = i;
            break;
        }
        const y = a.ptr[best * a.col_step];
        if (if (greatest) x > y else x < y) best = i;
    }
    ret.* = @intCast(best);
    return C.RetOk;
}

/// `fn cumsum_(n int, a..., out [&]float)`
fn cumsum(t: *cy.Thread) anyerror!C.Ret {
    const n = try index(t.param(i64));
    const a = try View.param(t, 1, n);
    const out = t.param(cy.heap.Span).items(f64);
    if (out.len != n) return error.InvalidArgument;
    var acc: f64 = 0;
    for (out, 0..) |*x, i| {
        acc += a.ptr[i * a.col_step];
        x.* = acc;
    }
    return C.RetOk;
}

/// `fn dot_(rows int, cols int, a..., b..., out [&]float)`: the sum of the products of each row of `a` with the row of
/// `b`. `b` is one row that repeats, with a step of 0 between rows.
fn dot(t: *cy.Thread) anyerror!C.Ret {
    // `out` has a number for each row, also when the rows are empty.
    const rows = try index(t.param(i64));
    const cols = try index(t.param(i64));
    const a = try View.param(t, rows, cols);
    const b = try View.param(t, rows, cols);
    const out = t.param(cy.heap.Span).items(f64);
    if (out.len != rows) return error.InvalidArgument;
    for (out, 0..) |*x, r| x.* = dotLine(a.row(r), a.col_step, b.row(r), b.col_step, cols);
    return C.RetOk;
}

/// Adds in halves like `sumLine`.
fn dotLine(p: [*]const f64, p_step: usize, q: [*]const f64, q_step: usize, n: usize) f64 {
    if (n > SumBlock) {
        const h = half(n);
        return dotLine(p, p_step, q, q_step, h) + dotLine(p + h * p_step, p_step, q + h * q_step, q_step, n - h);
    }
    var acc: V = @splat(0);
    var i: usize = 0;
    while (i + Lanes <= n) : (i += Lanes) {
        const x: V = if (p_step == 1) p[i..][0..Lanes].* else gather(p + i * p_step, p_step);
        const y: V = if (q_step == 1) q[i..][0..Lanes].* else gather(q + i * q_step, q_step);
        acc += x * y;
    }
    var res = addLanes(acc);
    while (i < n) : (i += 1) res += p[i * p_step] * q[i * q_step];
    return res;
}

/// The blocks of `matmul`: `TileRows` x `Lanes` numbers of the result stay in registers, and the parts of `a` and `b`
/// that they need are copied side by side to stay in the cache. `numeric.cy` has the same values for the size of `tmp`.
const TileRows = 4;
const BlockInner = 256;
const BlockRows = 96;
const BlockCols = 512;

/// The multiplications that count as one checkpoint of the fuel. They take about as long as a small loop body.
const MulsPerFuel = 128;

/// `fn matmul_(rows int, inner int, cols int, a..., b..., tmp [&]float, out [&]float) -> bool`: the matrix product.
/// `out` has its numbers side by side and overlaps nothing. Returns `false` without a result when the host asked the VM
/// to stop or the fuel ran out. The caller loops, so that its checkpoint stops the VM.
fn matmul(t: *cy.Thread) anyerror!C.Ret {
    const ret = t.ret(bool);
    const rows = try index(t.param(i64));
    const inner = try index(t.param(i64));
    const cols = try index(t.param(i64));
    const a = try View.param(t, rows, inner);
    const b = try View.param(t, inner, cols);
    const tmp = t.param(cy.heap.Span).items(f64);
    const out = t.param(cy.heap.Span).items(f64);
    if (out.len != try std.math.mul(usize, rows, cols)) return error.InvalidArgument;
    @memset(out, 0);
    ret.* = true;
    if (out.len == 0 or inner == 0) return C.RetOk;
    const b_len = @min(inner, BlockInner) * std.mem.alignForward(usize, @min(cols, BlockCols), Lanes);
    const a_len = @min(inner, BlockInner) * std.mem.alignForward(usize, @min(rows, BlockRows), TileRows);
    if (tmp.len < a_len + b_len) return error.InvalidArgument;
    const pack_b = tmp[0..b_len];
    const pack_a = tmp[b_len..][0..a_len];

    var c: usize = 0;
    while (c < cols) : (c += BlockCols) {
        const nc = @min(cols - c, BlockCols);
        var k: usize = 0;
        while (k < inner) : (k += BlockInner) {
            const nk = @min(inner - k, BlockInner);
            pack(Lanes, pack_b, b.ptr + k * b.row_step + c * b.col_step, nc, b.col_step, nk, b.row_step);
            var r: usize = 0;
            while (r < rows) : (r += BlockRows) {
                const nr = @min(rows - r, BlockRows);
                // `@min` gives a narrow type, in which the product does not fit.
                t.c.fuel -= @intCast(@as(usize, nr) * nk * nc / MulsPerFuel);
                if (t.c.fuel < 0 or @atomicLoad(u8, t.c.interrupt, .acquire) != 0) {
                    ret.* = false;
                    return C.RetOk;
                }
                pack(TileRows, pack_a, a.ptr + r * a.row_step + k * a.col_step, nr, a.row_step, nk, a.col_step);
                multiplyBlock(pack_a, pack_b, nr, nk, nc, out.ptr + r * cols + c, cols);
            }
        }
    }
    return C.RetOk;
}

/// Copies `n` lines of `depth` numbers in groups of `width` lines. The numbers of a group at the same depth lie side by
/// side. The last group is filled up with zeros.
fn pack(comptime width: usize, dst: []f64, src: [*]const f64, n: usize, line_step: usize, depth: usize, step: usize) void {
    var at: usize = 0;
    var i: usize = 0;
    while (i < n) : (i += width) {
        const num = @min(n - i, width);
        for (0..depth) |k| {
            const from = src + i * line_step + k * step;
            const to = dst[at..][0..width];
            for (0..num) |j| to[j] = from[j * line_step];
            for (num..width) |j| to[j] = 0;
            at += width;
        }
    }
}

/// Adds the product of two packed blocks to the numbers at `out`.
fn multiplyBlock(a: []const f64, b: []const f64, rows: usize, depth: usize, cols: usize, out: [*]f64, out_step: usize) void {
    var c: usize = 0;
    while (c < cols) : (c += Lanes) {
        const right = b[c * depth ..][0 .. depth * Lanes];
        var r: usize = 0;
        while (r < rows) : (r += TileRows) {
            const tile = multiplyTile(a[r * depth ..][0 .. depth * TileRows], right, depth);
            for (0..@min(rows - r, TileRows)) |i| {
                const to = out + (r + i) * out_step + c;
                if (cols - c >= Lanes) {
                    to[0..Lanes].* = @as(V, to[0..Lanes].*) + tile[i];
                } else {
                    const xs: [Lanes]f64 = tile[i];
                    for (0..cols - c) |j| to[j] += xs[j];
                }
            }
        }
    }
}

/// Multiplies and adds in two steps on every target, so that the last digits are the same everywhere.
inline fn multiplyTile(a: []const f64, b: []const f64, depth: usize) [TileRows]V {
    var acc: [TileRows]V = @splat(@splat(0));
    for (0..depth) |k| {
        const y: V = b[k * Lanes ..][0..Lanes].*;
        inline for (0..TileRows) |i| acc[i] += @as(V, @splat(a[k * TileRows + i])) * y;
    }
    return acc;
}

fn orderOf(x: f64, edge: f64) std.math.Order {
    return std.math.order(x, edge);
}

/// `fn histogram_(xs [&]float, edges [&]float, counts [&]int)`: `edges` is sorted, and holds every number between its ends.
fn histogram(t: *cy.Thread) anyerror!C.Ret {
    const xs = t.param(cy.heap.Span).items(f64);
    const edges = t.param(cy.heap.Span).items(f64);
    const counts = t.param(cy.heap.Span).items(i64);
    if (counts.len == 0 or edges.len != counts.len + 1) return error.InvalidArgument;
    const lo = edges[0];
    const width = edges[counts.len] - lo;
    const num: f64 = @floatFromInt(counts.len);
    for (xs) |x| {
        const at = (x - lo) / width * num;
        var bin: usize = if (at >= 0 and at < num) @intFromFloat(at) else counts.len - 1;
        // The edges that the caller sees decide. The division can miss by rounding, and by more than one bin when the
        // range is so narrow that some edges are equal.
        if ((bin > 0 and x < edges[bin]) or (bin + 1 < counts.len and x >= edges[bin + 1])) {
            bin = std.sort.upperBound(f64, edges[1..counts.len], x, orderOf);
        }
        counts[bin] += 1;
    }
    return C.RetOk;
}

/// The order of `sorted` and `argsort`: NaN is after every number.
fn before(_: void, a: anytype, b: @TypeOf(a)) bool {
    if (@TypeOf(a) != i64 and std.math.isNan(b)) return !std.math.isNan(a);
    return a < b;
}

/// `fn sort_(xs [&]float)`
fn sort(comptime T: type) fn (*cy.Thread) anyerror!C.Ret {
    return struct {
        fn run(t: *cy.Thread) anyerror!C.Ret {
            std.sort.pdq(T, t.param(cy.heap.Span).items(T), {}, beforeOf(T));
            return C.RetOk;
        }
    }.run;
}

fn beforeOf(comptime T: type) fn (void, T, T) bool {
    return struct {
        fn less(_: void, a: T, b: T) bool {
            return before({}, a, b);
        }
    }.less;
}

/// `fn argsort_(xs [&]float, out [&]int)`: the indexes of equal numbers stay in order.
fn argsort(comptime T: type) fn (*cy.Thread) anyerror!C.Ret {
    return struct {
        fn run(t: *cy.Thread) anyerror!C.Ret {
            const xs = t.param(cy.heap.Span).items(T);
            const out = t.param(cy.heap.Span).items(i64);
            if (out.len != xs.len) return error.InvalidArgument;
            for (out, 0..) |*x, i| x.* = @intCast(i);
            const S = struct {
                fn less(nums: []const T, a: i64, b: i64) bool {
                    const x = nums[@intCast(a)];
                    const y = nums[@intCast(b)];
                    // The index decides between equal numbers, which makes the order stable.
                    return if (before({}, x, y)) true else if (before({}, y, x)) false else a < b;
                }
            };
            std.sort.pdq(i64, out, @as([]const T, xs), S.less);
            return C.RetOk;
        }
    }.run;
}

/// Moves the number that is at index `k` in sorted order there, with no greater number before it and no smaller one after
/// it. It takes time in proportion to the length. `xs` has no NaN.
fn placeNth(xs: []f64, k: usize) void {
    var part = xs;
    var at = k;
    // An unlucky input stops making progress, and sorting what is left bounds the time.
    var rounds: usize = 2 * @as(usize, std.math.log2_int(usize, xs.len)) + 1;
    while (part.len > 32 and rounds > 0) : (rounds -= 1) {
        // The median of nine numbers across the part. The partition below leaves the greater numbers of a sorted input in
        // reverse with one out of place, so the first, middle and last alone would be a bad choice.
        var picks: [9]f64 = undefined;
        for (&picks, 0..) |*x, j| x.* = part[(part.len - 1) / 10 * (j + 1)];
        std.sort.insertion(f64, &picks, {}, beforeOf(f64));
        const pivot = picks[4];
        // Smaller than the pivot, equal to it, not looked at, greater.
        var lt: usize = 0;
        var i: usize = 0;
        var gt: usize = part.len;
        while (i < gt) {
            const x = part[i];
            if (x < pivot) {
                part[i] = part[lt];
                part[lt] = x;
                lt += 1;
                i += 1;
            } else if (x > pivot) {
                gt -= 1;
                part[i] = part[gt];
                part[gt] = x;
            } else i += 1;
        }
        if (at < lt) {
            part = part[0..lt];
        } else if (at >= gt) {
            part = part[gt..];
            at -= gt;
        } else return;
    }
    std.sort.pdq(f64, part, {}, beforeOf(f64));
}

/// `fn quantile_(p float, axis int, skip_nan bool, rows int, cols int, a..., tmp [&]float, out [&]float)`: the value at
/// the share `p` of each sorted line, between the two numbers around it. `tmp` holds one line.
fn quantile(t: *cy.Thread) anyerror!C.Ret {
    const p = t.param(f64);
    const axis = t.param(i64);
    const skip_nan = t.param(bool);
    const rows = try index(t.param(i64));
    const cols = try index(t.param(i64));
    const a = try View.param(t, rows, cols);
    const tmp = t.param(cy.heap.Span).items(f64);
    const out = t.param(cy.heap.Span).items(f64);
    const lines: Lines = .{ .a = a, .axis = axis };
    if (!(p >= 0 and p <= 1) or out.len != lines.count() or tmp.len < lines.len()) return error.InvalidArgument;
    if (isEmpty(a)) {
        @memset(out, std.math.nan(f64));
        return C.RetOk;
    }
    for (out, 0..) |*res, i| {
        const line = lines.line(i);
        var n: usize = 0;
        var has_nan = false;
        for (0..lines.len()) |j| {
            const x = line[j * lines.step()];
            if (std.math.isNan(x)) {
                has_nan = true;
                continue;
            }
            tmp[n] = x;
            n += 1;
        }
        if (n == 0 or (has_nan and !skip_nan)) {
            res.* = std.math.nan(f64);
            continue;
        }
        const at = p * @as(f64, @floatFromInt(n - 1));
        const low: usize = @min(@as(usize, @intFromFloat(at)), n - 1);
        placeNth(tmp[0..n], low);
        const share = at - @floor(at);
        res.* = tmp[low];
        if (share == 0 or low + 1 == n) continue;
        // The next number in order is the least one after it.
        const next = std.mem.min(f64, tmp[low + 1 .. n]);
        if (next == tmp[low]) continue;
        const diff = next - tmp[low];
        // The difference of two finite numbers can be too large for a float.
        res.* = if (std.math.isFinite(diff)) tmp[low] + share * diff else tmp[low] * (1 - share) + next * share;
    }
    return C.RetOk;
}

/// The comparisons in the order of `Cmp` in `numeric.cy`.
const Cmp = enum(i64) { lt, le, gt, ge, eq, ne };

inline fn holds(comptime op: Cmp, a: anytype, b: @TypeOf(a)) if (@typeInfo(@TypeOf(a)) == .vector) @Vector(Lanes, bool) else bool {
    return switch (op) {
        .lt => a < b,
        .le => a <= b,
        .gt => a > b,
        .ge => a >= b,
        .eq => a == b,
        .ne => a != b,
    };
}

fn compareWith(comptime T: type, op: Cmp, a: ViewOf(T), b: ViewOf(T), out: Mask) void {
    switch (op) {
        inline else => |o| for (0..out.rows) |r| {
            const x = a.row(r);
            const y = b.row(r);
            const z = out.row(r);
            var c: usize = 0;
            if (a.col_step == 1 and b.col_step <= 1 and out.col_step == 1) {
                while (c + Lanes <= out.cols) : (c += Lanes) {
                    const j = if (b.col_step == 0) load(T, y, true) else load(T, y + c, false);
                    z[c..][0..Lanes].* = @as(@Vector(Lanes, u8), @intFromBool(holds(o, load(T, x + c, false), j)));
                }
            }
            while (c < out.cols) : (c += 1) {
                z[c * out.col_step] = @intFromBool(holds(o, x[c * a.col_step], y[c * b.col_step]));
            }
        },
    }
}

/// `fn compare_(op int, rows int, cols int, a..., b..., out mask...)`
fn compare(comptime T: type) fn (*cy.Thread) anyerror!C.Ret {
    return struct {
        fn run(t: *cy.Thread) anyerror!C.Ret {
            const op = std.enums.fromInt(Cmp, t.param(i64)) orelse return error.InvalidArgument;
            const rows, const cols = try shapeOf(t);
            const a = try ViewOf(T).param(t, rows, cols);
            const b = try ViewOf(T).param(t, rows, cols);
            compareWith(T, op, a, b, try Mask.param(t, rows, cols));
            return C.RetOk;
        }
    }.run;
}

/// `fn compare_scalar_(op int, rows int, cols int, a..., k float, out mask...)`
fn compareScalar(comptime T: type) fn (*cy.Thread) anyerror!C.Ret {
    return struct {
        fn run(t: *cy.Thread) anyerror!C.Ret {
            const op = std.enums.fromInt(Cmp, t.param(i64)) orelse return error.InvalidArgument;
            const rows, const cols = try shapeOf(t);
            const a = try ViewOf(T).param(t, rows, cols);
            var num = t.param(T);
            const k = repeated(T, &num, rows, cols);
            compareWith(T, op, a, k, try Mask.param(t, rows, cols));
            return C.RetOk;
        }
    }.run;
}

/// The operations of two masks in the order of `Logic` in `numeric.cy`. `second` gives the right operand, for copies.
const Logic = enum(i64) { both, either, same, differ, second };

/// `fn logic_(op int, rows int, cols int, a mask..., b mask..., out mask...)`
fn logic(t: *cy.Thread) anyerror!C.Ret {
    const op = std.enums.fromInt(Logic, t.param(i64)) orelse return error.InvalidArgument;
    const rows, const cols = try shapeOf(t);
    const a = try Mask.param(t, rows, cols);
    const b = try Mask.param(t, rows, cols);
    const out = try Mask.param(t, rows, cols);
    switch (op) {
        inline else => |o| for (0..rows) |r| {
            for (0..cols) |c| {
                const x = a.row(r)[c * a.col_step];
                const y = b.row(r)[c * b.col_step];
                out.row(r)[c * out.col_step] = switch (o) {
                    .both => x & y,
                    .either => x | y,
                    .same => @intFromBool(x == y),
                    .differ => x ^ y,
                    .second => y,
                };
            }
        },
    }
    return C.RetOk;
}

/// `fn count_(rows int, cols int, mask...) -> int`: how many elements are true.
fn countTrue(t: *cy.Thread) anyerror!C.Ret {
    const ret = t.ret(i64);
    const rows, const cols = try shapeOf(t);
    const a = try Mask.param(t, rows, cols);
    var res: i64 = 0;
    for (0..rows) |r| {
        for (0..cols) |c| res += a.row(r)[c * a.col_step];
    }
    ret.* = res;
    return C.RetOk;
}

/// `fn select_(rows int, cols int, mask..., a..., out [&]float)`: the numbers where the mask is true, row by row. `out`
/// has room for exactly these.
fn select(comptime T: type) fn (*cy.Thread) anyerror!C.Ret {
    return struct {
        fn run(t: *cy.Thread) anyerror!C.Ret {
            const rows, const cols = try shapeOf(t);
            const mask = try Mask.param(t, rows, cols);
            const a = try ViewOf(T).param(t, rows, cols);
            const out = t.param(cy.heap.Span).items(T);
            var n: usize = 0;
            for (0..rows) |r| {
                for (0..cols) |c| {
                    if (mask.row(r)[c * mask.col_step] == 0) continue;
                    if (n == out.len) return error.OutOfBounds;
                    out[n] = a.row(r)[c * a.col_step];
                    n += 1;
                }
            }
            if (n != out.len) return error.InvalidArgument;
            return C.RetOk;
        }
    }.run;
}

/// `fn where_(rows int, cols int, mask..., a..., b..., out...)`: `a` where the mask is true, else `b`.
fn where(comptime T: type) fn (*cy.Thread) anyerror!C.Ret {
    return struct {
        fn run(t: *cy.Thread) anyerror!C.Ret {
            const rows, const cols = try shapeOf(t);
            const mask = try Mask.param(t, rows, cols);
            const a = try ViewOf(T).param(t, rows, cols);
            const b = try ViewOf(T).param(t, rows, cols);
            const out = try ViewOf(T).param(t, rows, cols);
            for (0..rows) |r| {
                const m = mask.row(r);
                const x = a.row(r);
                const y = b.row(r);
                const z = out.row(r);
                var c: usize = 0;
                if (mask.col_step == 1 and a.col_step <= 1 and b.col_step <= 1 and out.col_step == 1) {
                    while (c + Lanes <= cols) : (c += Lanes) {
                        const yes = @as(@Vector(Lanes, u8), m[c..][0..Lanes].*) != @as(@Vector(Lanes, u8), @splat(0));
                        const i = if (a.col_step == 0) load(T, x, true) else load(T, x + c, false);
                        const j = if (b.col_step == 0) load(T, y, true) else load(T, y + c, false);
                        z[c..][0..Lanes].* = @select(T, yes, i, j);
                    }
                }
                while (c < cols) : (c += 1) {
                    z[c * out.col_step] = if (m[c * mask.col_step] != 0) x[c * a.col_step] else y[c * b.col_step];
                }
            }
            return C.RetOk;
        }
    }.run;
}

/// The functions of one number in the order of `Unary` in `numeric.cy`.
const Unary = enum(i64) { sqrt, exp, ln, abs, round, floor, ceil };

/// `fn unary_(op int, rows int, cols int, a..., out...)`
fn unary(t: *cy.Thread) anyerror!C.Ret {
    const op = std.enums.fromInt(Unary, t.param(i64)) orelse return error.InvalidArgument;
    const rows, const cols = try shapeOf(t);
    const a = try View.param(t, rows, cols);
    const out = try View.param(t, rows, cols);
    switch (op) {
        inline else => |o| for (0..rows) |r| {
            const x = a.row(r);
            const y = out.row(r);
            for (0..cols) |c| {
                const n = x[c * a.col_step];
                y[c * out.col_step] = switch (o) {
                    .sqrt => @sqrt(n),
                    .exp => @exp(n),
                    .ln => @log(n),
                    .abs => @abs(n),
                    .round => @round(n),
                    .floor => @floor(n),
                    .ceil => @ceil(n),
                };
            }
        },
    }
    return C.RetOk;
}

/// A dimension longer than `MaxShown` is printed as its first and last `EdgeShown`.
const MaxShown = 20;
const EdgeShown = 5;

/// The indexes of a dimension that are printed. A gap is `null`.
fn shown(buf: *[MaxShown]?usize, n: usize) []?usize {
    if (n <= MaxShown) {
        for (0..n) |i| buf[i] = i;
        return buf[0..n];
    }
    for (0..EdgeShown) |i| {
        buf[i] = i;
        buf[EdgeShown + 1 + i] = n - EdgeShown + i;
    }
    buf[EdgeShown] = null;
    return buf[0 .. 2 * EdgeShown + 1];
}

/// A float with 6 significant digits, such as `-1.23457e-308`, or all digits of an `int`.
const Cell = struct {
    buf: [20]u8 = undefined,
    len: usize,
};

/// `fn text_(rows int, cols int, a...) -> str` and `text_mask_`: a line for each row, with the numbers of a column aligned to the right.
fn text(comptime T: type) fn (*cy.Thread) anyerror!C.Ret {
    return struct {
        fn run(t: *cy.Thread) anyerror!C.Ret {
            const ret = t.ret(cy.heap.Str);
            const n_rows = try index(t.param(i64));
            const n_cols = try index(t.param(i64));
            const a = try ViewOf(T).param(t, n_rows, n_cols);

            var row_buf: [MaxShown]?usize = undefined;
            var col_buf: [MaxShown]?usize = undefined;
            const rows = shown(&row_buf, n_rows);
            const cols = shown(&col_buf, n_cols);
            var cells: [MaxShown][MaxShown]Cell = undefined;
            var widths: [MaxShown]usize = @splat(0);
            for (rows, 0..) |opt_r, i| {
                const r = opt_r orelse continue;
                for (cols, 0..) |opt_c, j| {
                    var float_buf: cy.core.FloatBuf = undefined;
                    var int_buf: [20]u8 = undefined;
                    const s = if (opt_c) |c| blk: {
                        const x = a.row(r)[c * a.col_step];
                        if (T == u8) break :blk if (x != 0) "true" else "false";
                        if (T == i64) break :blk std.fmt.bufPrint(&int_buf, "{d}", .{x}) catch unreachable;
                        break :blk cy.core.renderDigits(&float_buf, x, 6);
                    } else "...";
                    cells[i][j].len = s.len;
                    @memcpy(cells[i][j].buf[0..s.len], s);
                    widths[j] = @max(widths[j], s.len);
                }
            }

            // A number, the padding before it and two spaces take at most the size of a cell and 2.
            var out: [MaxShown * (MaxShown * (@sizeOf(@FieldType(Cell, "buf")) + 2) + 3)]u8 = undefined;
            var w: std.Io.Writer = .fixed(&out);
            for (rows, 0..) |opt_r, i| {
                if (i != 0) try w.writeByte('\n');
                if (opt_r == null) {
                    try w.writeAll("...");
                    continue;
                }
                try w.writeByte('[');
                for (cells[i][0..cols.len], 0..) |*cell, j| {
                    if (j != 0) try w.writeAll("  ");
                    try w.splatByteAll(' ', widths[j] - cell.len);
                    try w.writeAll(cell.buf[0..cell.len]);
                }
                try w.writeByte(']');
            }
            ret.* = try t.heap.init_astr(w.buffered());
            return C.RetOk;
        }
    }.run;
}
