//! The runtime exclusivity check of places reached through a global or a reference (`docs/decisions/
//! project_alias_exclusivity.md`). The borrow checker counts only locals. A place in a global or behind a `^T` can
//! be changed by another name (the global, another reference to the same object) while a call or a loop borrows it,
//! which would free what the borrow points to. Such a borrow is marked in a table of the thread
//! (`builtins/core.zig` `borrow_push`), and an assignment to such a place checks the table first.

const std = @import("std");
const cy = @import("cyber.zig");
const ast = cy.ast;
const ir = cy.ir;
const sema = cy.sema;
const sema_expr = cy.sema_expr;
const sema_lit = cy.sema_lit;
const sema_local = cy.sema_local;
const sema_call = cy.sema_call;
const bt = cy.types.BuiltinTypes;

/// The part of `place` that a borrow of it marks, or that an assignment to it checks: the outermost value that holds
/// the place in its own memory, after the last hop through a pointer (`h.m` of `h.m[k]`, `g.xs` of `g.xs[0]`). A
/// list or a map moves its elements when it grows or shrinks, so a borrow of an element is a borrow of the container.
/// Null for a place that is not reached through a global or a pointer: the borrow checker counts the locals. Null
/// also for a place behind a borrow (`self.xs` of `self &H`): whoever lent the borrow marked the place.
///
/// The pointer of the last hop, when it is not a local, is evaluated once into a hidden local, so that the anchor is
/// a path of fields that can be read again. A reference (`^T`) there is copied, which keeps its target alive while
/// the borrow is held: the call could assign the field or the global that held it (`g.next = nil`).
fn anchorOf(c: *cy.Chunk, place: *ir.Expr, lifetime: ?sema.Lifetime, node: *ast.Node) !?*ir.Expr {
    var cur = place;
    var anchor = place;
    while (true) {
        switch (cur.code) {
            .global, .captured => return anchor,
            .local => return null,
            .field => {
                const field = cur.cast(.field);
                switch (field.rec.type.kind()) {
                    .pointer => {
                        try holdPointer(c, &field.rec, lifetime, node);
                        return anchor;
                    },
                    .borrow, .ex_borrow, .borrow_trait => return null,
                    else => cur = field.rec,
                }
            },
            .deref => {
                const deref = cur.cast(.deref);
                const inner = deref.expr;
                if (inner.code == .call) {
                    // An element of a list or a map (`@index_addr(&xs, i).*`): the container is the anchor.
                    const call = inner.cast(.call);
                    if (call.numArgs == 0) return null;
                    const rec = call.args[0];
                    if (rec.code != .address_of) return null;
                    cur = rec.cast(.address_of).expr;
                    anchor = cur;
                    continue;
                }
                switch (inner.type.kind()) {
                    .pointer => {
                        try holdPointer(c, &deref.expr, lifetime, node);
                        return anchor;
                    },
                    else => return null,
                }
            },
            else => return null,
        }
    }
}

/// Evaluates the pointer in `slot` into a hidden local unless it is a local. The local lives for the statement, or
/// with `lifetime` null to the end of the block.
fn holdPointer(c: *cy.Chunk, slot: **ir.Expr, lifetime: ?sema.Lifetime, node: *ast.Node) !void {
    const ptr = slot.*;
    if (ptr.code == .local) return;
    var init = sema.ExprResult.init(ptr, ptr.type);
    if (ptr.type.isManaged()) init = try sema_expr.sema_copy(c, init, node);
    const local = try sema_local.declareHiddenLocal(c, "_ref", ptr.type, init, node);
    if (lifetime) |l| c.varStack.items[local.id].lifetime = l;
    if (c.move_undo_depth > 0) try c.slot_undo.append(c.alloc, .{ .slot = slot, .orig = ptr });
    slot.* = (try sema_expr.semaLocal(c, local.id, node)).ir;
}

/// A copy of the path of fields that `anchorOf` returned.
fn clonePlace(c: *cy.Chunk, expr: *ir.Expr) !*ir.Expr {
    const node = expr.node;
    return switch (expr.code) {
        .local => c.ir.newExpr(.local, expr.type, node, .{ .id = expr.cast(.local).id }),
        .global => c.ir.newExpr(.global, expr.type, node, .{ .sym = expr.cast(.global).sym }),
        .captured => c.ir.newExpr(.captured, expr.type, node, .{ .idx = expr.cast(.captured).idx }),
        .field => {
            var data = expr.cast(.field).*;
            data.rec = try clonePlace(c, data.rec);
            return c.ir.newExpr(.field, expr.type, node, data);
        },
        .deref => c.ir.newExpr(.deref, expr.type, node, .{ .expr = try clonePlace(c, expr.cast(.deref).expr) }),
        else => error.Unexpected,
    };
}

/// The address and the size of `anchor` as arguments of `@borrow_mark` and `@borrow_check`.
fn rangeArgs(c: *cy.Chunk, anchor: *ir.Expr, node: *ast.Node) ![2]*ir.Expr {
    const ptr_t = try sema.getPtrType(c, anchor.type);
    const addr = try sema_expr.semaAddressOf(c, sema.ExprResult.init2(try clonePlace(c, anchor)), ptr_t, node);
    const addr_int = try sema_expr.sema_bitcast_nocheck(c, addr, c.sema.i64_t, node);
    const size = try sema_lit.semaConst(c, @max(anchor.type.size(), 1), c.sema.i64_t, node);
    return .{ addr_int.ir, size.ir };
}

/// The text of a place for a message: the source without a `&` or `&&`.
fn placeText(c: *cy.Chunk, node_: *ast.Node) []const u8 {
    const node = switch (node_.type()) {
        .assign_stmt => node_.cast(.assign_stmt).left,
        .op_assign_stmt => node_.cast(.op_assign_stmt).left,
        else => node_,
    };
    var text = std.mem.trim(u8, c.nodeString(node), " ");
    while (text.len > 0 and text[0] == '&') text = text[1..];
    return text;
}

/// A mark of a call argument, until the call that has the argument array `key` ends (`endCallMarks`).
pub const CallMark = struct {
    key: usize,
    id: sema.LocalId,
};

/// Marks the places that the borrow arguments of a call (`&h.xs`, a receiver `&h.*`, a `^T` given as `&T`) borrow
/// while the call runs. `callee` is null for a call of a function value. A call of a builtin function that runs no code
/// of the program can not change the place by another name: an exclusive borrow there is the change itself, which is
/// checked like an assignment.
pub fn markCallArgs(c: *cy.Chunk, callee: ?*cy.Func, params: []const sema.FuncParam, args: []*ir.Expr,
    nodes: []const *ast.Node, skip: []const bool) !void {
    var script: ?bool = null;
    for (args, nodes, 0..) |*slot, node, i| {
        if (i < skip.len and skip[i]) continue;
        if (i >= params.len) break;
        const arg = slot.*;
        const ex = switch (params[i].get_type().kind()) {
            .borrow => false,
            .ex_borrow => true,
            else => {
                // A value that a `scope` call returned (`G.span()`, a span that `f(G)` lends) borrows the
                // receiver of that call: that call ended, but this one holds the borrow.
                if (scopeReceiver(arg)) |rec| {
                    if (script == null) script = callMayRunScript(c, callee, args, skip);
                    if (!script.?) continue;
                    const anchor = (try anchorOf(c, rec.place, .initTemp(), node)) orelse continue;
                    const id = try mark(c, anchor, rec.ex, node, .initTemp());
                    try c.call_marks.append(c.alloc, .{ .key = @intFromPtr(args.ptr), .id = id });
                }
                continue;
            },
        };
        // The place: `h.xs` of `&h.xs`, or the target of a pointer that is lent as a borrow (`h.m()` of `h ^H`).
        const from_ptr = arg.type.kind() == .pointer;
        if (!from_ptr and arg.code != .address_of) continue;
        if (script == null) script = callMayRunScript(c, callee, args, skip);
        if (!script.? and !ex) continue;
        var place: *ir.Expr = undefined;
        if (from_ptr) {
            try holdPointer(c, slot, .initTemp(), node);
            place = try c.ir.newExpr(.deref, arg.type.cast(.pointer).child_t, node, .{ .expr = slot.* });
        } else {
            place = arg.cast(.address_of).expr;
        }
        if (script.?) {
            const anchor = (try anchorOf(c, place, .initTemp(), node)) orelse continue;
            const id = try mark(c, anchor, ex, node, .initTemp());
            try c.call_marks.append(c.alloc, .{ .key = @intFromPtr(args.ptr), .id = id });
        } else {
            try checkWrite(c, place, node);
        }
    }
}

const ScopeReceiver = struct {
    place: *ir.Expr,
    ex: bool,
};

/// The place that a value returned by a `scope` call borrows: `G` of `G.span()` or of `G.span()[1..]`. Null when
/// `expr` is not such a call or the borrowed argument is not the address of a place.
fn scopeReceiver(expr: *ir.Expr) ?ScopeReceiver {
    var cur = expr;
    while (cur.code == .call) {
        const call = cur.cast(.call);
        const idx = call.func.sig.scope_param_idx;
        if (idx == cy.NullU8 or idx >= call.numArgs) return null;
        const arg = call.args[idx];
        if (arg.code == .address_of) {
            const params = call.func.sig.params();
            const ex = idx < params.len and params[idx].get_type().kind() == .ex_borrow;
            return .{ .place = arg.cast(.address_of).expr, .ex = ex };
        }
        // A `scope` argument passed by value (`self[a..b]` of `scope Span`) points where its borrows point.
        cur = arg;
    }
    return null;
}

/// The argument array of a call, the key of its marks.
fn callKey(expr: *ir.Expr) ?usize {
    return switch (expr.code) {
        .call => @intFromPtr(expr.cast(.call).args),
        .call_ptr => @intFromPtr(expr.cast(.call_ptr).args),
        .call_union => @intFromPtr(expr.cast(.call_union).args),
        else => null,
    };
}

/// Ends the marks of the call `res` when it returns, so that the rest of the statement can change the places
/// (`g.xs = plus(&g.xs)`). The result is kept in a hidden local. A borrow that the call returns points into a marked
/// place, and a call that does not return has no rest: their marks end with the statement.
/// The marks of a call are found by its argument array: analyzing the call can analyze other calls in between (the
/// destructors of a cancel pad), and a call that was matched but not made leaves its marks to the statement.
pub fn endCallMarks(c: *cy.Chunk, res: sema.ExprResult, node: *ast.Node) !sema.ExprResult {
    if (c.call_marks.items.len == 0) return res;
    const key = callKey(res.ir) orelse return res;
    var first: ?usize = null;
    for (c.call_marks.items, 0..) |m, i| {
        if (m.key == key) {
            first = i;
            break;
        }
    }
    const start = first orelse return res;
    // The marks of this call, and any left above them by calls that were not made.
    var ids: std.ArrayListUnmanaged(sema.LocalId) = .empty;
    defer ids.deinit(c.alloc);
    for (c.call_marks.items[start..]) |m| {
        if (m.key == key) try ids.append(c.alloc, m.id);
    }
    c.call_marks.items.len = start;

    if (res.resType != .value) return res;
    if (res.type.info.borrow_only or (res.type.isPointer() and !res.type.isRefPointer())) return res;
    switch (res.type.kind()) {
        .borrow, .ex_borrow, .borrow_trait => return res,
        else => {},
    }
    if (res.type.id() == bt.Never) return res;
    var out: sema.ExprResult = undefined;
    if (res.type.id() == bt.Void) {
        _ = try c.ir.pushStmt(.discard, node, .{ .expr = res.ir });
        out = sema.ExprResult.initVoid(c.sema.void_t);
        // The call, already emitted, for a caller that looks at what was called (`@set_index` of
        // `sema_assign.semaAssignToIndexStmt`). It must not be emitted again.
        out.ir = res.ir;
    } else {
        // The value moves out of the hidden local, which then has nothing to destruct.
        const tmp = try sema_local.declareHiddenLocal(c, "_res", res.type, res, node);
        const read = try c.ir.newExpr(.local, res.type, node, .{
            .id = c.varStack.items[tmp.id].inner.local.id,
            .moved = true,
        });
        c.varStack.items[tmp.id].type = .dead;
        out = sema.ExprResult.initOwned(read);
        out.data.value.parent_local = res.data.value.parent_local;
    }
    var i = ids.items.len;
    while (i > 0) {
        i -= 1;
        const id = ids.items[i];
        // A local that a probe of an overload declared is gone (`checkAmbiguousCall`).
        if (id >= c.varStack.items.len or c.varStack.items[id].type != .local) continue;
        try sema_local.semaDestructLocal(c, &c.varStack.items[id], node);
        c.varStack.items[id].type = .dead;
    }
    return out;
}

/// Whether a call of `callee` can run code of the program. Like `sema_move.mayRunScript`, and a function value or a
/// trait object argument can be called back. A call that suspends a fiber or resumes one runs code of the program
/// (`#[runs_script]`).
fn callMayRunScript(c: *cy.Chunk, callee: ?*cy.Func, args: []const *ir.Expr, skip: []const bool) bool {
    const func = callee orelse return true;
    if (func.type == .userLambda or func.instance != null) return true;
    const decl = func.decl orelse return true;
    if (!c.compiler.chunks.items[decl.src()].is_builtin) return true;
    if (cy.sema_call.funcRunsScript(func) or cy.sema_call.instanceRunsScript(func)) return true;
    for (args, 0..) |arg, i| {
        if (i < skip.len and skip[i]) continue;
        const t = arg.type.getRefLikeChild() orelse arg.type;
        switch (t.kind()) {
            .func_ptr, .func, .ref_trait, .borrow_trait => return true,
            else => {},
        }
    }
    return false;
}

/// Marks `place`, which a `for` loop borrows until the block of the loop ends.
pub fn markLoop(c: *cy.Chunk, place: *ir.Expr, node: *ast.Node) !void {
    const anchor = (try anchorOf(c, place, null, node)) orelse return;
    _ = try mark(c, anchor, false, node, null);
}

fn mark(c: *cy.Chunk, anchor: *ir.Expr, ex: bool, node: *ast.Node, lifetime: ?sema.Lifetime) !sema.LocalId {
    const range = try rangeArgs(c, anchor, node);
    const ex_res = if (ex) try sema_lit.semaTrue(c, node) else try sema_lit.semaFalse(c, node);
    const what = try sema_lit.semaString(c, placeText(c, node), node);
    const args = try c.ir.allocArray(*ir.Expr, 4);
    args[0] = range[0];
    args[1] = range[1];
    args[2] = ex_res.ir;
    args[3] = what.ir;
    const func = c.sema.borrow_mark_fn;
    const call = try sema_call.sema_call_ir(c, func, args, node);
    const local = try sema_local.declareHiddenLocal(c, "_mark", func.sig.ret, call, node);
    if (lifetime) |l| c.varStack.items[local.id].lifetime = l;
    return local.id;
}

/// Checks before an assignment to `place` that no call or loop up the stack borrows it. Only a value that owns
/// memory: the assignment frees what it held.
pub fn checkWrite(c: *cy.Chunk, place: *ir.Expr, node: *ast.Node) !void {
    if (!place.type.isManaged()) return;
    const anchor = (try anchorOf(c, place, .initTemp(), node)) orelse return;
    if (c.ir.seq_pending > 0) try cy.sema_move.seqFlush(c);
    const range = try rangeArgs(c, anchor, node);
    const what = try sema_lit.semaString(c, placeText(c, node), node);
    const args = try c.ir.allocArray(*ir.Expr, 3);
    args[0] = range[0];
    args[1] = range[1];
    args[2] = what.ir;
    const call = try sema_call.sema_call_ir(c, c.sema.borrow_check_fn, args, node);
    _ = try c.ir.pushStmt(.discard, node, .{ .expr = call.ir });
}
