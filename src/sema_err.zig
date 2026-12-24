//! Error set types (`type E error:`, `A || B`, `E!T`).
//!
//! An error set is static information only: its values are `error` values and `E!T` has the layout of `!T`. This
//! file holds the checks and the implicit conversions that the set adds. See `docs/decisions/project_error_sets.md`.

const std = @import("std");
const cy = @import("cyber.zig");
const ast = cy.ast;
const sema = cy.sema;
const bt = cy.types.BuiltinTypes;
const v = cy.fmt.v;
const ErrorSet = cy.types.ErrorSet;

pub const errSetOf = cy.types.errSetOf;
pub const resultErrSet = cy.types.resultErrSet;
pub const isErrorValueType = cy.types.isErrorValueType;

/// The most names that a message lists. For a larger set the message gives the count, after the closest name
/// (`closestName`).
const max_listed = 8;

/// Writes the names of `set` in alphabetical order, or their count for a large set.
fn writeNames(c: *cy.Chunk, w: *std.Io.Writer, set: *const ErrorSet) !void {
    if (set.names.len > max_listed) {
        try w.print("It has {} names.", .{set.names.len});
        return;
    }
    var buf: [max_listed][]const u8 = undefined;
    for (set.names, 0..) |id, i| buf[i] = c.sema.symbols.items[id];
    const names = buf[0..set.names.len];
    std.mem.sort([]const u8, names, {}, lessThanStr);
    try w.writeAll(if (names.len == 1) "Its name is " else "Its names are ");
    for (names, 0..) |name, i| {
        if (i > 0) try w.writeAll(if (i == names.len - 1) " and " else ", ");
        try w.print("`{s}`", .{name});
    }
    try w.writeByte('.');
}

fn lessThanStr(_: void, a: []const u8, b: []const u8) bool {
    return std.mem.lessThan(u8, a, b);
}

/// The name of `set` closest to `name`, a likely typo of it.
fn closestName(c: *cy.Chunk, set: *const ErrorSet, name: []const u8) ?[]const u8 {
    var best: ?[]const u8 = null;
    var best_dist: usize = std.math.maxInt(usize);
    const limit = @max(@as(usize, 2), name.len / 3);
    for (set.names) |id| {
        const cand = c.sema.symbols.items[id];
        if (cy.sema_hint.editDistance(name, cand, limit)) |dist| {
            // A one-letter name is not a typo of another one-letter name.
            if (dist * 2 >= @max(name.len, cand.len)) continue;
            if (dist < best_dist) {
                best = cand;
                best_dist = dist;
            }
        }
    }
    return best;
}

/// Reports that `error.<name>` is not in the error set `set_t`. `what` says where the name was written. A name
/// written as `.X` is reported as `.X`. When a name of the set is close, the report carries the edit that writes it.
pub fn reportNotInSet(c: *cy.Chunk, set_t: *cy.Type, name: []const u8, what: []const u8, node: *ast.Node) anyerror {
    const set = errSetOf(set_t).?;
    const set_name = try c.sema.allocTypeName(set_t);
    defer c.alloc.free(set_name);
    const prefix: []const u8 = if (node.type() == .dot_lit) "." else "error.";
    var w: std.Io.Writer.Allocating = .init(c.alloc);
    defer w.deinit();
    try w.writer.print("`{s}{s}` is not in the error set `{s}`{s}.", .{ prefix, name, set_name, what });
    const closest = closestName(c, set, name);
    if (closest) |b| {
        try w.writer.print(" Did you mean `{s}{s}`?", .{ prefix, b });
    }
    try w.writer.writeByte(' ');
    try writeNames(c, &w.writer, set);
    var fix: cy.compiler.ReportFix = .{ .pos = cy.NullId, .end_pos = 0, .text = "" };
    var fix_buf: [128]u8 = undefined;
    if (closest) |b| {
        // Only where the source holds the name as written: `B.Z` for a name of another set gets no edit.
        const src = c.compiler.chunks.items[node.src()].src;
        const pos = node.pos();
        const end = node.end();
        if (pos != cy.NullId and pos <= end and end <= src.len and
            std.mem.startsWith(u8, src[pos..end], prefix) and std.mem.eql(u8, src[pos + prefix.len .. end], name))
        {
            if (std.fmt.bufPrint(&fix_buf, "{s}{s}", .{ prefix, b })) |text| {
                fix = .{ .pos = pos, .end_pos = end, .text = text };
            } else |_| {}
        }
    }
    return c.reportErrorFix("{}", &.{v(w.written())}, node, fix);
}

/// Reports `.name` where an open `error` is expected: any name fits, so a typo would not be caught.
pub fn reportOpenDotName(c: *cy.Chunk, name: []const u8, node: *ast.Node) anyerror {
    return c.reportErrorFmt("Cannot infer `.{}` from an open `error`, which can hold any name. Write `error.{}`, or declare an error set.", &.{v(name), v(name)}, node);
}

/// The constant `error.<name>` of the error set type `set_t`. Reports when the name is not in the set.
pub fn semaErrorName(c: *cy.Chunk, set_t: *cy.Type, name: []const u8, what: []const u8, node: *ast.Node) !sema.ExprResult {
    const id: u32 = @intCast(try c.sema.ensureSymbol(name));
    if (!errSetOf(set_t).?.has(id)) {
        return reportNotInSet(c, set_t, name, what, node);
    }
    return c.semaConst(id, set_t, node);
}

/// The value of `error.<name>` for the error set type `set_t` at compile time.
pub fn evalErrorName(c: *cy.Chunk, set_t: *cy.Type, name: []const u8, what: []const u8, node: *ast.Node) !cy.TypeValue {
    const id: u32 = @intCast(try c.sema.ensureSymbol(name));
    if (!errSetOf(set_t).?.has(id)) {
        return reportNotInSet(c, set_t, name, what, node);
    }
    return cy.TypeValue.init(set_t, cy.Value.initInt(@intCast(id)));
}

/// The names of `sub` that are not in `super`, as "`error.A` and `error.B`". `count` is set to their number.
fn allocMissing(c: *cy.Chunk, sub: *const ErrorSet, super: *const ErrorSet, count: *usize) ![]const u8 {
    var names: std.ArrayListUnmanaged([]const u8) = .empty;
    defer names.deinit(c.alloc);
    for (sub.names) |id| {
        if (super.has(id)) continue;
        try names.append(c.alloc, c.sema.symbols.items[id]);
    }
    std.mem.sort([]const u8, names.items, {}, lessThanStr);
    var w: std.Io.Writer.Allocating = .init(c.alloc);
    defer w.deinit();
    for (names.items, 0..) |name, i| {
        if (i > 0) try w.writer.writeAll(if (i == names.items.len - 1) " and " else ", ");
        try w.writer.print("`error.{s}`", .{name});
    }
    count.* = names.items.len;
    return w.toOwnedSlice();
}

/// Whether a value of the error type `from` (`error` or a set) converts to the error type `to` implicitly. A set
/// converts to `error`, and to a set that has all of its names.
pub fn errTypeFits(from: *cy.Type, to: *cy.Type) bool {
    if (from == to) return true;
    const to_set = errSetOf(to) orelse return to.id() == bt.Error and errSetOf(from) != null;
    const from_set = errSetOf(from) orelse return false;
    return from_set.isSubsetOf(to_set);
}

/// Whether a function of the signature `from` can stand for a function of the signature `to`. The parameters must be
/// the same, and the return type must be the same or convert without a change of the value. Only the error set of the
/// return type can differ (`A!T` for `(A || B)!T` or `!T`, `A` for `error`), because the return position is covariant.
/// Parameters are invariant, and so are the error sets inside other types (`[]A!T`).
pub fn sigFits(from: *const cy.sema.FuncSig, to: *const cy.sema.FuncSig) bool {
    if (from == to) return true;
    if (from.params_len != to.params_len or from.extern_ != to.extern_ or from.scope_param_idx != to.scope_param_idx) {
        return false;
    }
    for (from.params(), to.params()) |a, b| {
        if (@as(u64, @bitCast(a)) != @as(u64, @bitCast(b))) return false;
    }
    return retFits(from.ret, to.ret);
}

/// Whether the return type `from` can stand for `to` (`sigFits`).
pub fn retFits(from: *cy.Type, to: *cy.Type) bool {
    if (from == to) return true;
    if (isErrorValueType(from) and isErrorValueType(to)) return errTypeFits(from, to);
    if (from.kind() != .result or to.kind() != .result) return false;
    const from_res = from.cast(.result);
    const to_res = to.cast(.result);
    return from_res.child_t == to_res.child_t and errTypeFits(from_res.err_t, to_res.err_t);
}

/// Reports a value of the error type `from` where the error type `to` is expected and does not fit. `expr_t` and
/// `target_t` are the types of the expression and of the place (an error type or a result type).
pub fn reportErrTypeMismatch(c: *cy.Chunk, from: *cy.Type, to: *cy.Type, expr_t: *cy.Type, target_t: *cy.Type, node: *ast.Node) anyerror {
    const to_name = try c.sema.allocTypeName(to);
    defer c.alloc.free(to_name);
    const expr_name = try c.sema.allocTypeName(expr_t);
    defer c.alloc.free(expr_name);
    const target_name = try c.sema.allocTypeName(target_t);
    defer c.alloc.free(target_name);
    const to_set = errSetOf(to).?;
    if (errSetOf(from)) |from_set| {
        var count: usize = 0;
        const missing = try allocMissing(c, from_set, to_set, &count);
        defer c.alloc.free(missing);
        if (!isEditableSet(c, to)) {
            const union_name = try allocUnionName(c, to, from, node);
            defer c.alloc.free(union_name);
            return c.reportErrorFmt("Expected `{}`, found `{}`. The error set `{}` does not have {}. Use a union that has them, such as `{}`, or map them to names of `{}` with `!else |err|` or `switch`.", &.{
                v(target_name), v(expr_name), v(to_name), v(missing), v(union_name), v(to_name),
            }, node);
        }
        return c.reportErrorFmt("Expected `{}`, found `{}`. The error set `{}` does not have {}. Add {} to `{}`, or handle the error before with `!else`, `try` or `switch`.", &.{
            v(target_name), v(expr_name), v(to_name), v(missing), v(if (count == 1) "it" else "them"), v(to_name),
        }, node);
    }
    return c.reportErrorFmt("Expected `{}`, found `{}`. An open `error` can hold any name and `{}` has only some. Pick a name of `{}` with `switch` on the error, or use an open `!T`.", &.{
        v(target_name), v(expr_name), v(to_name), v(to_name),
    }, node);
}

/// Whether the script can add names to `set_t`: only to a named set declared in the main chunk, not to a set of another
/// module or to an unnamed union.
fn isEditableSet(c: *cy.Chunk, set_t: *cy.Type) bool {
    const set = errSetOf(set_t) orelse return false;
    if (!set.named) return false;
    const parent = set_t.sym().head.parent orelse return false;
    if (parent.type != .chunk) return false;
    if (parent == c.sema.result_tmpl.head.parent.?) return false;
    return !cy.sym.isForeignChunk(c.sema, parent.cast(.chunk).chunk);
}

/// The type name of the union of `a` and `b` (`json.Error || json.ParseError`).
fn allocUnionName(c: *cy.Chunk, a: *cy.Type, b: *cy.Type, node: *ast.Node) ![]const u8 {
    const union_t = try sema.unionErrorSets(c, a, b, node);
    return c.sema.allocTypeName(union_t);
}

/// Reports an error value for `E!A` where `A` is an error set and the value is not in `E`.
fn reportErrorPayload(c: *cy.Chunk, expr_t: *cy.Type, target_t: *cy.Type, node: *ast.Node) anyerror {
    const expr_name = try c.sema.allocTypeName(expr_t);
    defer c.alloc.free(expr_name);
    const target_name = try c.sema.allocTypeName(target_t);
    defer c.alloc.free(target_name);
    const err_name = try c.sema.allocTypeName(target_t.cast(.result).err_t);
    defer c.alloc.free(err_name);
    return c.reportErrorFmt("Expected `{}`, found `{}`. An error value is always the error case of a result, and `{}` does not have its names. A result cannot hold an error value as its payload: return a struct that holds it.", &.{
        v(target_name), v(expr_name), v(err_name),
    }, node);
}

/// The implicit conversions of error sets, for `sema_lit.semaFitTarget`. `E1` must fit `E2` (`errTypeFits`), and either
/// can be `error`:
/// - `E1` -> `E2`, `?E2` and `E2!T`
/// - `E1!T` -> `E2!T` and `?E2!T`
///
/// Returns null when `expr` is not an error value or a result of the same payload type, and for `E` -> `?E`,
/// which needs no conversion of the set. Reports when it is one that does not fit.
pub fn fitTarget(c: *cy.Chunk, expr: sema.ExprResult, target_t: *cy.Type, node: *ast.Node) !?sema.ExprResult {
    const expr_t = expr.type;
    if (isErrorValueType(target_t)) {
        if (!isErrorValueType(expr_t)) return null;
        if (!errTypeFits(expr_t, target_t)) {
            return reportErrTypeMismatch(c, expr_t, target_t, expr_t, target_t, node);
        }
        return try bitcast(c, expr, target_t, node);
    }
    if (target_t.kind() == .option and isErrorValueType(expr_t)) {
        // `E` -> `?error`, `?E2`.
        const child_t = target_t.cast(.option).child_t;
        if (!isErrorValueType(child_t) or child_t == expr_t) return null;
        const res = (try fitTarget(c, expr, child_t, node)) orelse return null;
        return try cy.sema_init.semaWrapSome(c, target_t.cast(.option), res, node);
    }
    if (target_t.kind() == .option and expr_t.kind() == .result) {
        // `E!T` -> `?!T`.
        const child_t = target_t.cast(.option).child_t;
        if (child_t.kind() != .result) return null;
        const res = (try fitTarget(c, expr, child_t, node)) orelse return null;
        return try cy.sema_init.semaWrapSome(c, target_t.cast(.option), res, node);
    }
    if (target_t.kind() == .result) {
        const target_res = target_t.cast(.result);
        if (isErrorValueType(expr_t)) {
            // An error value is always the error case, also when the payload type is an error set (`B!A`). Otherwise a
            // failure passed on with `!` or `return err` could become a payload.
            if (!errTypeFits(expr_t, target_res.err_t)) {
                if (isErrorValueType(target_res.child_t)) {
                    return reportErrorPayload(c, expr_t, target_t, node);
                }
                return reportErrTypeMismatch(c, expr_t, target_res.err_t, expr_t, target_t, node);
            }
            const err = try bitcast(c, expr, target_res.err_t, node);
            return try cy.sema_init.semaInitChoice(c, target_t, 0, 0, err, node);
        }
        if (expr_t.kind() == .result) {
            const expr_res = expr_t.cast(.result);
            if (expr_res.child_t != target_res.child_t) return null;
            if (!errTypeFits(expr_res.err_t, target_res.err_t)) {
                return reportErrTypeMismatch(c, expr_res.err_t, target_res.err_t, expr_t, target_t, node);
            }
            const owned = try cy.sema_move.semaOwn(c, expr, node);
            const res = try cy.sema_expr.sema_bitcast_nocheck(c, owned, target_t, node);
            return sema.ExprResult.initOwned(res.ir);
        }
    }
    return null;
}

/// `expr` with the error type `target_t`. Same value.
fn bitcast(c: *cy.Chunk, expr: sema.ExprResult, target_t: *cy.Type, node: *ast.Node) !sema.ExprResult {
    if (expr.type == target_t) return expr;
    var res = expr;
    res.ir = (try cy.sema_expr.sema_bitcast_nocheck(c, expr, target_t, node)).ir;
    res.type = target_t;
    return res;
}

/// `expr` (an error value that fits) with the error type `err_t`.
pub fn toErrType(c: *cy.Chunk, expr: sema.ExprResult, err_t: *cy.Type, node: *ast.Node) !sema.ExprResult {
    return bitcast(c, expr, err_t, node);
}

/// `expr` as an `error`, for code that handles every error the same way (printing, generic code).
pub fn toOpenError(c: *cy.Chunk, expr: sema.ExprResult, node: *ast.Node) !sema.ExprResult {
    if (errSetOf(expr.type) == null) return expr;
    return bitcast(c, expr, c.sema.error_t, node);
}

/// `a || b` in a type: the union of two error sets. When a template parameter in the union is bound to `error`, the
/// open set of every name, the union is `error` too: `(TimeoutError || E)!T` is an open `!T` when `E` is `error`.
pub fn unionTypes(c: *cy.Chunk, a: *cy.Type, a_n: *ast.Node, b: *cy.Type, b_n: *ast.Node) !*cy.Type {
    inline for (.{ .{ a, a_n }, .{ b, b_n } }) |operand| {
        // `error` written in the union is a mistake: the union would be `error`, not a closed set. When `error` comes
        // from a template parameter (`TimeoutError || E` with `E` bound to `error`), the open result is intended.
        if (operand[0].id() == bt.Error and std.mem.eql(u8, c.nodeString(operand[1]), "error")) {
            return c.reportErrorFmt("`||` combines error sets, and `error` is the open set of every name. Use `!T` for a result with any error.", &.{}, operand[1]);
        }
        if (errSetOf(operand[0]) == null and operand[0].id() != bt.Error) {
            const name = try c.sema.allocTypeName(operand[0]);
            defer c.alloc.free(name);
            return c.reportErrorFmt("`||` of types combines error sets, and `{}` is not an error set. Declare one with `type E error:`.", &.{v(name)}, operand[1]);
        }
    }
    if (a.id() == bt.Error or b.id() == bt.Error) return c.sema.error_t;
    return sema.unionErrorSets(c, a, b, b_n);
}

/// `E!T` in a type.
pub fn resultType(c: *cy.Chunk, err_t: *cy.Type, err_n: *ast.Node, child_t: *cy.Type) !*cy.Type {
    // `Infer` stands for `%E` of `%E!%T` while a parameter type is evaluated before `E` is bound.
    if (errSetOf(err_t) == null and err_t.id() != bt.Error and !(err_t.id() == bt.Infer and c.infer_hint)) {
        const name = try c.sema.allocTypeName(err_t);
        defer c.alloc.free(name);
        return c.reportErrorFmt("The type before `!` in `E!T` must be an error set, and `{}` is not one. Declare one with `type E error:`, or write `!T` for a result with any error.", &.{v(name)}, err_n);
    }
    return sema.getErrorResultType(c, child_t, err_t);
}

/// The error set that `!` and `return` must keep to when they leave a function with the return type `ret_t`. Null when
/// the function returns an open `!T` (or `error`), or when it does not return a result.
pub fn procErrType(ret_t: *cy.Type) ?*cy.Type {
    if (ret_t.kind() == .result) {
        const err_t = ret_t.cast(.result).err_t;
        if (errSetOf(err_t) != null) return err_t;
    }
    return null;
}

/// `f()!` in a function that returns `E!T`: the errors of `f` (`err_t`) must be in `E`.
pub fn checkPropagate(c: *cy.Chunk, err_t: *cy.Type, ret_t: *cy.Type, node: *ast.Node) !void {
    const fn_err_t = procErrType(ret_t) orelse return;
    if (errTypeFits(err_t, fn_err_t)) return;
    const ret_name = try c.sema.allocTypeName(ret_t);
    defer c.alloc.free(ret_name);
    const fn_err_name = try c.sema.allocTypeName(fn_err_t);
    defer c.alloc.free(fn_err_name);
    if (errSetOf(err_t)) |set| {
        var count: usize = 0;
        const missing = try allocMissing(c, set, errSetOf(fn_err_t).?, &count);
        defer c.alloc.free(missing);
        const it: []const u8 = if (count == 1) "it" else "them";
        if (!isEditableSet(c, fn_err_t)) {
            // The set is declared in another module, or is a union: name a union that has them.
            const union_t = try sema.unionErrorSets(c, fn_err_t, err_t, node);
            const wide_t = try sema.getErrorResultType(c, ret_t.cast(.result).child_t, union_t);
            const wide_name = try c.sema.allocTypeName(wide_t);
            defer c.alloc.free(wide_name);
            return c.reportErrorFmt("`!` would return {} from a function that returns `{}`, but the error set `{}` does not have {}. Declare the function with a union that has {}, such as `{}`, or map {} to names of `{}` with `!else |err|`.", &.{
                v(missing), v(ret_name), v(fn_err_name), v(it), v(it), v(wide_name), v(it), v(fn_err_name),
            }, node);
        }
        return c.reportErrorFmt("`!` would return {} from a function that returns `{}`, but the error set `{}` does not have {}. Add {} to `{}`, or handle the error here with `!else` or `try`.", &.{
            v(missing), v(ret_name), v(fn_err_name), v(it), v(it), v(fn_err_name),
        }, node);
    }
    return c.reportErrorFmt("`!` would return any `error` from a function that returns `{}`, but only the names of `{}` can leave it. The call returns an open `!T`. Handle the error here with `!else` or `try`, or give the function an open `!T` return type.", &.{
        v(ret_name), v(fn_err_name),
    }, node);
}

/// `err == error.X`: `X` must be a name of the set of `err`. `lit_n` is the `error.X` operand.
pub fn checkCompareLit(c: *cy.Chunk, set_t: *cy.Type, lit_n: *ast.Node) !void {
    if (errSetOf(set_t) == null) return;
    var node = lit_n;
    while (node.type() == .group) node = node.cast(.group).child;
    if (node.type() != .error_lit) return;
    const name = node.cast(.error_lit).name.as_name();
    const id: u32 = @intCast(try c.sema.ensureSymbol(name));
    if (!errSetOf(set_t).?.has(id)) {
        return reportNotInSet(c, set_t, name, ", so the comparison is always false", node);
    }
}

/// The type of the capture of a `try` block, which is the union of the error types of its `!`s. `acc` is the type so
/// far: null before the first `!`, and `error` once one of them is open.
pub fn joinErrTypes(c: *cy.Chunk, acc: ?*cy.Type, err_t: *cy.Type, node: *ast.Node) !*cy.Type {
    const prev = acc orelse return err_t;
    if (prev.id() == bt.Error or err_t.id() == bt.Error) return c.sema.error_t;
    return sema.unionErrorSets(c, prev, err_t, node);
}

/// The wider of two error types or of two results of the same payload type. This is the type that the other one fits,
/// or `error` (an open `!T`) when neither fits the other. Null for other types. Comparisons and the branches of an `if`
/// expression use it.
pub fn joinTypes(c: *cy.Chunk, a: *cy.Type, b: *cy.Type, node: *ast.Node) !?*cy.Type {
    _ = node;
    if (isErrorValueType(a) and isErrorValueType(b)) {
        return joinErr(c, a, b);
    }
    if (a.kind() == .result and b.kind() == .result) {
        const ra = a.cast(.result);
        const rb = b.cast(.result);
        if (ra.child_t != rb.child_t) return null;
        const err_t = joinErr(c, ra.err_t, rb.err_t);
        return try sema.getErrorResultType(c, ra.child_t, err_t);
    }
    return null;
}

fn joinErr(c: *cy.Chunk, a: *cy.Type, b: *cy.Type) *cy.Type {
    if (errTypeFits(a, b)) return b;
    if (errTypeFits(b, a)) return a;
    return c.sema.error_t;
}
