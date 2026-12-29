//! Kernels of the `nd` module. An array comes as its buffer and a layout: the offset of the first element and the
//! steps between rows and between columns, in elements. A vector is one row. Every kernel checks that the layout stays
//! inside the buffer before it touches an element, so a mistake in `nd.cy` cannot read or write outside of it.
//!
//! The kernels take time in proportion to the elements that the script allocated, so they do not look at the interrupt
//! request of the VM.

const std = @import("std");
const cy = @import("../cyber.zig");
const C = @import("../capi.zig");

pub const Src = @embedFile("nd.cy");

pub fn bind(_: *C.VM, mod: *C.Sym) callconv(.c) C.Bytes {
    cy.core.markBuiltinModule(mod);
    for (funcs) |e| {
        C.mod_add_func(mod, e.@"0", e.@"1");
    }
    return C.to_bytes(Src);
}

comptime {
    @export(&bind, .{ .name = "cl_mod_bind_nd", .linkage = .strong });
}

const zErrFunc = cy.core.zErrFunc;

const funcs = [_]struct { []const u8, C.BindFunc }{
    .{ "binary_", zErrFunc(binary) },
    .{ "scalar_", zErrFunc(scalar) },
    .{ "ramp_", zErrFunc(ramp) },
    .{ "overlaps_", zErrFunc(overlaps) },
    .{ "sum_", zErrFunc(sum) },
    .{ "sum_axis_", zErrFunc(sumAxis) },
    .{ "text_", zErrFunc(text) },
};

/// The width of the vectors. It is the same on every target, so that a sum has the same last digit everywhere.
const Lanes = 8;
const V = @Vector(Lanes, f64);

/// An array of `rows` x `cols` numbers.
const View = struct {
    ptr: [*]f64,
    rows: usize,
    cols: usize,
    row_step: usize,
    col_step: usize,

    /// Reads the buffer, the offset and the two steps from the parameters.
    fn param(t: *cy.Thread, rows: usize, cols: usize) !View {
        const buf = t.param(cy.heap.Span).items(f64);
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

    fn row(self: View, r: usize) [*]f64 {
        return self.ptr + r * self.row_step;
    }
};

fn index(n: i64) !usize {
    return std.math.cast(usize, n) orelse error.InvalidArgument;
}

/// The operations in the order of `Op` in `nd.cy`.
const Op = enum(i64) { add, sub, mul, div, pow, second };

fn opOf(n: i64) !Op {
    return std.enums.fromInt(Op, n) orelse error.InvalidArgument;
}

inline fn eval(comptime op: Op, comptime T: type, a: T, b: T) T {
    return switch (op) {
        .add => a + b,
        .sub => a - b,
        .mul => a * b,
        .div => a / b,
        .pow => if (T == f64) std.math.pow(f64, a, b) else blk: {
            const x: [Lanes]f64 = a;
            const y: [Lanes]f64 = b;
            var res: [Lanes]f64 = undefined;
            for (&res, x, y) |*z, i, j| z.* = std.math.pow(f64, i, j);
            break :blk res;
        },
        .second => b,
    };
}

inline fn load(p: [*]const f64, comptime repeat: bool) V {
    return if (repeat) @splat(p[0]) else p[0..Lanes].*;
}

/// A row whose numbers lie side by side in `out`, and in `a` and `b` unless one number repeats.
fn denseRow(
    comptime op: Op,
    comptime rep_a: bool,
    comptime rep_b: bool,
    n: usize,
    a: [*]const f64,
    b: [*]const f64,
    out: [*]f64,
) void {
    var i: usize = 0;
    while (i + Lanes <= n) : (i += Lanes) {
        const x = load(if (rep_a) a else a + i, rep_a);
        const y = load(if (rep_b) b else b + i, rep_b);
        out[i..][0..Lanes].* = eval(op, V, x, y);
    }
    while (i < n) : (i += 1) {
        out[i] = eval(op, f64, a[if (rep_a) 0 else i], b[if (rep_b) 0 else i]);
    }
}

fn apply(op: Op, a: View, b: View, out: View) void {
    switch (op) {
        inline else => |o| {
            for (0..out.rows) |r| {
                const x = a.row(r);
                const y = b.row(r);
                const z = out.row(r);
                if (out.col_step == 1 and a.col_step == 1 and b.col_step == 1) {
                    denseRow(o, false, false, out.cols, x, y, z);
                } else if (out.col_step == 1 and a.col_step == 1 and b.col_step == 0) {
                    denseRow(o, false, true, out.cols, x, y, z);
                } else if (out.col_step == 1 and a.col_step == 0 and b.col_step == 1) {
                    denseRow(o, true, false, out.cols, x, y, z);
                } else {
                    for (0..out.cols) |c| {
                        z[c * out.col_step] = eval(o, f64, x[c * a.col_step], y[c * b.col_step]);
                    }
                }
            }
        },
    }
}

/// `fn binary_(op int, rows int, cols int, a..., b..., out...)`: `out = a op b`. An input is the same view as `out` or
/// does not overlap it.
fn binary(t: *cy.Thread) anyerror!C.Ret {
    const op = try opOf(t.param(i64));
    const rows = try index(t.param(i64));
    const cols = try index(t.param(i64));
    const a = try View.param(t, rows, cols);
    const b = try View.param(t, rows, cols);
    const out = try View.param(t, rows, cols);
    apply(op, a, b, out);
    return C.RetOk;
}

/// `fn scalar_(op int, rows int, cols int, a..., k float, left bool, out...)`: `out = a op k`, or `k op a` with `left`.
fn scalar(t: *cy.Thread) anyerror!C.Ret {
    const op = try opOf(t.param(i64));
    const rows = try index(t.param(i64));
    const cols = try index(t.param(i64));
    const a = try View.param(t, rows, cols);
    var num = t.param(f64);
    const left = t.param(bool);
    const out = try View.param(t, rows, cols);
    const k: View = .{ .ptr = @ptrCast(&num), .rows = rows, .cols = cols, .row_step = 0, .col_step = 0 };
    if (left) apply(op, k, a, out) else apply(op, a, k, out);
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
fn overlaps(t: *cy.Thread) anyerror!C.Ret {
    const ret = t.ret(bool);
    const rows = try index(t.param(i64));
    const cols = try index(t.param(i64));
    const a = try View.param(t, rows, cols);
    const out = try View.param(t, rows, cols);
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

/// `Lanes` numbers that are `step` apart.
inline fn gather(p: [*]const f64, step: usize) V {
    var x: [Lanes]f64 = undefined;
    for (&x, 0..) |*y, i| y.* = p[i * step];
    return x;
}

/// Lists of at most this many numbers are added one after another. Longer ones are split in halves, which keeps the
/// rounding error of a sum small.
const SumBlock = 256;

fn sumRow(p: [*]const f64, n: usize, step: usize) f64 {
    if (n > SumBlock) {
        // The left half is whole vectors.
        const half = n / 2 / Lanes * Lanes;
        return sumRow(p, half, step) + sumRow(p + half * step, n - half, step);
    }
    var acc: V = @splat(0);
    var i: usize = 0;
    while (i + Lanes <= n) : (i += Lanes) {
        if (step == 1) {
            acc += p[i..][0..Lanes].*;
        } else {
            acc += gather(p + i * step, step);
        }
    }
    var res = @reduce(.Add, acc);
    while (i < n) : (i += 1) res += p[i * step];
    return res;
}

/// The sums of the rows are added in halves too. The result does not depend on the steps, so a view and its copy have
/// the same sum.
fn sumRows(a: View, from: usize, to: usize) f64 {
    if (to - from == 1) return sumRow(a.row(from), a.cols, a.col_step);
    const mid = from + (to - from) / 2;
    return sumRows(a, from, mid) + sumRows(a, mid, to);
}

/// `fn sum_(rows int, cols int, a...) -> float`
fn sum(t: *cy.Thread) anyerror!C.Ret {
    const ret = t.ret(f64);
    const rows = try index(t.param(i64));
    const cols = try index(t.param(i64));
    const a = try View.param(t, rows, cols);
    ret.* = if (rows == 0 or cols == 0) 0 else sumRows(a, 0, rows);
    return C.RetOk;
}

/// Adds up `Lanes` columns at once, which reads each cache line one time.
fn sumColumns(p: [*]const f64, n: usize, row_step: usize, col_step: usize) V {
    if (n > SumBlock) {
        const half = n / 2;
        return sumColumns(p, half, row_step, col_step) + sumColumns(p + half * row_step, n - half, row_step, col_step);
    }
    var acc: V = @splat(0);
    for (0..n) |r| {
        const row = p + r * row_step;
        if (col_step == 1) {
            acc += row[0..Lanes].*;
        } else {
            acc += gather(row, col_step);
        }
    }
    return acc;
}

fn sumColumn(p: [*]const f64, n: usize, row_step: usize) f64 {
    if (n > SumBlock) {
        const half = n / 2;
        return sumColumn(p, half, row_step) + sumColumn(p + half * row_step, n - half, row_step);
    }
    var acc: f64 = 0;
    for (0..n) |r| acc += p[r * row_step];
    return acc;
}

/// `fn sum_axis_(axis int, rows int, cols int, a..., out [&]float)`: the sum of each column (axis 0) or row (axis 1).
fn sumAxis(t: *cy.Thread) anyerror!C.Ret {
    const axis = t.param(i64);
    const rows = try index(t.param(i64));
    const cols = try index(t.param(i64));
    const a = try View.param(t, rows, cols);
    const out = t.param(cy.heap.Span).items(f64);
    if (out.len != if (axis == 0) cols else rows) return error.InvalidArgument;
    if (rows == 0 or cols == 0) {
        @memset(out, 0);
        return C.RetOk;
    }
    if (axis != 0) {
        for (out, 0..) |*x, r| x.* = sumRow(a.row(r), cols, a.col_step);
        return C.RetOk;
    }
    var c: usize = 0;
    while (c + Lanes <= cols) : (c += Lanes) {
        out[c..][0..Lanes].* = sumColumns(a.ptr + c * a.col_step, rows, a.row_step, a.col_step);
    }
    while (c < cols) : (c += 1) out[c] = sumColumn(a.ptr + c * a.col_step, rows, a.row_step);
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

/// A number with 6 significant digits, such as `-1.23457e-308`.
const Cell = struct {
    buf: [16]u8 = undefined,
    len: usize,
};

/// `fn text_(rows int, cols int, a...) -> str`: a line for each row, with the numbers of a column aligned to the right.
fn text(t: *cy.Thread) anyerror!C.Ret {
    const ret = t.ret(cy.heap.Str);
    const n_rows = try index(t.param(i64));
    const n_cols = try index(t.param(i64));
    const a = try View.param(t, n_rows, n_cols);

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
            const s = if (opt_c) |c| cy.core.renderDigits(&float_buf, a.row(r)[c * a.col_step], 6) else "...";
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
