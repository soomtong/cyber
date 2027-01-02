//! The runtime exclusivity check of places reached through a global or a reference (`docs/decisions/
//! project_alias_exclusivity.md`). The borrow checker counts only locals. While a call or a loop borrows a place in a
//! global or behind a `^T`, the place can be changed by another name (the global, another reference to the same
//! object), and the change would free what the borrow points to. Such a borrow is therefore marked in a table of the
//! thread (`builtins/core.zig` `borrow_push`), and an assignment to such a place checks the table first.

const std = @import("std");
const cy = @import("cyber.zig");
const ast = cy.ast;
const ir = cy.ir;
const sema = cy.sema;
const sema_borrow = cy.sema_borrow;
const sema_expr = cy.sema_expr;
const sema_lit = cy.sema_lit;
const sema_local = cy.sema_local;
const sema_call = cy.sema_call;
const sema_move = cy.sema_move;
const bt = cy.types.BuiltinTypes;
const v = cy.fmt.v;

/// Returns the anchor of `place`: the part that a borrow of it marks, or that an assignment to it checks. This is the
/// outermost value that holds the place in its own memory, after the last hop through a pointer (`h.m` of `h.m[k]`,
/// `g.xs` of `g.xs[0]`). A list or a map moves its elements when it grows or shrinks, so a borrow of an element is a
/// borrow of the container.
///
/// The result is null in two cases:
/// - The place is not reached through a global or a pointer. The borrow checker counts the locals.
/// - The place is behind a borrow (`self.xs` of `self &H`). Whoever lent the borrow marked the place.
///
/// If the pointer of the last hop is not a local, it is evaluated once into a hidden local, so that the anchor is a
/// path of fields that can be read again. A reference (`^T`) there is copied, which keeps its target alive while the
/// borrow is held. Without the copy the call could free the target by assigning the field or the global that held the
/// reference (`g.next = nil`).
fn anchorOf(c: *cy.Chunk, place: *ir.Expr, lifetime: ?sema.Lifetime, node: *ast.Node) !?*ir.Expr {
    return anchorOf2(c, place, false, lifetime, node);
}

/// `anchorOf` for a place that can be in an initializer. With `declared`, `place` is in the initializer of a hidden
/// local that the statement declared before (`BorrowedPlace.declared`). That initializer cannot read the pointer of the
/// last hop out of a hidden local that comes after it, so a copy of the path is anchored and the pointer is read a
/// second time. An index or an argument after the span is rejected if it runs code of the program that could change the
/// pointer between the two reads (`checkUnmarkedLater`). A path that runs such code itself is rejected too
/// (`readsTwice`).
fn anchorOf2(c: *cy.Chunk, place: *ir.Expr, declared: bool, lifetime: ?sema.Lifetime, node: *ast.Node) !?*ir.Expr {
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
                        if (declared and field.rec.code != .local) return anchorOf(c, try copyDeclared(c, anchor, node), lifetime, node);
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
                if (inner.code == .unwrap_addr) {
                    // The payload of an option (`h.o.?.s` of `o ?T`) is in the option, which is in its holder.
                    const choice = inner.cast(.unwrap_addr).choice;
                    if (choice.code == .address_of) {
                        if (anchor == cur) anchor = choice.cast(.address_of).expr;
                        cur = choice.cast(.address_of).expr;
                        continue;
                    }
                }
                if (inner.code == .call) {
                    // An element of a list or a map (`@index_addr(&xs, i).*`): the container is the anchor.
                    const call = inner.cast(.call);
                    if (call.numArgs == 0) return null;
                    const rec = call.args[0];
                    if (rec.code != .address_of) {
                        // A list behind a reference that the index reads through (`p[0]` of `p ^[]E`) is the target
                        // of the reference, as for `p.*[0]` (N-54).
                        if (!rec.type.isRefPointer()) return null;
                        const target = try c.ir.newExpr(.deref, rec.type.cast(.pointer).child_t, rec.node, .{ .expr = rec });
                        if (declared and rec.code != .local) return anchorOf(c, try copyDeclared(c, target, node), lifetime, node);
                        try holdPointer(c, @constCast(&call.args[0]), lifetime, node);
                        target.cast(.deref).expr = call.args[0];
                        return target;
                    }
                    cur = rec.cast(.address_of).expr;
                    anchor = cur;
                    continue;
                }
                switch (inner.type.kind()) {
                    .pointer => {
                        if (declared and inner.code != .local) return anchorOf(c, try copyDeclared(c, anchor, node), lifetime, node);
                        try holdPointer(c, &deref.expr, lifetime, node);
                        return anchor;
                    },
                    else => return null,
                }
            },
            .unwrap_nz => {
                // The payload of a zero union option (`&n.next.?` of `next ?^N`) is the option's memory (N-13).
                const option = cur.cast(.unwrap_nz).option;
                if (anchor == cur) anchor = option;
                cur = option;
            },
            else => return null,
        }
    }
}

/// A copy of the anchor of a place in a hidden local that is declared already (`anchorOf2`).
fn copyDeclared(c: *cy.Chunk, anchor: *ir.Expr, node: *ast.Node) !*ir.Expr {
    if (readsTwice(c, anchor)) return clonePlace(c, anchor);
    return c.reportErrorFmt("`{}` borrows a place behind a reference that is read with a call, a computed index or a map key, so the borrow cannot be checked while it is used. Keep the reference in a local first (`n := ...`), then borrow through it.", &.{v(placeText(c, node))}, node);
}

/// Whether a copy of the path `expr` (`clonePlace`) can be read after `expr` was read. False for a path with:
/// - a call of the program
/// - a map whose key type has a `hash` or `==` of the program
/// - an index that owns memory (`g.m[s]` of `s str`), unless each read copies the key (`holdScopeKeys`). `@index_addr`
///   takes the key by value, so the first read released it.
fn readsTwice(c: *cy.Chunk, expr: *ir.Expr) bool {
    return switch (expr.code) {
        .local, .global, .captured, .const8, .const16, .const32, .const64, .string => true,
        .field => readsTwice(c, expr.cast(.field).rec),
        .deref => readsTwice(c, expr.cast(.deref).expr),
        .unwrap_nz => readsTwice(c, expr.cast(.unwrap_nz).option),
        .unwrap_addr => readsTwice(c, expr.cast(.unwrap_addr).choice),
        .address_of => readsTwice(c, expr.cast(.address_of).expr),
        .call => blk: {
            const call = expr.cast(.call);
            if (!builtinIndex(c, call.func) or cy.sema_call.mapEntryRunsScript(call.func)) break :blk false;
            for (call.args[0..call.numArgs], 0..) |arg, i| {
                if (i > 0 and arg.type.isManaged() and !isConst(arg)) {
                    // Only the copy of a hidden local, which the program cannot change between the reads.
                    const key = copiedKey(arg) orelse break :blk false;
                    if (!isHiddenLocal(c, key)) break :blk false;
                    continue;
                }
                if (!readsTwice(c, arg)) break :blk false;
            }
            break :blk true;
        },
        else => false,
    };
}

/// Evaluates the pointer in `slot` into a hidden local unless it is a local. The local lives for the statement, or
/// with `lifetime` null to the end of the block.
fn holdPointer(c: *cy.Chunk, slot: **ir.Expr, lifetime: ?sema.Lifetime, node: *ast.Node) !void {
    if (slot.*.code == .local) return;
    // The pointer is found here, after the operands that the statement held since its place was analyzed (`_val` of
    // `holdWrittenSlice`): a fiber cancelled in a call of the place destructs them (N-250). The arguments of the call
    // that the pointer is held for are evaluated after it (`move r` of `take(&b[i()].rs, move r)`, `markCallArgs`). The
    // pending operands get their locals before it (`sema_local.reserveLocalName`), so they are held first.
    if (c.ir.seq_pending > 0) try sema_move.seqFlush(c);
    // The flush can hold the pointer itself.
    const ptr = slot.*;
    if (ptr.code == .local) return;
    var init = sema.ExprResult.init(ptr, ptr.type);
    if (ptr.type.isManaged()) init = try sema_expr.sema_copy(c, init, node);
    try sema_call.semaPlacePadsBefore(c, ptr, c.alias_pad_consumer);
    const local = try sema_local.declareHiddenLocal(c, "_ref", ptr.type, init, node);
    if (lifetime) |l| c.varStack.items[local.id].lifetime = l;
    if (c.move_undo_depth > 0) try c.slot_undo.append(c.alloc, .{ .slot = slot, .orig = ptr });
    slot.* = (try sema_expr.semaLocal(c, local.id, node)).ir;
    try c.alias_ptr_subst.append(c.alloc, .{ .local = slot.*, .orig = ptr });
}

/// Holds the keys of the maps in the path of the `scope` argument at `slot` (`&g.m[s]` of `s str`) in hidden locals of
/// the statement, when a read of the path releases a key. Each read then takes a copy of the key. This is needed
/// because `@index_addr` takes the key by value, and the path is read before the call reads it: by the marks of the
/// call and by the marks of the call that takes its result (`lastHopRef`, `ScopeReceiver.target`).
/// The keys in the borrows that a literal holds (`W{p: &g.m[s].r.p}`) are held too.
fn holdScopeKeys(c: *cy.Chunk, slot: **ir.Expr, node: *ast.Node) anyerror!void {
    const arg = scopePath(c, slot.*);
    if (arg.code == .init) {
        const init = arg.cast(.init);
        for (init.args[0..init.nargs]) |*part| {
            if (isBorrowType(part.*.type) or part.*.type.info.borrow_only) try holdScopeKeys(c, part, node);
        }
        return;
    }
    if (!takesKey(c, arg)) return;
    // The operands before the key are evaluated first. The argument itself, when it is given by value, can be one of
    // them. It is then in a hidden local, so the path is looked up again.
    try sema_move.seqFlush(c);
    const path = scopePath(c, slot.*);
    if (takesKey(c, path)) try sema_move.holdPlaceKeys(c, path, node);
}

/// The place, or the literal, that the `scope` argument `arg` lends, without the conversions around it.
fn scopePath(c: *cy.Chunk, arg: *ir.Expr) *ir.Expr {
    var cur = copiedFrom(c, arg);
    while (true) {
        cur = switch (cur.code) {
            .bitcast => cur.cast(.bitcast).expr,
            .trait => cur.cast(.trait).ref,
            .lift => cur.cast(.lift).child,
            .init_case => cur.cast(.init_case).child,
            else => return cur,
        };
    }
}

/// Whether the marks read a key in the path `expr` again and that read releases the key (`holdScopeKeys`). This is a
/// key that owns memory and is not a copy, below a reference in the path (`g.m[s].next`, `g.m[s]` of a `Map[str, ^N]`).
/// A place without such a reference (`g.v[s].name`) is marked by its container, whose path has no key. A key that is a
/// `^T` or a function does not count, because the caller releases it (`sema_func.ownOrManageArg`).
fn takesKey(c: *cy.Chunk, expr: *ir.Expr) bool {
    var cur = expr;
    var through_ref = false;
    while (true) {
        if (isRef(cur.type)) through_ref = true;
        switch (cur.code) {
            .field => cur = cur.cast(.field).rec,
            .deref => cur = cur.cast(.deref).expr,
            .unwrap_nz => cur = cur.cast(.unwrap_nz).option,
            .unwrap_addr => cur = cur.cast(.unwrap_addr).choice,
            .address_of => cur = cur.cast(.address_of).expr,
            .bitcast => cur = cur.cast(.bitcast).expr,
            .case => cur = cur.cast(.case).child,
            .call => {
                const call = cur.cast(.call);
                if (call.numArgs == 0 or call.func.sig.scope_param_idx != 0) return false;
                if (through_ref and builtinIndex(c, call.func)) {
                    for (call.args[1..call.numArgs]) |key| {
                        if (key.type.isManaged() and !key.type.lentByCaller() and !isConst(key) and copiedKey(key) == null) return true;
                        if (sema_move.lentKeyToHold(c, key)) return true;
                    }
                }
                cur = call.args[0];
            },
            else => return false,
        }
    }
}

/// The hidden local of a key that each read of a path copies (`@copy(&_key)`, `sema_move.holdPlaceKeys`).
fn copiedKey(arg: *ir.Expr) ?*ir.Expr {
    if (arg.code != .call) return null;
    const call = arg.cast(.call);
    if (call.numArgs != 1 or call.args[0].code != .address_of or !std.mem.eql(u8, call.func.name(), "@copy")) return null;
    const src = call.args[0].cast(.address_of).expr;
    return if (src.code == .local) src else null;
}

/// A copy of the path of fields that `anchorOf` returned.
fn clonePlace(c: *cy.Chunk, expr: *ir.Expr) !*ir.Expr {
    return clonePlace2(c, expr, false);
}

/// `clonePlace`. With `unsubst`, a pointer that `holdPointer` moved into a hidden local of the statement is read
/// from its original place instead of from that local (`Chunk.alias_ptr_subst`).
fn clonePlace2(c: *cy.Chunk, expr: *ir.Expr, unsubst: bool) anyerror!*ir.Expr {
    const node = expr.node;
    return switch (expr.code) {
        .local => {
            if (unsubst) {
                for (c.alias_ptr_subst.items) |sub| {
                    if (sub.local == expr) return clonePlace2(c, sub.orig, true);
                }
            }
            return c.ir.newExpr(.local, expr.type, node, .{ .id = expr.cast(.local).id });
        },
        .global => c.ir.newExpr(.global, expr.type, node, .{ .sym = expr.cast(.global).sym }),
        .captured => c.ir.newExpr(.captured, expr.type, node, .{ .idx = expr.cast(.captured).idx }),
        .field => {
            var data = expr.cast(.field).*;
            data.rec = try clonePlace2(c, data.rec, unsubst);
            return c.ir.newExpr(.field, expr.type, node, data);
        },
        .deref => c.ir.newExpr(.deref, expr.type, node, .{ .expr = try clonePlace2(c, expr.cast(.deref).expr, unsubst) }),
        .unwrap_nz => c.ir.newExpr(.unwrap_nz, expr.type, node, .{ .option = try clonePlace2(c, expr.cast(.unwrap_nz).option, unsubst) }),
        .unwrap_addr => c.ir.newExpr(.unwrap_addr, expr.type, node, .{
            .choice = try clonePlace2(c, expr.cast(.unwrap_addr).choice, unsubst),
            .tag = expr.cast(.unwrap_addr).tag,
        }),
        .address_of => c.ir.newExpr(.address_of, expr.type, node, .{ .expr = try clonePlace2(c, expr.cast(.address_of).expr, unsubst) }),
        .call => {
            // An element of a list or a map in a `plainPath` (`gob(&es[0])`, `gob(&m['a'])`).
            var data = expr.cast(.call).*;
            if (!builtinIndex(c, data.func)) return error.Unexpected;
            const args = try c.ir.allocArray(*ir.Expr, data.numArgs);
            for (args, data.args[0..data.numArgs]) |*arg, src| {
                arg.* = switch (src.code) {
                    .const8, .const16, .const32, .const64, .string => src,
                    else => if (copiedKey(src) != null) try cloneCopiedKey(c, src) else try clonePlace2(c, src, unsubst),
                };
            }
            data.args = args.ptr;
            return c.ir.newExpr(.call, expr.type, node, data);
        },
        else => error.Unexpected,
    };
}

/// Another copy of the key that `copiedKey` found.
fn cloneCopiedKey(c: *cy.Chunk, arg: *ir.Expr) !*ir.Expr {
    const key = try clonePlace(c, copiedKey(arg).?);
    var data = arg.cast(.call).*;
    const args = try c.ir.allocArray(*ir.Expr, 1);
    args[0] = try c.ir.newExpr(.address_of, data.args[0].type, data.args[0].node, .{ .expr = key });
    data.args = args.ptr;
    return c.ir.newExpr(.call, arg.type, arg.node, data);
}

/// The address and the size of `anchor` as arguments of `@borrow_mark` and `@borrow_check`.
fn rangeArgs(c: *cy.Chunk, anchor: *ir.Expr, node: *ast.Node) ![2]*ir.Expr {
    const ptr_t = try sema.getPtrType(c, anchor.type);
    const addr = try sema_expr.semaAddressOf(c, sema.ExprResult.init2(try clonePlace(c, anchor)), ptr_t, node);
    const addr_int = try sema_expr.sema_bitcast_nocheck(c, addr, c.sema.i64_t, node);
    const size = try sema_lit.semaConst(c, @max(anchor.type.size(), 1), c.sema.i64_t, node);
    return .{ addr_int.ir, size.ir };
}

/// Finds the method call of a trait object that the place is read through (`&d.fst().*`, `&d.items()[0]`), when the
/// call borrows the object (`scopeReceiver`). Such an object cannot be marked.
fn traitCallUnder(c: *cy.Chunk, place: *ir.Expr) !?ScopeReceiver {
    var cur = place;
    var depth: usize = 0;
    while (depth < 32) : (depth += 1) {
        cur = substOrig(c, cur);
        switch (cur.code) {
            .field => cur = cur.cast(.field).rec,
            .unwrap_nz => cur = cur.cast(.unwrap_nz).option,
            .unwrap_addr => cur = cur.cast(.unwrap_addr).choice,
            .address_of => cur = cur.cast(.address_of).expr,
            .deref => {
                const inner = cur.cast(.deref).expr;
                // An element (`@index_addr(span, i)`): its container.
                if (inner.code == .call and inner.cast(.call).numArgs > 0) {
                    cur = inner.cast(.call).args[0];
                } else cur = inner;
            },
            .call_trait => {
                const rec = (try scopeReceiver(c, cur)) orelse return null;
                return if (rec.trait) rec else null;
            },
            else => return null,
        }
    }
    return null;
}

/// The `scope` call that the place is read through. The place borrows what the call borrows. The call is in the path
/// itself (`&hh.fst().*`, `&hh.efst().name`), or a hidden local of the statement holds its result (`&hh.items()[0]`
/// reads `@index_addr(&_temp, 0).*`, `Chunk.alias_temp_src`).
fn tempCallUnder(c: *cy.Chunk, place: *ir.Expr) ?*ir.Expr {
    var declared = false;
    return tempCallUnder2(c, place, &declared);
}

/// `tempCallUnder`. Sets `declared` when the call is in the initializer of a hidden local (`BorrowedPlace.declared`).
fn tempCallUnder2(c: *cy.Chunk, place: *ir.Expr, declared: *bool) ?*ir.Expr {
    var cur = place;
    // The loop has no limit. The path is a finite tree, and a place that is not followed to its end would not be
    // checked.
    while (true) {
        const orig = substOrig(c, cur);
        if (orig != cur) declared.* = true;
        cur = orig;
        switch (cur.code) {
            .field => cur = cur.cast(.field).rec,
            .unwrap_nz => cur = cur.cast(.unwrap_nz).option,
            .unwrap_addr => cur = cur.cast(.unwrap_addr).choice,
            .address_of => cur = cur.cast(.address_of).expr,
            .deref => cur = cur.cast(.deref).expr,
            // The payload of a result (`d.res()!`, N-161).
            .case => cur = cur.cast(.case).child,
            .call_trait => return if (cur.type.info.borrow_only) cur else null,
            .call => {
                const call = cur.cast(.call);
                if (call.numArgs == 0) return null;
                // An element of a builtin container (`xs[0]`, `sp[0]`): the container.
                if (builtinIndex(c, call.func)) {
                    cur = call.args[0];
                    continue;
                }
                const idx = call.func.sig.scope_param_idx;
                if (idx != cy.NullU8 and idx < call.numArgs and cur.type.info.borrow_only) return cur;
                cur = call.args[0];
            },
            .local => {
                const src = tempSrc(c, cur) orelse return null;
                declared.* = true;
                if (src.code == .call or src.code == .call_trait) return src;
                // A copy of another hidden local, a part of one, or a borrow of the one that holds a result.
                cur = src;
            },
            else => return null,
        }
    }
}

/// The `scope` call whose result the hidden local `local` of the statement holds, or the hidden local that it copies
/// (`Chunk.alias_temp_src`).
pub fn tempCallOf(c: *cy.Chunk, local: *ir.Expr) ?*ir.Expr {
    return tempSrc(c, local);
}

/// The `scope` argument whose borrow the result of `call` is, or null.
fn scopeArgOf(call: *ir.Expr) ?*ir.Expr {
    if (call.code == .call_trait) {
        const c_ = call.cast(.call_trait);
        if (c_.scope_idx == cy.NullU8 or c_.scope_idx == 0) return c_.trait;
        return if (c_.scope_idx < c_.nargs) c_.args[c_.scope_idx] else null;
    }
    const c_ = call.cast(.call);
    const idx = c_.func.sig.scope_param_idx;
    return if (idx != cy.NullU8 and idx < c_.numArgs) c_.args[idx] else null;
}

/// The innermost `scope` call that the borrow `expr` is the result of, or is read out of (`l.span()`, `d.res()![0]`).
/// It is returned as a value that borrows from the local it reads. Null when there is no such call or it reads no
/// local.
pub fn scopeCallSource(c: *cy.Chunk, expr: *ir.Expr) ?sema.ExprResult {
    var cur = expr;
    var last: ?*ir.Expr = null;
    while (tempCallUnder(c, cur)) |call| {
        last = call;
        cur = scopeArgOf(call) orelse break;
    }
    const id = sourceLocal(c, cur) orelse return null;
    var res = sema.ExprResult.init2(last orelse return null);
    res.data.value.parent_local = id;
    return res;
}

/// Whether `call` converts its argument to an option (`?&str(x)`).
pub fn isOptionInit(c: *cy.Chunk, expr: *ir.Expr) bool {
    if (expr.code != .call) return false;
    const call = expr.cast(.call);
    return call.numArgs == 1 and call.args[0].code == .init and call.args[0].type.kind() == .option and
        builtinFunc(c, call.func, "@init");
}

/// Whether `call` is the `@index_addr` of `Span`, whose `Ptr[T]` points where the span points.
pub fn isSpanIndex(c: *cy.Chunk, expr: *ir.Expr) bool {
    if (expr.code != .call or !expr.type.isPointer()) return false;
    const call = expr.cast(.call);
    if (!builtinIndex(c, call.func) or call.numArgs == 0) return false;
    const rec_t = call.args[0].type.getRefLikeChild() orelse call.args[0].type;
    return sema.isSpanLike(c, rec_t);
}

/// The call that the hidden local `local` holds the result of (`Chunk.alias_temp_src`).
fn tempSrc(c: *cy.Chunk, local: *ir.Expr) ?*ir.Expr {
    for (c.alias_temp_src.items) |sub| {
        if (sub.local == local) return sub.orig;
    }
    return null;
}

/// The text of a place for a message: the source without a `&` or `&&`.
/// The text of a write for `@borrow_check`: `placeText`, after a byte 1 when the written value owns no memory, so the
/// panic says that a borrow would point to the payload of another case rather than to freed memory (`isBorrowMarked`,
/// `core.zig` `borrowCheck2`).
fn writeText(c: *cy.Chunk, t: *cy.Type, node: *ast.Node) ![]const u8 {
    const text = placeText(c, node);
    if (t.isManaged()) return text;
    // The string literal points into it (`ast.strs` is freed with the source).
    const marked = try std.mem.concat(c.alloc, u8, &.{ "\x01", text });
    c.parser.ast.strs.append(c.alloc, marked) catch |err| {
        c.alloc.free(marked);
        return err;
    };
    return marked;
}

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
/// while the call runs. `callee` is null for a call of a function value.
/// A builtin function that runs no code of the program cannot change the place by another name, so its call marks
/// nothing. An exclusive borrow given to it is the change itself and is checked like an assignment.
pub fn markCallArgs(c: *cy.Chunk, callee: ?*cy.Func, params: []const sema.FuncParam, scope_param: u8, args: []*ir.Expr,
    nodes: []const *ast.Node, seqs: []const ArgSeq, skip: []const bool) !void {
    const script_: bool = callMayRunScript(c, callee, args, skip);
    // The calls that the arguments made, before the marks below add their own (`markBranchArg`).
    const calls_end = c.ir.call_count;
    const code_calls_end = c.ir.code_call_count;
    // The destructors of the temporaries (`@destruct`) run when the statement ends. A hook that the program defines
    // (`C(5)` of its `@init`) is a function like another.
    const hook = if (callee) |f| std.mem.startsWith(u8, f.name(), "@") and !definedByProgram(c, f) else false;
    if (c.alias_created.items.len > 0) {
        // These builtin calls run code of the program, which can change a place that the statement borrowed before:
        // - looking for an entry of a map (`m[K{..}]`): the `hash` and `==` of its key
        // - the `==` of an option or a struct (`@eq`): the `==` of its parts
        // - `str(x)`: the `text` of a `Display`
        // - `Set[K]{..}`: the `hash` of `K`
        // An access (`xs[0]`) runs no such code, except that of the map.
        const entry = if (callee) |f| cy.sema_call.mapEntryRunsScript(f) else false;
        if (!hook) {
            try noteCallOfCreated(c, callee, scope_param, args, skip, script_ or entry);
        } else if (!std.mem.eql(u8, callee.?.name(), "@destruct")) {
            try checkArgsUnmarkedLater(c, args, skip);
            if (entry or builtinHookRunsScript(c, callee.?, args)) try noteScriptCall(c, args, skip);
        }
    }
    // The pointers that `holdScopeRef` and the marks below hold (`holdPointer`) are found before the arguments, which are alive in the
    // cancel pads of their calls (N-250).
    const saved_pad_consumer = c.alias_pad_consumer;
    if (args.len > 0) c.alias_pad_consumer = try c.ir.newExpr(.init, c.sema.void_t, nodes[0], .{ .nargs = @intCast(args.len), .args = args.ptr });
    defer c.alias_pad_consumer = saved_pad_consumer;
    if (script_ and scope_param < args.len and !(scope_param < skip.len and skip[scope_param])) {
        try holdScopeKeys(c, &args[scope_param], nodes[scope_param]);
    }
    // `markTraitReceiver` holds the receiver of a trait method. Another `scope` argument (`s.sel(d)`) is held here.
    if (script_ and callee != null and (callee.?.type != .trait or scope_param != 0) and callee.?.sig.ret.info.borrow_only and
        scope_param < args.len and scope_param < params.len and !(scope_param < skip.len and skip[scope_param]))
    {
        try holdScopeRef(c, &args[scope_param], params[scope_param].get_type(), nodes[scope_param]);
    }
    var script: ?bool = script_;
    const key = @intFromPtr(args.ptr);
    const args_checked = script_ and try checkArgBorrows(c, params, args, nodes, seqs, skip, key);
    // The shared borrows into the elements of managed slices, marked after the checks of the exclusive arguments. The
    // arguments are compared with each other by `checkArgBorrows`.
    var slice_args: std.ArrayListUnmanaged(SliceArg) = .empty;
    defer slice_args.deinit(c.alloc);
    // The exclusive borrows of elements, whose outer lists are marked (`markExArgOuter`, N-354).
    var ex_slice_args: std.ArrayListUnmanaged(struct { place: *ir.Expr, node: *ast.Node, idx: usize }) = .empty;
    defer ex_slice_args.deinit(c.alloc);
    // The branch expressions passed as shared borrows, marked with `slice_args` (`markBranchArg`, N-234).
    var branch_args: std.ArrayListUnmanaged(struct { arg: *ir.Expr, node: *ast.Node, idx: usize }) = .empty;
    defer branch_args.deinit(c.alloc);
    // The index comes from the signature, since a call of a function value (`f := id`, `f(&h.m.*)`) has no callee.
    const scope_idx: usize = scope_param;
    for (args, nodes, 0..) |*arg_slot, node, i| {
        if (i < skip.len and skip[i]) continue;
        if (i >= params.len) break;
        if (i == 0 and arg_slot.*.type.kind() == .ref_trait and callee != null and callee.?.type == .trait) {
            try markTraitReceiver(c, callee.?.sig.ret, args, node);
            continue;
        }
        var slot = arg_slot;
        // A borrow given as a trait object (`f(&h.*)` for `d &Dyn[T]`) is a borrow of the same place.
        const dyn = params[i].get_type().kind() == .borrow_trait and slot.*.code == .trait;
        if (dyn) slot = &slot.*.cast(.trait).ref;
        const arg = slot.*;
        // A borrow into a list or a map that a global holds can be read out of a hidden local
        // (`take(if (c) &G.xs[0] else ...)`, `take(G.get_or_put(k, v))`). No mark names the global then, and the callee
        // could change it (N-47).
        if (script_ and arg.type.info.borrow_only and cy.sema_borrow.borrowsIntoGlobalBufferByLocal(c, arg)) {
            return c.reportErrorFmt("`{}` takes a borrow into a list or a map of a global from an `if` or `switch` expression, `?else` or a call such as `G.get_or_put(k, v)`. The function that it is passed to can change the global and move what the borrow points to. Pass the place itself (`&G.xs[0]`, `&G[k]`), or copy the value.", &.{v(c.nodeString(node))}, node);
        }
        const ex = if (dyn) false else switch (params[i].get_type().kind()) {
            .borrow => false,
            .ex_borrow => true,
            else => {
                // A value that a `scope` call returned (`G.span()`, a span that `f(G)` lends) borrows the
                // receiver of that call. That call ended, but the call analyzed here holds the borrow.
                if (try scopeReceiver(c, arg)) |rec| {
                    if (script == null) script = callMayRunScript(c, callee, args, skip);
                    if (!script.?) continue;
                    if (rec.unheld) return reportUnheldRef(c, rec);
                    try markReceiver(c, rec, arg, node, key, i == scope_idx);
                    try addSpanSource(c, rec, arg, node, key, i, &slice_args);
                    continue;
                }
                // Borrows that a struct literal or an option holds (`usew(W{p: &m.*})`, `&m.*` for `n ?&M`, N-18).
                if (!script_) continue;
                try branch_args.append(c.alloc, .{ .arg = arg, .node = node, .idx = i });
                // What a `scope` call on a borrow returned, or a literal that holds such a result (`hv(V{r: t.fit()})`,
                // `hv(t.vw())` of `t &P`, N-353).
                if (i != scope_idx and arg.type.info.borrow_only) try markScopeResultLists(c, arg, null, null, node, key);
                var w: Wrapped = .{};
                defer w.places.deinit(c.alloc);
                if (arg.code == .call) {
                    // The argument points into a value that is given to `scope` calls by value (`VS{..}.sp[..]`, N-20).
                    const base = scopeValueBase(slot) orelse continue;
                    try wrappedPlaces(c, base, &w);
                } else try wrappedPlaces(c, slot, &w);
                for (w.places.items) |p| try markArg(c, p, node, key, i == scope_idx);
                // Borrows into the elements of lists in the value (`gv(V{r: &xs[0].ns[0]})`, N-363), as an argument `&p`.
                try addLiteralSlices(c, arg, node, i, &slice_args);
                continue;
            },
        };
        // The place: `h.xs` of `&h.xs`, or the target of a pointer that is lent as a borrow (`h.m()` of `h ^H`,
        // `f(h)` for `n &H`, which converts it).
        var ptr_slot: **ir.Expr = slot;
        if (arg.code == .bitcast and arg.cast(.bitcast).expr.type.isRefPointer()) ptr_slot = &arg.cast(.bitcast).expr;
        const from_ptr = ptr_slot.*.type.kind() == .pointer;
        // A borrow can be read out of a literal (`usem(W{p: &m.*}.p)`, N-19). It can also borrow a place that a literal
        // holds, or that the literal reaches through a borrow (`W{p: &m.*}.wfirst()`, `uses(&W{p: &m.*}.p.xs)`, N-20).
        // The borrows of the literal that the argument lends are marked.
        if (script_ and !from_ptr and arg.code != .local) {
            if (rootLocal(c, arg)) |root| try checkBranchArg(c, root);
            var w: Wrapped = .{};
            defer w.places.deinit(c.alloc);
            const lent_slot = if (arg.code == .address_of) lentTempSlot(c, &arg.cast(.address_of).expr, &w) else lentTempSlot(c, slot, &w);
            if (lent_slot) |lent| {
                try wrappedPlaces(c, lent, &w);
                for (w.places.items) |p| try markArg(c, p, node, key, i == scope_idx);
                // The borrows into the elements of lists that the literal holds (`V{r: &xs[0].ns[0]}.show()` of
                // `fn (&V) show()`, N-363), also from a branch.
                try addLiteralSlices(c, arg, node, i, &slice_args);
                // The branch borrows that the literal holds are shared whatever the receiver is (`fn (&&V) set()`).
                try branch_args.append(c.alloc, .{ .arg = arg, .node = node, .idx = i });
                continue;
            }
        }
        if (!from_ptr and arg.code != .address_of) {
            if (script_) try checkBranchArg(c, arg);
            if (script_ and !ex) try branch_args.append(c.alloc, .{ .arg = arg, .node = node, .idx = i });
            // For a borrow that a `scope` call returned (`use(first(&h), h)`), mark the places that the call borrows.
            if (try scopeReceiver(c, arg)) |rec| {
                if (script == null) script = callMayRunScript(c, callee, args, skip);
                if (!script.?) continue;
                if (rec.unheld) return reportUnheldRef(c, rec);
                try markReceiver(c, rec, arg, node, key, i == scope_idx);
                try addSpanSource(c, rec, arg, node, key, i, &slice_args);
            } else if (script_ and i != scope_idx) {
                // A call on a borrow (`hn(t.n0())` of `t &P`) has no receiver place. The lists behind the borrow are
                // marked as for a local that keeps the result (N-353).
                try markScopeResultLists(c, arg, null, if (arg.type.kind() == .ex_borrow) arg.type.getRefLikeChild() else null, node, key);
            }
            // A borrow read out of a literal (`gr(V{r: &xs[0].ns[0]}.r)`, N-363).
            if (script_) try addLiteralSlices(c, arg, node, i, &slice_args);
            continue;
        }
        // A receiver in a branch expression (`(if (k == 1) V{r: &xs[0].ns[0]} else V{r: &d}).show()`, also a part of it,
        // `(if ...).a.show()`): the borrows that the branches hold, as for a branch value given as an argument.
        if (script_ and !from_ptr) {
            if (placeLocalRoot(arg.cast(.address_of).expr)) |root| {
                // The receiver is a copy of the hidden local of the branch expression.
                if (branchLocalOf(c, root) != null) try branch_args.append(c.alloc, .{ .arg = arg, .node = node, .idx = i });
            }
        }
        if (script == null) script = callMayRunScript(c, callee, args, skip);
        // A place in a case element of a vector, found before `seqFlush` moves the argument into a hidden local (N-366).
        const vec_at = if (!from_ptr) vectorElemPlace(c, arg.cast(.address_of).expr) else null;
        // An argument after this one can replace the reference that holds the place and free its target (`R.s + f()` of
        // `R ^N`, `h.r.xs[0] = f(h)`, N-79). The arguments are then evaluated first, and the place is read after them.
        const changes = !c.place_trial and i + 1 < args.len and (findsPlace(callee) or !script.?) and
            argPointerMayChange(c, ptr_slot.*, from_ptr, seqs[i]);
        if (changes) try sema_move.seqFlush(c);
        if (!script.? and !ex) {
            // A later argument that `seqFlush` does not hold in a local (a borrow that a call returns) still runs in
            // the call, so the target is kept alive.
            if (changes and !findsPlace(callee)) {
                if (from_ptr) {
                    try holdPointer(c, ptr_slot, .initTemp(), node);
                } else _ = try anchorOf(c, arg.cast(.address_of).expr, .initTemp(), node);
            }
            continue;
        }
        var place: *ir.Expr = undefined;
        if (from_ptr) {
            try holdPointer(c, ptr_slot, .initTemp(), node);
            place = try c.ir.newExpr(.deref, ptr_slot.*.type.cast(.pointer).child_t, node, .{ .expr = ptr_slot.* });
        } else {
            place = arg.cast(.address_of).expr;
        }
        if (script.?) {
            // A callee that gets an element of a managed slice exclusively can replace what is in the element, so the
            // element must not be borrowed through a copy of the slice. This is checked once and not marked, because an
            // element receiver is common in loops (`xs[i].bump()`).
            if (ex and !args_checked) try checkSliceElemWrite(c, place, null, node);
            if (!from_ptr) try markPlacesUnder(c, place, node, key, i == scope_idx);
            try markArg(c, .{ .place = place, .ex = ex, .node = node, .vec_at = vec_at }, node, key, i == scope_idx);
            // A place read through what a `scope` call returned (`h(&t.fm().*)`, `h(&t.fit().ns[0])`, N-346).
            if (!from_ptr and i != scope_idx) try markScopeResultLists(c, place, null, if (ex) place.type else null, node, key);
            if (!ex and !from_ptr and (try sliceOfPlace(c, place)) != null) try slice_args.append(c.alloc, .{ .place = place, .node = node, .idx = i });
            if (ex and !from_ptr and (try sliceOfPlace(c, place)) != null) try ex_slice_args.append(c.alloc, .{ .place = place, .node = node, .idx = i });
        } else {
            // The builtin runs with its other arguments after the check, so only the marks on the way to the place
            // are passed (`OwnMarks`).
            try checkWriteAfter(c, place, node, c.alias_created.items.len);
        }
    }
    for (slice_args.items) |a| try markArgSlices(c, args[0..a.idx], a.place, a.node, key);
    for (ex_slice_args.items) |a| try markExArgOuter(c, args[0..a.idx], a.place, a.node, key);
    for (branch_args.items) |a| try markBranchArg(c, seqs[a.idx].calls != calls_end, code_calls_end, a.arg, a.node, key);
    if (!script_ and scope_idx < args.len and scope_idx < nodes.len) {
        if (callee) |func| {
            if (cy.sema_call.mapEntryRunsScript(func)) try markMapEntry(c, &args[scope_idx], nodes[scope_idx], key);
        }
    }
}

/// Checks the borrows that the arguments of a call hold against each other, when an argument gives the function
/// exclusive access. The function could otherwise free through a copy of a slice what another argument points to
/// (`show(&xs[1..2][0][0], &&xs[1])`, `ys := xs`, `show(&ys[1][0], &&xs[1])`, N-218). The borrow checker compares the
/// owners of the arguments, and a copy is an owner of its own.
///
/// 1. The borrows in each argument are collected (`ArgBorrow`), with the memory that they are in (`ArgRange`).
/// 2. Two borrows of which one is exclusive are compared with `@borrow_overlap` before the call. Only ranges whose
///    types can overlap are compared, so that a call such as `add(&xs[i], &&n)` costs nothing.
/// 3. A shared borrow of an element is marked while the call runs, when the target of an exclusive borrow can lead to
///    a slice of the same type (`f(&ys[0][0], &&w)` of a `w` that holds a copy of `ys`).
///
/// Most calls that borrow an element (`xs[i].get()`) have no exclusive argument and do nothing here, because a mark
/// costs more than a small method. Returns whether the exclusive arguments were checked against the marks.
fn checkArgBorrows(c: *cy.Chunk, params: []const sema.FuncParam, args: []*ir.Expr, nodes: []const *ast.Node, seqs: []const ArgSeq, skip: []const bool, key: usize) !bool {
    const n = @min(args.len, params.len, nodes.len, seqs.len);
    var has_ex = false;
    for (args[0..n], 0..) |arg, i| {
        if (i < skip.len and skip[i]) continue;
        switch (params[i].get_type().kind()) {
            .ex_borrow => has_ex = true,
            .borrow, .borrow_trait => {},
            else => if (arg.type.info.ex_borrow) {
                has_ex = true;
            },
        }
    }
    if (!has_ex) return false;

    var set: ArgBorrows = .{};
    defer set.deinit(c);
    var outer = sema_move.lateCode(c, seqStart(seqs));
    try set.collect(c, args[0..n], nodes[0..n], seqs[0..n], skip, outer);
    for (set.borrows.items) |*b| {
        if (b.unmarkable and exclusiveLeads(c, set.borrows.items, b.target_t)) {
            return c.reportErrorFmt("`{}` can point into a list behind a borrow that a vector, an option or a case holds in what it is lent, which the call cannot mark, and another argument of the call can free it. Pass the list itself and an index instead.", &.{v(placeText(c, b.node))}, b.node);
        }
    }
    if (!needsChecks(c, set.borrows.items)) return false;
    // The checks are statements before the call. They would move a later argument before an earlier one that cannot be
    // evaluated early (`link(first(&o), &&row, second(), &zs[0])`), so the call only gets the checks of `markCallArgs`.
    if (sema_move.flushReorders(c)) {
        // A borrow that the call must mark while it runs cannot be marked without the checks (N-372): refuse it.
        if (needsMarks(c, set.borrows.items)) |b| return reportUnmarked(c, b);
        return false;
    }
    if (c.ir.seq_pending > 0) {
        // The checks are statements before the call, so the arguments are evaluated first. Some are then read out of
        // hidden locals, and their paths cannot be changed any more (`ArgBorrow.early`).
        try sema_move.seqFlush(c);
        set.deinit(c);
        set = .{};
        // The code of an outer call's earlier arguments runs now, before the checks (`eat2(first(o), usr2(first(o),
        // p))`, N-372), unless an operand stays where it is.
        outer = sema_move.lateCode(c, seqStart(seqs));
        try set.collect(c, args[0..n], nodes[0..n], seqs[0..n], skip, outer);
    }
    // The arguments are evaluated, and they hold the indexes that a later one changed (`sema_move.holdLateValues`). A
    // local that one of them wrote (`f(next(&&i), &&xs[i])`) keeps its value from here on.
    const saved_writes = c.alias_stmt_local_writes;
    defer c.alias_stmt_local_writes = saved_writes;
    var writes = c.ir.local_writes.items.len;
    for (set.borrows.items) |*b| {
        if (b.after_code) |code| writes = @min(writes, code.from_writes);
    }
    c.alias_stmt_local_writes = @max(saved_writes, writes);

    // The marks of locals, loops and the calls up the stack.
    for (set.borrows.items) |*b| {
        if (!b.ex) continue;
        for (b.ranges.items) |r| {
            // The nearest slice, also when it holds the place only through a vector whose index cannot be read again
            // (`xs[0].v[idx[k % 2]]`). The check is then of the whole vector.
            if (r.slice == null or (!r.first and !canFree(b.target_t))) continue;
            if (b.branch) {
                try emitCheck(c, try rangeArgs(c, try derefOf(c, b.ptr orelse break, b.node), b.node), b.node);
            } else if (r.target) |target| {
                try checkSliceElemWrite(c, target, b.after_code, b.node);
            } else try checkSliceWrite(c, r.slice.?, b.node);
            break;
        }
    }

    for (set.borrows.items, 0..) |*b, i| {
        for (set.borrows.items[0..i]) |*a| {
            if (comparable(a, b)) try comparePair(c, a, b);
        }
    }

    // A mark ends after the call, so the call becomes a statement of its own (`endCallMarks`). It would then run before
    // an argument of an outer call that cannot be evaluated earlier (`eat(pick(&o), l.add(&xs[1][0]))`).
    if (outer != null) {
        if (needsMarks(c, set.borrows.items)) |b| return reportUnmarked(c, b);
        return true;
    }
    for (set.borrows.items) |*b| {
        // An exclusive borrow is compared with the others (`comparePair`), except what a `scope` call returns out of an
        // inner list, whose list the types do not tell: its target is marked like that of a shared one.
        if (b.ex and !b.scope_inner) continue;
        // The value of a branch is in its hidden local, which points to what the branch that ran gave: its target is
        // marked (N-372).
        if ((b.branch or b.mark_ptr) and b.scope_inner and exclusiveLeadsBut(c, set.borrows.items, b.target_t, b)) {
            if (b.ptr) |ptr| {
                c.mark_unchecked = true;
                defer c.mark_unchecked = false;
                const id = try mark(c, try derefOf(c, ptr, b.node), false, b.node, .initTemp());
                try c.call_marks.append(c.alloc, .{ .key = key, .id = id });
                continue;
            }
            return reportUnmarked(c, b);
        }
        for (b.ranges.items) |*r| {
            const slice = r.slice orelse continue;
            // What a `scope` call returns can point into an inner list whose type the slice does not tell.
            const inner = b.scope_inner and r.first and r.target != null and exclusiveLeadsBut(c, set.borrows.items, b.target_t, b);
            if (!inner and (b.ex or !exclusiveLeads(c, set.borrows.items, slice.type))) continue;
            // A mark that starts before the code of an earlier argument would forbid changes that are allowed there.
            // A branch value is marked by its places (`markBranchArg`), except a list of plain data behind a borrow that
            // a local holds (`ArgRange.plain`). Any other borrow that needs a mark and cannot have it is refused (N-372).
            const marked_elsewhere = b.branch and !r.plain;
            if (!steadyPath(c, b.after_code, slice)) {
                if (!marked_elsewhere) return reportUnmarkedPath(c, b);
                continue;
            }
            const kind = try readyRange(c, b, r);
            if (kind == .none and !marked_elsewhere) return reportUnmarkedPath(c, b);
            c.mark_unchecked = true;
            defer c.mark_unchecked = false;
            const id = switch (kind) {
                .none => continue,
                .target => try mark(c, r.target.?, false, b.node, .initTemp()),
                .buffer => try markSliceBuffer(c, slice, false, false, false, b.node, .initTemp()),
            };
            try c.call_marks.append(c.alloc, .{ .key = key, .id = id });
        }
    }
    return true;
}

/// A borrow that the call must mark while it runs cannot be marked (N-372).
fn reportUnmarked(c: *cy.Chunk, b: *const ArgBorrow) anyerror {
    return c.reportErrorFmt("`{}` can point into a list that another argument of the call can free. The mark that the call needs is a statement before it, which would run an argument before an earlier one that runs code. Evaluate the arguments that run code into locals before the call.", &.{v(placeText(c, b.node))}, b.node);
}

fn reportUnmarkedPath(c: *cy.Chunk, b: *const ArgBorrow) anyerror {
    return c.reportErrorFmt("`{}` can point into a list that another argument of the call can free, and the path to the list cannot be read again when the call runs, so the call cannot mark it. Keep the borrow in a local first.", &.{v(placeText(c, b.node))}, b.node);
}

/// The shared borrow of `borrows` that `checkArgBorrows` would mark while the call runs (its last loop), or null.
fn needsMarks(c: *cy.Chunk, borrows: []const ArgBorrow) ?*const ArgBorrow {
    for (borrows) |*b| {
        // What a `scope` call returns out of an inner list is marked once the arguments are evaluated, also an
        // exclusive borrow (`usrx(firstx(o), p)`, which another argument can free the same as a shared one).
        if (b.scope_inner and exclusiveLeadsBut(c, borrows, b.target_t, b)) return b;
        if (b.ex) continue;
        for (b.ranges.items) |r| {
            const slice = r.slice orelse continue;
            if (exclusiveLeads(c, borrows, slice.type)) return b;
        }
    }
    return null;
}

/// Whether `checkArgBorrows` has a check or a mark to write for `borrows`.
fn needsChecks(c: *cy.Chunk, borrows: []const ArgBorrow) bool {
    if (needsMarks(c, borrows) != null) return true;
    for (borrows, 0..) |*b, i| {
        for (b.ranges.items) |rb| {
            if (b.ex and rb.slice != null and (rb.first or canFree(b.target_t))) return true;
            if (!b.ex and rb.slice != null and exclusiveLeads(c, borrows, rb.slice.?.type)) return true;
            for (borrows[0..i]) |*a| {
                if (!comparable(a, b)) continue;
                for (a.ranges.items) |ra| {
                    if ((ra.first or rb.first) and mayOverlap(c, ra.type, rb.type)) return true;
                }
            }
        }
    }
    return false;
}

/// Whether a change through one of the two borrows can free what the other one points to. A change of a number frees
/// nothing.
fn comparable(a: *const ArgBorrow, b: *const ArgBorrow) bool {
    return (a.ex and canFree(a.target_t)) or (b.ex and canFree(b.target_t));
}

/// The borrows that the arguments of a call hold (`checkArgBorrows`).
const ArgBorrows = struct {
    borrows: std.ArrayListUnmanaged(ArgBorrow) = .empty,

    fn collect(self: *ArgBorrows, c: *cy.Chunk, args: []const *ir.Expr, nodes: []const *ast.Node, seqs: []const ArgSeq, skip: []const bool,
        outer: ?CodeEnd) !void {
        var after_code = outer;
        for (args, nodes, seqs, 0..) |arg, node, seq, i| {
            if (i < skip.len and skip[i]) continue;
            const start = self.borrows.items.len;
            try collectArgBorrows(c, self, arg, node, false, 0);
            for (self.borrows.items[start..]) |*b| {
                if (b.after_code == null) b.after_code = after_code;
            }
            if (!runsCode(c, arg)) continue;
            if (after_code == null) {
                // The arguments before the first one that runs code are evaluated before the checks.
                after_code = if (i > 0) .{ .from_writes = seqs[i - 1].writes, .from_borrows = seqs[i - 1].borrows } else
                    sema_move.codeAfter(c, seqStart(seqs));
            }
            after_code.?.writes = seq.writes;
            after_code.?.borrows = seq.borrows;
        }
    }

    /// Moves `b` into the set. Its ranges then belong to the set, also when the caller fails later.
    fn add(self: *ArgBorrows, c: *cy.Chunk, b: *ArgBorrow) !void {
        try self.borrows.append(c.alloc, b.*);
        b.ranges = .empty;
    }

    fn deinit(self: *ArgBorrows, c: *cy.Chunk) void {
        for (self.borrows.items) |*b| b.ranges.deinit(c.alloc);
        self.borrows.deinit(c.alloc);
    }
};

/// A borrow in an argument: the argument itself, or a part of a value that it gives.
const ArgBorrow = struct {
    ex: bool,
    node: *ast.Node,
    /// The type of the borrowed place.
    target_t: *cy.Type,
    /// An expression of the borrow that can be read again, or null.
    ptr: ?*ir.Expr = null,
    /// The value of an `if` or `switch` expression. A path of one of its branches is not read, since an index in it can
    /// be out of bounds when the other branch was taken.
    branch: bool = false,
    /// The place was evaluated in a statement before the call, so its indexes cannot be held in locals.
    early: bool = false,
    /// An argument before this one runs code of the program (`f(at(&&xs, 1), &ys[0])`). The checks are statements before
    /// the call, so they run before that code (`steadyPath`). The argument can also be one of an outer call. The value is
    /// where the last such argument ends.
    after_code: ?CodeEnd = null,
    ranges: std.ArrayListUnmanaged(ArgRange) = .empty,
    /// The borrow is what a `scope` call returns, which can point into a list inside an element of a list that it is
    /// lent (`usr(first(o), p)`, `scopeResultCalls`). Its target is marked while the call runs when an exclusive
    /// argument can lead to such a list (N-370).
    scope_inner: bool = false,
    /// What a `scope` call is lent holds a borrow in a vector, an option or a case (`B{v [2]&[]int}`), or past the depth,
    /// whose list cannot be named as a place to mark (`addPlainSlicesIn`, N-372). The call is refused when an exclusive
    /// argument can lead to its target.
    unmarkable: bool = false,
    /// A `scope_inner` borrow whose ranges do not name the place: its target is marked through `ptr`, as for a branch
    /// value (`(if (c) W{r: first(o)} else ...).r`).
    mark_ptr: bool = false,
};

/// The entries of `ir.Buffer.local_writes` and `borrow_roots` that expressions which run code of the program added. The
/// code can change what they name. The default is everything that the statement added so far.
pub const CodeEnd = struct {
    writes: u32 = std.math.maxInt(u32),
    borrows: u32 = std.math.maxInt(u32),
    from_writes: u32 = 0,
    from_borrows: u32 = 0,

    fn writesOf(self: CodeEnd, c: *cy.Chunk) []const u8 {
        return since(c.ir.local_writes.items, @max(self.from_writes, c.alias_stmt_local_writes), self.writes);
    }

    fn borrowsOf(self: CodeEnd, c: *cy.Chunk) []const ir.BorrowRoot {
        return since(c.ir.borrow_roots.items, @max(self.from_borrows, c.alias_stmt_borrow_roots), self.borrows);
    }
};

/// Memory that a borrow depends on.
const ArgRange = struct {
    /// The place in the elements of `slice`, or the target of `ArgBorrow.ptr`. Null for any element of `slice`.
    target: ?*ir.Expr,
    slice: ?*ir.Expr,
    type: *cy.Type,
    /// The borrowed place, and not a slice that holds it.
    first: bool,
    /// How the range is read (`readyRange`).
    kind: ?RangeKind = null,
    /// A list of plain data behind a borrow that a local holds (`addPlainList`). `markBranchArg` does not mark it, so a
    /// branch value marks it here or is refused.
    plain: bool = false,
};

const RangeKind = enum { none, target, buffer };

/// Adds to `set` the borrows that the value `expr` holds. With `early`, the value was evaluated in a statement before.
fn collectArgBorrows(c: *cy.Chunk, set: *ArgBorrows, expr: *ir.Expr, node: *ast.Node, early: bool, depth: usize) anyerror!void {
    if (!expr.type.info.borrow_only or depth > 12) return;
    switch (expr.code) {
        .trait => return collectArgBorrows(c, set, expr.cast(.trait).ref, node, early, depth + 1),
        .init => {
            const init = expr.cast(.init);
            var after_code = false;
            for (init.args[0..init.nargs]) |part| {
                const start = set.borrows.items.len;
                try collectArgBorrows(c, set, part, part.node, early, depth + 1);
                // The code of a part before this one can change any local that the statement writes.
                if (after_code) for (set.borrows.items[start..]) |*b| {
                    b.after_code = .{};
                };
                if (runsCode(c, part)) after_code = true;
            }
            return;
        },
        .init_case => return collectArgBorrows(c, set, expr.cast(.init_case).child, node, early, depth + 1),
        .lift => return collectArgBorrows(c, set, expr.cast(.lift).child, node, early, depth + 1),
        .address_of => {
            const place = expr.cast(.address_of).expr;
            // A borrow of a literal that holds borrows (`&P{o: &xs[0]}`), or of a place behind one of them.
            var w: Wrapped = .{};
            defer w.places.deinit(c.alloc);
            if (lentTempSlot(c, &expr.cast(.address_of).expr, &w)) |part| {
                return collectArgBorrows(c, set, part.*, node, early or w.in_local, depth + 1);
            }
            var b = ArgBorrow{ .ex = expr.type.kind() == .ex_borrow, .node = expr.node, .target_t = place.type, .early = early };
            errdefer b.ranges.deinit(c.alloc);
            try addPlaceRanges(c, &b, place, true);
            // For an element of the span that a `scope` call returned (`&items(&rs)[0]`), what the call borrows.
            if (tempCallUnder(c, place)) |call| try addCallRanges(c, &b, call, depth);
            try set.add(c, &b);
            return collectHeldBorrows(c, set, place, node, b.ex, depth + 1);
        },
        .local => if (hiddenLocalDecl(c, expr)) |stmt| {
            const start = set.borrows.items.len;
            if (stmt.cast(.declare_local).init) |init| {
                // An argument that was evaluated before a later one (`seqFlush`).
                try collectEarly(c, set, init, expr, node, depth + 1);
                if (set.borrows.items.len > start) return;
            } else return collectBranch(c, set, expr, node, depth);
        },
        .call, .call_trait => {
            if (expr.code == .call) {
                const call = expr.cast(.call);
                if (call.numArgs == 1 and call.args[0].code == .init and call.args[0].type.kind() == .option) {
                    return collectArgBorrows(c, set, call.args[0], node, early, depth + 1);
                }
            }
            const target_t = expr.type.getRefLikeChild() orelse expr.type;
            var b = ArgBorrow{ .ex = expr.type.info.ex_borrow, .node = node, .target_t = target_t, .early = early };
            errdefer b.ranges.deinit(c.alloc);
            try addCallRanges(c, &b, expr, depth);
            b.scope_inner = try reachesInner(c, expr);
            return set.add(c, &b);
        },
        .field, .deref, .unwrap_nz => {
            // A borrow read out of a literal (`W{p: &xs[0]}.p`) or out of what a `scope` call returned (`mk(&xs).p`).
            var w: Wrapped = .{};
            defer w.places.deinit(c.alloc);
            var slot = expr;
            if (tempSlot(c, &slot, &w)) |part| return collectArgBorrows(c, set, part.*, node, early or w.in_local, depth + 1);
            if (tempCallUnder(c, expr)) |call| {
                const target_t = expr.type.getRefLikeChild() orelse expr.type;
                var b = ArgBorrow{ .ex = expr.type.info.ex_borrow, .node = node, .target_t = target_t, .early = early };
                errdefer b.ranges.deinit(c.alloc);
                try addCallRanges(c, &b, call, depth);
                b.scope_inner = try reachesInner(c, expr);
                return set.add(c, &b);
            }
        },
        else => {},
    }
    if (!readsTwice(c, expr)) {
        // A borrow read out of the value of a branch expression (`(if (c) W{r: &q.*[0]} else ...).r`) can point into a
        // list of plain data behind a borrow that a local holds (N-372).
        if (!isBorrowType(expr.type)) return;
        var b = ArgBorrow{ .ex = expr.type.kind() == .ex_borrow, .node = node, .target_t = expr.type.getRefLikeChild().?, .early = early };
        errdefer b.ranges.deinit(c.alloc);
        try walkBranchPlain(c, expr, .{ .arg = &b }, false, 0);
        // What a `scope` call of a branch returns, read out of the value (no pointer to mark it through: refused when
        // it needs a mark, `reportUnmarked`).
        b.scope_inner = try reachesInner(c, expr);
        b.mark_ptr = b.scope_inner;
        if (b.ranges.items.len == 0 and !b.unmarkable and !b.scope_inner) {
            b.ranges.deinit(c.alloc);
            return;
        }
        return set.add(c, &b);
    }
    if (!isBorrowType(expr.type)) return collectHeldBorrows(c, set, expr, node, true, depth + 1);
    // A borrow that the function got itself, or that a local or a field holds.
    var b = ArgBorrow{ .ex = expr.type.kind() == .ex_borrow, .node = node, .target_t = expr.type.getRefLikeChild().? };
    errdefer b.ranges.deinit(c.alloc);
    try setPointer(c, &b, expr);
    try walkBranchPlain(c, expr, .{ .arg = &b }, false, 0);
    // A borrow read out of the value of a branch whose branches are `scope` results (`(if (c) W{r: first(o)} ...).r`).
    if (branchLocalUnder(c, expr) != null and try reachesInner(c, expr)) {
        b.scope_inner = true;
        b.mark_ptr = true;
    }
    try set.add(c, &b);
    const target = try derefOf(c, expr, node);
    return collectHeldBorrows(c, set, target, node, b.ex, depth + 1);
}

/// Whether the borrow `expr` can be what a `scope` call returns from a list inside an element of a list that it is lent
/// (`scopeResultCalls`).
fn reachesInner(c: *cy.Chunk, expr: *ir.Expr) !bool {
    if (!isBorrowType(expr.type)) return false;
    var found: ScopeResults = .{};
    defer found.deinit(c.alloc);
    try scopeResultCalls(c, expr, expr.type, false, 0, &found);
    return found.calls.items.len > 0 or (found.unjudged and found.passed.items.len > 0);
}

/// Adds the borrows of the value `init`, which a statement before the call stored in the place `at`. The place gives
/// their pointers.
fn collectEarly(c: *cy.Chunk, set: *ArgBorrows, init: *ir.Expr, at: *ir.Expr, node: *ast.Node, depth: usize) anyerror!void {
    if (!init.type.info.borrow_only) return;
    if (init.code == .init and init.type.kind() == .struct_t) {
        const parts = init.cast(.init);
        for (parts.args[0..parts.nargs], 0..) |part, i| {
            const field = try c.ir.newExpr(.field, part.type, node, .{ .rec = at, .idx = @intCast(i) });
            try collectEarly(c, set, part, field, part.node, depth + 1);
        }
        return;
    }
    const start = set.borrows.items.len;
    try collectArgBorrows(c, set, init, node, true, depth);
    if (!isBorrowType(init.type)) return;
    for (set.borrows.items[start..]) |*b| {
        if (b.ptr == null and b.target_t == init.type.getRefLikeChild()) try setPointer(c, b, at);
    }
}

/// Adds the borrows in the fields of the struct at `place` (`l.p` of `&&l`, `l L`). A `&&T` behind a shared borrow
/// gives no exclusive access.
fn collectHeldBorrows(c: *cy.Chunk, set: *ArgBorrows, place: *ir.Expr, node: *ast.Node, ex: bool, depth: usize) !void {
    if (!place.type.info.borrow_only or place.type.kind() != .struct_t or depth > 6) return;
    if (!readsTwice(c, place)) return;
    for (place.type.fields() orelse return, 0..) |f, i| {
        if (!f.type.info.borrow_only) continue;
        const field = try c.ir.newExpr(.field, f.type, node, .{ .rec = place, .idx = @intCast(i) });
        const start = set.borrows.items.len;
        try collectArgBorrows(c, set, field, node, false, depth + 1);
        if (!ex) {
            for (set.borrows.items[start..]) |*b| b.ex = false;
        }
    }
}

/// Adds the borrows of the hidden local `local` that holds the value of an `if` or `switch` expression. The local tells
/// the place. The slices on the way to it come from the borrows that the statement wrote.
fn collectBranch(c: *cy.Chunk, set: *ArgBorrows, local: *ir.Expr, node: *ast.Node, depth: usize) !void {
    const proc = c.semaProcs.items.len;
    const is_borrow = isBorrowType(local.type);
    var b = ArgBorrow{
        .ex = local.type.info.ex_borrow,
        .node = node,
        .target_t = local.type.getRefLikeChild() orelse local.type,
        .branch = true,
    };
    errdefer b.ranges.deinit(c.alloc);
    var places: std.ArrayListUnmanaged(BorrowedPlace) = .empty;
    defer places.deinit(c.alloc);
    // Only the borrows of its own branches, and not those of the other arguments.
    const created = (hiddenLocalVar(c, local) orelse return).inner.local.branch_created;
    const items = c.alias_created.items;
    for (items[@min(created[0], items.len)..@min(created[1], items.len)]) |e| {
        if (e.proc != proc or !e.slice or e.arg_only or e.call_only) continue;
        if (is_borrow and e.expr.type.info.ex_borrow != b.ex) continue;
        try collectSlicePlaces(c, e.expr, &places);
    }
    for (places.items) |p| {
        // A vector that a `scope` call is lent is marked by the local that keeps the borrow (`holdVectorElem`).
        if (p.vec and p.elems) continue;
        if (p.elems) {
            try addRange(c, &b, .{ .target = null, .slice = p.place, .type = elemType(p.place), .first = true });
            try addPlaceRanges(c, &b, p.place, false);
        } else try addPlaceRanges(c, &b, p.place, true);
    }
    // A borrow of an element of a list of plain data behind a borrow that a local holds (`&q.*[0]` of `q := &o.*[1]`,
    // N-372) is no place in the elements of a list (`noteBorrowExpr`): the list is found from the values of the branches.
    try walkBranchPlain(c, local, .{ .arg = &b }, false, 0);
    if (is_borrow) try setPointer(c, &b, local);
    // A branch that gives what a `scope` call returns out of an inner list (`if (c) first(o) else first(o)`, N-372).
    if (is_borrow) b.scope_inner = try reachesInner(c, local);
    try set.add(c, &b);
    if (!is_borrow) try collectHeldBorrows(c, set, local, node, true, depth + 1);
}

/// Sets the pointer of `b`, which gives the range of its target. It replaces the ranges that were found for the target.
fn setPointer(c: *cy.Chunk, b: *ArgBorrow, ptr: *ir.Expr) !void {
    b.ptr = ptr;
    const target = try derefOf(c, ptr, b.node);
    var slice: ?*ir.Expr = null;
    var i: usize = b.ranges.items.len;
    while (i > 0) {
        i -= 1;
        if (!b.ranges.items[i].first) continue;
        slice = b.ranges.orderedRemove(i).slice;
    }
    try b.ranges.insert(c.alloc, 0, .{ .target = target, .slice = slice, .type = target.type, .first = true });
}

fn derefOf(c: *cy.Chunk, ptr: *ir.Expr, node: *ast.Node) !*ir.Expr {
    return c.ir.newExpr(.deref, ptr.type.getRefLikeChild().?, node, .{ .expr = ptr });
}

fn elemType(slice: *ir.Expr) *cy.Type {
    return slice.type.sym().instance.?.params[0].asPtr(*cy.Type);
}

fn addRange(c: *cy.Chunk, b: *ArgBorrow, r: ArgRange) !void {
    try b.ranges.append(c.alloc, r);
}

/// Adds the ranges of the path to `place`: the place itself when it is in the elements of a managed slice, and each
/// slice on the way that is in the elements of another one (`ys[1]` of `ys[1][0]`). `first` is false when `place` holds
/// the borrowed place.
fn addPlaceRanges(c: *cy.Chunk, b: *ArgBorrow, place: *ir.Expr, first_: bool) !void {
    var first = first_;
    var cur = place;
    while (try nextSliceHop(c, cur)) |hop| {
        try addRange(c, b, .{ .target = hop.target, .slice = hop.slice, .type = hop.target.type, .first = first and hop.direct });
        first = false;
        cur = hop.slice;
    }
    // A place behind a borrow of the function (`self.out`), which another argument can also reach.
    if (first_ and b.ranges.items.len == 0 and behindBorrow(place) and readsTwice(c, place)) {
        try addRange(c, b, .{ .target = place, .slice = null, .type = place.type, .first = true });
    }
    // An element of a list of plain data behind a borrow that a local holds (`&q.*[0]` of `q := &o.*[1]`), which can be
    // an inner list of a list that another argument changes (N-372).
    if (first_) {
        if (try plainElemSlice(c, place)) |slice| try addPlainList(c, b, slice);
    }
}

/// Adds the list of plain data `slice` that the borrow `b` points into. A shared borrow marks its buffer during the
/// call. An exclusive one may write the elements, which a mark would forbid: the place of the list itself is compared
/// with the other arguments instead (`comparePair`), which finds an argument that can replace it.
/// Where `walkBranchPlain` puts what it finds: the ranges of an argument, or the places of a local that keeps the value.
const BranchPlainOut = union(enum) {
    arg: *ArgBorrow,
    places: *std.ArrayListUnmanaged(BorrowedPlace),
};

/// Finds the borrows of elements of lists of plain data behind a borrow that a local holds (`&q.*[0]` of
/// `q := &o.*[1]`) that the values of the branch expressions in `expr` give, also in a literal, a case, an option, a trait
/// object or a field read of one (`W{r: if ...}`, `C.a(&q.*[0])`, `(if ...).r`, N-372). Such a borrow is no place in the
/// elements of a list (`noteBorrowExpr`), so the branch has no record of it. `in_branch` tells that `expr` is a branch
/// value. A value that holds a borrow and that this does not follow, or one past the depth, makes an argument
/// `unmarkable` and a local an error.
fn walkBranchPlain(c: *cy.Chunk, expr: *ir.Expr, out: BranchPlainOut, in_branch: bool, depth: usize) !void {
    if (depth > 16) return branchPlainUnknown(c, expr, out, in_branch);
    switch (expr.code) {
        .lift => try walkBranchPlain(c, expr.cast(.lift).child, out, in_branch, depth + 1),
        .init_case => try walkBranchPlain(c, expr.cast(.init_case).child, out, in_branch, depth + 1),
        .case => try walkBranchPlain(c, expr.cast(.case).child, out, in_branch, depth + 1),
        .init => {
            const init = expr.cast(.init);
            for (init.args[0..init.nargs]) |a| try walkBranchPlain(c, a, out, in_branch, depth + 1);
        },
        .local => {
            if (branchLocal(c, expr)) |branch| {
                for (c.alias_branch_values.items[branch.values[0]..branch.values[1]]) |val| try walkBranchPlain(c, val, out, true, depth + 1);
            } else if (hiddenInit(c, expr)) |init| try walkBranchPlain(c, init, out, in_branch, depth + 1);
        },
        .trait => try walkBranchPlain(c, expr.cast(.trait).ref, out, in_branch, depth + 1),
        .field => try walkBranchPlain(c, expr.cast(.field).rec, out, in_branch, depth + 1),
        .deref => try walkBranchPlain(c, expr.cast(.deref).expr, out, in_branch, depth + 1),
        .unwrap_nz => try walkBranchPlain(c, expr.cast(.unwrap_nz).option, out, in_branch, depth + 1),
        .unwrap_addr => try walkBranchPlain(c, expr.cast(.unwrap_addr).choice, out, in_branch, depth + 1),
        .address_of => {
            const place = expr.cast(.address_of).expr;
            if (in_branch) {
                if (try plainElemSlice(c, place)) |slice| switch (out) {
                    .arg => |b| try addPlainList(c, b, slice),
                    // The mark only keeps the buffer of the list from being released (`check_free`), so it is shared:
                    // two exclusive marks of the branches (`if (k > 0) &&q.*[0] else &&q.*[1]`) would conflict, and one
                    // of a branch that did not run would forbid reads. One mark for each list.
                    .places => |places| {
                        for (places.items) |pl| {
                            const other = (try plainElemSlice(c, pl.place)) orelse continue;
                            if (samePath(other, slice)) break;
                        } else try places.append(c.alloc, .{ .place = place, .ex = false, .node = expr.node });
                    },
                };
            }
            switch (place.code) {
                .init, .local, .field, .deref, .unwrap_nz, .unwrap_addr, .case, .call => try walkBranchPlain(c, place, out, in_branch, depth + 1),
                else => {},
            }
        },
        .call => {
            const call = expr.cast(.call);
            if (definedByProgram(c, call.func)) {
                // What a `scope` function returns can point where its arguments do (`id(if (c) &q.*[0] else ...)`).
                if (scopeCalleeOf(c, expr) == null) return;
                for (call.args[0..call.numArgs]) |a| try walkBranchPlain(c, a, out, in_branch, depth + 1);
                return;
            }
            // An option of the value (`?&int` of `&q.*[0]`) or an element read of a list.
            if (call.numArgs == 1 and call.args[0].type.info.borrow_only) {
                try walkBranchPlain(c, call.args[0], out, in_branch, depth + 1);
            } else if (call.numArgs == 2 and std.mem.startsWith(u8, call.func.name(), "@index")) {
                try walkBranchPlain(c, call.args[0], out, in_branch, depth + 1);
            }
        },
        else => {},
    }
}

fn branchPlainUnknown(c: *cy.Chunk, expr: *ir.Expr, out: BranchPlainOut, in_branch: bool) !void {
    if (!in_branch or !expr.type.info.borrow_only) return;
    switch (out) {
        .arg => |b| b.unmarkable = true,
        .places => return c.reportErrorFmt("`{}` holds a borrow from a branch expression that the checks cannot follow, so the borrow cannot be checked while a local keeps it. Keep the value of the branch expression in a local first.", &.{v(placeText(c, expr.node))}, expr.node),
    }
}

fn addPlainList(c: *cy.Chunk, b: *ArgBorrow, slice: *ir.Expr) !void {
    if (b.ex) return addRange(c, b, .{ .target = slice, .slice = null, .type = slice.type, .first = false, .plain = true });
    try addRange(c, b, .{ .target = null, .slice = slice, .type = elemType(slice), .first = true, .plain = true });
}

/// The list of plain data whose element `place` is in (`q.*` of `q.*[0]`, `h.fs` of `h.fs[0]`), when it is read through a
/// borrow that a local holds (`behindBorrowLocal`). A list in the elements of a list has the ranges of that list
/// (`nextSliceHop`).
fn plainElemSlice(c: *cy.Chunk, place: *ir.Expr) !?*ir.Expr {
    var cur = place;
    var n: usize = 0;
    while (n < 32) : (n += 1) {
        switch (cur.code) {
            .field => cur = cur.cast(.field).rec,
            .unwrap_nz => cur = cur.cast(.unwrap_nz).option,
            .unwrap_addr => cur = cur.cast(.unwrap_addr).choice,
            .deref => {
                const inner = cur.cast(.deref).expr;
                if (inner.code != .call) return null;
                const slice = (try sliceOfElem(c, inner.cast(.call))) orelse return null;
                // An element of a vector (`q.*[0][1]` of `[][2]int`) is in the memory of the vector.
                if (slice.type.kind() == .vector or slice.type.kind() == .partial_vector) {
                    cur = slice;
                    continue;
                }
                if (!slice.type.isInstanceOf(c.sema.slice_tmpl) or isManagedSlice(c, slice.type)) return null;
                // A list in the elements of a list (`o.*[1]` of `&o.*[1][0]`) has the ranges of that list already.
                if ((try sliceOfPlace(c, slice)) != null) return null;
                return if (try behindBorrowLocal(c, slice)) slice else null;
            },
            else => return null,
        }
    }
    return null;
}

/// Adds the lists of plain data that the argument `arg` of a `scope` call lends, where the result of type `ret_t` can
/// point (N-372), when a borrow that a local holds is on the way to them: the argument itself (`head(q)` of
/// `q := &o.*[1]`, `vf(h)` of `h := &hs.*[0]` with `fs []float`) or a borrow in what it lends (`hq(&b)` of
/// `b := B{q: &o.*[1]}`). A list reached only through parameters is checked by the caller.
fn addPlainLentRanges(c: *cy.Chunk, b: *ArgBorrow, arg_: *ir.Expr, ret_t: *cy.Type) !void {
    const arg = copiedFrom(c, arg_);
    const target = if (arg.code == .address_of) arg.cast(.address_of).expr else blk: {
        if (!isBorrowType(arg.type)) return;
        const child = arg.type.getRefLikeChild() orelse return;
        break :blk try c.ir.newExpr(.deref, child, arg.node, .{ .expr = arg });
    };
    const target_t = ret_t.getRefLikeChild() orelse ret_t;
    const was_unmarkable = b.unmarkable;
    try addPlainSlicesIn(c, b, target, target_t, try behindBorrowLocal(c, target), 0);
    // A local that a literal of borrows of plain locals initialized (`b := B{v: {&x, &y}}`), and that the function does
    // not change, lends no list, whatever its type could hold. Anything else stays refused: a copy (`c := b`), a borrow
    // of it (`rb := &b`), a borrow that a local holds (`B{v: {q, q}}`).
    if (b.unmarkable and !was_unmarkable) {
        if (target.code == .local) {
            if (liveLocalOfIr(c, target.cast(.local).id)) |id| {
                if (plainBorrowsOnly(c, id)) b.unmarkable = false;
            }
        }
    }
}

/// Whether the local `id` holds only borrows of plain locals of the function (`B{v: {&x, &y}}`), as its literal
/// initializer says, and no statement of the function changes it (`sema_move.replacesVar`, `changesValue`).
fn plainBorrowsOnly(c: *cy.Chunk, id: sema.LocalId) bool {
    const local = c.varStack.items[id];
    if (local.type != .local or local.inner.local.isParam or local.inner.local.hidden) return false;
    const decl = local.inner.local.declIrStart;
    if (decl.code != .declare_local) return false;
    const init = decl.cast(.declare_local).init orelse return false;
    if (!literalOfPlainBorrows(c, init, 0)) return false;
    const name = local.name();
    const node = c.proc().node;
    return !cy.sema_move.replacesVar(name, node) and !cy.sema_move.changesValue(.{ .name = name, .t = local.decl_t }, node);
}

fn literalOfPlainBorrows(c: *cy.Chunk, expr: *ir.Expr, depth: usize) bool {
    if (depth > 8) return false;
    if (!expr.type.info.borrow_only and !isBorrowType(expr.type)) return true;
    switch (expr.code) {
        .init => {
            const init = expr.cast(.init);
            for (init.args[0..init.nargs]) |a| if (!literalOfPlainBorrows(c, a, depth + 1)) return false;
            return true;
        },
        .lift => return literalOfPlainBorrows(c, expr.cast(.lift).child, depth + 1),
        .call => {
            // An option of the value (`?&int` of `&x`).
            const call = expr.cast(.call);
            if (definedByProgram(c, call.func) or call.numArgs != 1 or call.args[0].code == .call) return false;
            return literalOfPlainBorrows(c, call.args[0], depth + 1);
        },
        .address_of => {
            const place = expr.cast(.address_of).expr;
            if (place.code != .local) return false;
            const src = liveLocalOfIr(c, place.cast(.local).id) orelse return false;
            const t = c.varStack.items[src].decl_t;
            return !isBorrowType(t) and !t.info.borrow_only and !c.varStack.items[src].inner.local.hidden;
        },
        else => return false,
    }
}

/// Whether the local `id` keeps a borrow that runtime marks check: its own marks, marks of the elements of a list, or a
/// `_hold` local.
fn localKeepsMarks(c: *cy.Chunk, id: sema.LocalId) bool {
    if (holdsMark(c, id)) return true;
    for (c.alias_slice_marks.items) |e| if (e.holder == id) return true;
    for (c.alias_hold_slots.items) |e| if (e.target == id) return true;
    return false;
}

/// `addPlainLentRanges` for the value at `place`: a list of plain data, or the fields of a struct, and the targets of
/// the borrows in them. `local` tells that a borrow that a local holds is on the way. A list that cannot be named as a
/// place of its own (in an option, a choice or a vector, or past the depth) is covered by the place of the value that
/// holds it, which is compared with the other arguments (`comparePair`), and one behind a borrow there makes the call
/// `unmarkable`.
fn addPlainSlicesIn(c: *cy.Chunk, b: *ArgBorrow, place: *ir.Expr, target_t: *cy.Type, local: bool, depth: usize) !void {
    const t = place.type;
    if (t.isInstanceOf(c.sema.slice_tmpl)) {
        if (!local or isManagedSlice(c, t) or !mayHold(c, elemType(place), target_t, 0)) return;
        return addPlainList(c, b, place);
    }
    // A borrow in the value (`b.q` of `B{q &[]int}`) lends what it points to.
    if (isBorrowType(t)) {
        const child = t.getRefLikeChild() orelse return;
        const behind_local = local or try borrowFromLocal(c, place);
        if (depth > 4) {
            if (behind_local and (child.isManaged() or child.info.borrow_only)) b.unmarkable = true;
            return;
        }
        return addPlainSlicesIn(c, b, try c.ir.newExpr(.deref, child, place.node, .{ .expr = place }), target_t, behind_local, depth + 1);
    }
    if ((!t.isManaged() and !t.info.borrow_only) or t.id() == bt.Str) return;
    if (t.kind() != .struct_t or depth > 4) {
        // A list in the memory of the value is covered by its place. One behind a borrow in it is not.
        if (t.info.borrow_only and (local or try borrowFromLocal(c, place))) b.unmarkable = true;
        if (local and t.isManaged()) try addRange(c, b, .{ .target = place, .slice = null, .type = t, .first = false });
        return;
    }
    for (t.fields() orelse return, 0..) |f, i| {
        const field = try c.ir.newExpr(.field, f.type, place.node, .{ .rec = place, .idx = @intCast(i) });
        try addPlainSlicesIn(c, b, field, target_t, local, depth + 1);
    }
}

/// Adds the ranges of what the result of the `scope` call `call` can borrow: the elements of the slices that its
/// argument lends, and the path to the argument.
fn addCallRanges(c: *cy.Chunk, b: *ArgBorrow, call: *ir.Expr, depth: usize) !void {
    const arg = scopeArgOf(call) orelse return;
    var places: std.ArrayListUnmanaged(BorrowedPlace) = .empty;
    defer places.deinit(c.alloc);
    try collectArgSlices(c, arg, call.type, &places);
    for (places.items) |p| {
        if (p.elems) try addRange(c, b, .{ .target = null, .slice = p.place, .type = elemType(p.place), .first = true });
    }
    try addPlainLentRanges(c, b, arg, call.type);
    var inner: ArgBorrows = .{};
    defer inner.deinit(c);
    try collectArgBorrows(c, &inner, arg, b.node, b.early, depth + 1);
    for (inner.borrows.items) |*i| {
        for (i.ranges.items) |r| try addRange(c, b, r);
        if (i.branch) b.branch = true;
        if (i.early) b.early = true;
    }
}

/// Whether the path `place` starts at the target of a borrow.
fn behindBorrow(place: *ir.Expr) bool {
    var cur = place;
    while (true) {
        switch (cur.code) {
            .field => cur = cur.cast(.field).rec,
            .unwrap_nz => cur = cur.cast(.unwrap_nz).option,
            .unwrap_addr => cur = cur.cast(.unwrap_addr).choice,
            .address_of => cur = cur.cast(.address_of).expr,
            .deref => {
                cur = cur.cast(.deref).expr;
                if (isBorrowType(cur.type) and cur.code != .call and cur.code != .address_of) return true;
            },
            else => return false,
        }
    }
}

/// A place in the elements of the managed slice `slice`, on the path to a borrowed place.
const SliceHop = struct {
    slice: *ir.Expr,
    target: *ir.Expr,
    /// `target` is the place that the search started from.
    direct: bool,
};

/// The next place of the path to `cur_` that is in the elements of a managed slice (`sliceOfPlace`): `cur_` itself, or
/// the container that holds it (`xs[1].tags` of `xs[1].tags[0]`, `tags []int`). A place behind a reference (`^T`) is
/// not in the elements. The call holds that reference (`markArg`).
fn nextSliceHop(c: *cy.Chunk, cur_: *ir.Expr) !?SliceHop {
    var cur = cur_;
    var target = cur_;
    while (true) {
        switch (cur.code) {
            .field => {
                cur = cur.cast(.field).rec;
                if (cur.type.isRefPointer()) return null;
            },
            .unwrap_nz => cur = cur.cast(.unwrap_nz).option,
            .unwrap_addr => cur = cur.cast(.unwrap_addr).choice,
            .address_of => cur = cur.cast(.address_of).expr,
            .deref => {
                const inner = cur.cast(.deref).expr;
                if (inner.code != .call) {
                    if (inner.type.isRefPointer()) return null;
                    cur = inner;
                    continue;
                }
                const call = inner.cast(.call);
                const holder = (try sliceOfElem(c, call)) orelse return null;
                if (isManagedSlice(c, holder.type)) return .{ .slice = holder, .target = target, .direct = target == cur_ };
                cur = holder;
                // An element of a vector is in the memory of the vector.
                const inlined = holder.type.kind() == .vector or holder.type.kind() == .partial_vector;
                if (!inlined or call.numArgs != 2 or !pureIndex(c, call.args[1])) target = holder;
            },
            else => return null,
        }
    }
}

/// Whether the index `expr` runs no code and gives the same value when it is read after the arguments of the call.
fn pureIndex(c: *cy.Chunk, expr: *ir.Expr) bool {
    return switch (expr.code) {
        .add => pureIndex(c, expr.cast(.add).left) and pureIndex(c, expr.cast(.add).right),
        .sub => pureIndex(c, expr.cast(.sub).left) and pureIndex(c, expr.cast(.sub).right),
        .imul => pureIndex(c, expr.cast(.imul).left) and pureIndex(c, expr.cast(.imul).right),
        // `xs[xs.len() - 1]`
        .call => blk: {
            if (isPlainLen(c, expr.cast(.call))) break :blk true;
            break :blk !expr.type.isManaged() and readsTwice(c, expr);
        },
        else => !expr.type.isManaged() and readsTwice(c, expr),
    };
}

/// Reads the computed indexes and the keys of the path `path` (`xs[i + 1]`, `m[k]`) into hidden locals, so that the
/// path can be read again. An index that runs code is left, and the path is then not read again.
fn holdIndexes(c: *cy.Chunk, path: *ir.Expr, node: *ast.Node) !void {
    var cur = path;
    var hold = false;
    while (true) {
        switch (cur.code) {
            .field => cur = cur.cast(.field).rec,
            .deref => cur = cur.cast(.deref).expr,
            .unwrap_nz => cur = cur.cast(.unwrap_nz).option,
            .unwrap_addr => cur = cur.cast(.unwrap_addr).choice,
            .address_of => cur = cur.cast(.address_of).expr,
            .call => {
                const call = cur.cast(.call);
                if (call.numArgs != 2 or !builtinIndex(c, call.func)) return;
                const key = call.args[1];
                if (key.code == .local) {
                    if (key.type.isManaged()) hold = true;
                } else if (!isConst(key) and copiedKey(key) == null) {
                    if (!pureIndex(c, key)) return;
                    hold = true;
                }
                cur = call.args[0];
            },
            .local, .global, .captured => break,
            else => return,
        }
    }
    if (hold) try sema_move.holdPlaceKeys(c, path, node);
}

/// Finds how the range `r` of `b` can be read after the arguments of the call: the place itself, or the whole buffer
/// when the index cannot be read again.
fn readyRange(c: *cy.Chunk, b: *const ArgBorrow, r: *ArgRange) !RangeKind {
    if (r.kind) |kind| return kind;
    r.kind = blk: {
        const by_ptr = r.first and b.ptr != null;
        if (r.target) |target| {
            if (by_ptr) break :blk .target;
            if (!b.branch and steadyPath(c, b.after_code, target)) {
                if (!b.early) try holdIndexes(c, target, b.node);
                if (argPathReads(c, target)) break :blk .target;
            }
        }
        const slice = r.slice orelse break :blk .none;
        if ((b.branch or !steadyPath(c, b.after_code, slice)) and !readsAlways(slice)) break :blk .none;
        break :blk if (argPathReads(c, slice)) .buffer else .none;
    };
    return r.kind.?;
}

/// Whether `path` reads the same place again after the arguments of the call are evaluated. A local that the statement
/// changed can hold another index by then.
fn argPathReads(c: *cy.Chunk, path: *ir.Expr) bool {
    var cur = path;
    while (true) {
        switch (cur.code) {
            .local, .global, .captured => return true,
            .field => cur = cur.cast(.field).rec,
            .deref => cur = cur.cast(.deref).expr,
            .unwrap_nz => cur = cur.cast(.unwrap_nz).option,
            .unwrap_addr => cur = cur.cast(.unwrap_addr).choice,
            .address_of => cur = cur.cast(.address_of).expr,
            .call => {
                const call = cur.cast(.call);
                if (call.numArgs != 2 or !builtinIndex(c, call.func) or cy.sema_call.mapEntryRunsScript(call.func)) return false;
                const arg = call.args[1];
                if (!isConst(arg)) {
                    const key = copiedKey(arg) orelse arg;
                    if (key.code != .local or (key == arg and key.type.isManaged())) return false;
                    const start = @min(c.alias_stmt_local_writes, c.ir.local_writes.items.len);
                    for (c.ir.local_writes.items[start..]) |id| {
                        if (id == key.cast(.local).id) return false;
                    }
                }
                cur = call.args[0];
            },
            else => return false,
        }
    }
}

/// `runsCode` for the place `expr` whose indexes are evaluated before it (`sema_move.seqPushPlaceKeys`).
pub fn runsCodeBesidesKeys(c: *cy.Chunk, expr: *ir.Expr) bool {
    var cur = expr;
    while (true) {
        switch (cur.code) {
            .field => cur = cur.cast(.field).rec,
            .deref => cur = cur.cast(.deref).expr,
            .address_of => cur = cur.cast(.address_of).expr,
            .unwrap_nz => cur = cur.cast(.unwrap_nz).option,
            .unwrap_addr => cur = cur.cast(.unwrap_addr).choice,
            .call => {
                const call = cur.cast(.call);
                if (!builtinIndex(c, call.func) or cy.sema_call.mapEntryRunsScript(call.func)) return runsCode(c, cur);
                cur = call.args[0];
            },
            else => return runsCode(c, cur),
        }
    }
}

/// Whether the argument `expr` runs code of the program when it is evaluated. An access of an element of a slice or a
/// map (`&xs[i]`) runs none.
pub fn runsCode(c: *cy.Chunk, expr: *ir.Expr) bool {
    switch (expr.code) {
        .field => return runsCode(c, expr.cast(.field).rec),
        .deref => return runsCode(c, expr.cast(.deref).expr),
        .address_of => return runsCode(c, expr.cast(.address_of).expr),
        .unwrap_nz => return runsCode(c, expr.cast(.unwrap_nz).option),
        .unwrap_addr => return runsCode(c, expr.cast(.unwrap_addr).choice),
        .trait => return runsCode(c, expr.cast(.trait).ref),
        .lift => return runsCode(c, expr.cast(.lift).child),
        .init_case => return runsCode(c, expr.cast(.init_case).child),
        .init => {
            const init = expr.cast(.init);
            for (init.args[0..init.nargs]) |part| if (runsCode(c, part)) return true;
            return false;
        },
        .call => {
            const call = expr.cast(.call);
            if (builtinIndex(c, call.func) and !cy.sema_call.mapEntryRunsScript(call.func)) {
                for (call.args[0..call.numArgs]) |arg| if (runsCode(c, arg)) return true;
                return false;
            }
        },
        else => {},
    }
    return sema_move.mayRunScript(c, expr);
}

/// Whether the code that runs between the checks of a call and the use of `path` (`ArgBorrow.after_code`) cannot change
/// what `path` reads: the path starts at a local that the arguments with that code neither assign nor lend exclusively,
/// and it does not go through a reference or a borrow.
fn steadyPath(c: *cy.Chunk, after_code: ?CodeEnd, path: *ir.Expr) bool {
    const code = after_code orelse return true;
    var cur = path;
    while (true) {
        switch (cur.code) {
            .field => cur = cur.cast(.field).rec,
            .unwrap_nz => cur = cur.cast(.unwrap_nz).option,
            .unwrap_addr => cur = cur.cast(.unwrap_addr).choice,
            .address_of => cur = cur.cast(.address_of).expr,
            .deref => {
                cur = cur.cast(.deref).expr;
                if (cur.code != .call and cur.code != .address_of and cur.code != .unwrap_addr) return false;
            },
            .call => {
                const call = cur.cast(.call);
                if (call.numArgs == 0) return false;
                for (call.args[1..call.numArgs]) |arg| if (!steadyIndex(c, after_code, arg)) return false;
                cur = call.args[0];
            },
            .local => {
                const id = cur.cast(.local).id;
                for (code.writesOf(c)) |w| if (w == id) return false;
                for (code.borrowsOf(c)) |b| {
                    if (b.id == id and !b.read and !b.shared) return false;
                }
                return !isBorrowType(cur.type) and !cur.type.isRefPointer();
            },
            else => return false,
        }
    }
}

fn since(items: anytype, start: usize, end: usize) @TypeOf(items) {
    const to = @min(end, items.len);
    return items[@min(start, to)..to];
}

/// Whether the code of `code` can change the local `id`, which holds a plain value. The program can name the local
/// itself (`&&k`, also `&k`), or give the code a value that borrows it since an earlier statement (`b := &&k`), or a
/// raw pointer, which can point to it.
pub fn localChanged(c: *cy.Chunk, id: u8, code: CodeEnd) bool {
    // A hidden local that holds an operand does not change.
    const owner = liveLocalOfIr(c, id) orelse return false;
    for (code.writesOf(c)) |w| if (w == id) return true;
    // A fiber of a `scope` block has the borrow.
    for (c.scope_borrows.items) |b| if (b.owner == owner) return true;
    for (code.borrowsOf(c)) |b| {
        if (b.id == id) {
            if (!b.read) return true;
            continue;
        }
        const from = liveLocalOfIr(c, b.id) orelse continue;
        if (leadsAnywhere(c.varStack.items[from].decl_t) or borrowsLocal(c, from, owner)) return true;
    }
    return false;
}

/// Whether a value of the type is or holds a raw pointer, which can point to any local. A list has one of its own,
/// which points to its elements.
fn leadsAnywhere(t: *cy.Type) bool {
    return !t.isManaged() and sema_move.holdsRawPtr(t);
}

/// Whether the value of the local `from` holds a borrow of the local `owner`, also through other borrows.
fn borrowsLocal(c: *cy.Chunk, from: sema.LocalId, owner: sema.LocalId) bool {
    var steps: usize = 64;
    return borrowsLocal2(c, from, owner, &steps);
}

fn borrowsLocal2(c: *cy.Chunk, from: sema.LocalId, owner: sema.LocalId, steps: *usize) bool {
    if (from >= c.varStack.items.len) return false;
    if (from == owner or steps.* == 0) return true;
    steps.* -= 1;
    const local = &c.varStack.items[from];
    // The container that the borrow was read through can hold it (`b := h.b.k`).
    for ([_]sema.LocalId{ local.parent_local, local.borrow_via }) |next| {
        if (next != from and borrowsLocal2(c, next, owner, steps)) return true;
    }
    // A borrow that was stored later (`h.k = &k`).
    for (c.borrow_loans.items) |loan| {
        if (loan.local == from and loan.owner != from and borrowsLocal2(c, loan.owner, owner, steps)) return true;
    }
    // A borrow of a local that holds borrows itself (`Two{a: &d, b: &h}`).
    if (!local.borrow_places) return false;
    var known = false;
    for (c.borrow_place_targets.items) |p| {
        if (p.local != from) continue;
        known = true;
        if (p.target == cy.NullId) return true;
        if (p.target != from and borrowsLocal2(c, p.target, owner, steps)) return true;
    }
    return !known;
}

/// Records that the statement gives away the borrows of plain locals that the local `id` holds. The local is moved
/// (`f(move b)` of `b := &&k`), so `localChanged` cannot ask it afterwards.
pub fn noteMovedBorrows(c: *cy.Chunk, id: sema.LocalId) !void {
    const from = &c.varStack.items[id];
    const holds = from.parent_local != cy.NullId or from.borrow_places or for (c.borrow_loans.items) |loan| {
        if (loan.local == id) break true;
    } else false;
    if (!holds) return;
    for (c.varStack.items[c.proc().varStart..], c.proc().varStart..) |local, k| {
        if (local.type != .local or k == id or !ir.isPlainType(local.decl_t)) continue;
        if (!borrowsLocal(c, id, @intCast(k))) continue;
        try c.ir.noteBorrow(.{ .id = local.inner.local.id });
    }
}

/// Whether `path` can be read when the value that borrows through it may not have been taken.
fn readsAlways(path: *ir.Expr) bool {
    var cur = path;
    while (true) {
        switch (cur.code) {
            .local, .global, .captured => return true,
            .field => cur = cur.cast(.field).rec,
            .address_of => cur = cur.cast(.address_of).expr,
            .deref => cur = cur.cast(.deref).expr,
            else => return false,
        }
    }
}

/// Emits the checks that the borrows `a` and `b`, of which one is exclusive, do not depend on the same memory.
fn comparePair(c: *cy.Chunk, a: *ArgBorrow, b: *ArgBorrow) !void {
    const lead_a = try leadRange(c, a, b);
    const lead_b = try leadRange(c, b, a);
    for (a.ranges.items, 0..) |*ra, ia| {
        for (b.ranges.items, 0..) |*rb, ib| {
            if (!mayOverlap(c, ra.type, rb.type)) continue;
            const ka = try readyRange(c, a, ra);
            const kb = try readyRange(c, b, rb);
            if (ka == .none or kb == .none) continue;
            // Two slices that hold the borrowed places can be the same one (`f(&ys[1][0], &&xs[1][1])`).
            if (!ra.first and !rb.first and ia != lead_a and ib != lead_b) continue;
            const ex, const other = if (b.ex) .{ b, a } else .{ a, b };
            const args = try c.ir.allocArray(*ir.Expr, 6);
            args[0..2].* = try rangeOf(c, ra, ka, a.node);
            args[2..4].* = try rangeOf(c, rb, kb, b.node);
            args[4] = (try sema_lit.semaString(c, placeText(c, ex.node), ex.node)).ir;
            args[5] = (try sema_lit.semaString(c, placeText(c, other.node), ex.node)).ir;
            const call = try sema_call.sema_call_ir(c, c.sema.borrow_overlap_fn, args, ex.node);
            _ = try c.ir.pushStmt(.discard, ex.node, .{ .expr = call.ir });
        }
    }
}

/// The range that stands for the parts of the path of `b` that cannot be read: the buffer of the nearest slice above
/// them that can be. Null when the missing parts cannot be the place that `other` borrows.
fn leadRange(c: *cy.Chunk, b: *ArgBorrow, other: *const ArgBorrow) !?usize {
    var missing = false;
    for (b.ranges.items, 0..) |*r, i| {
        if (try readyRange(c, b, r) != .none) {
            if (missing and !r.first) return i;
            continue;
        }
        for (other.ranges.items) |o| {
            if ((o.first or r.first) and mayOverlap(c, o.type, r.type)) missing = true;
        }
    }
    return null;
}

fn rangeOf(c: *cy.Chunk, r: *const ArgRange, kind: RangeKind, node: *ast.Node) ![2]*ir.Expr {
    return if (kind == .target) rangeArgs(c, r.target.?, node) else sliceBufferArgs(c, r.slice.?, false, node);
}

/// Whether replacing a value of type `t` can free memory, or take away a payload that a borrow points to.
fn canFree(t: *cy.Type) bool {
    return switch (t.kind()) {
        .int, .float, .bool, .enum_t, .pointer => t.isManaged(),
        else => true,
    };
}

/// Whether a value of type `a` can be in the memory of a value of type `b`, or the other way around.
fn mayOverlap(c: *cy.Chunk, a: *cy.Type, b: *cy.Type) bool {
    return inlineHolds(c, a, b, 0) or inlineHolds(c, b, a, 0);
}

fn inlineHolds(c: *cy.Chunk, t: *cy.Type, target_t: *cy.Type, depth: usize) bool {
    if (t == target_t or depth > 6) return true;
    switch (t.kind()) {
        .int, .float, .bool, .enum_t, .func_ptr, .pointer, .borrow, .ex_borrow => return false,
        .option => return inlineHolds(c, t.cast(.option).child_t, target_t, depth + 1),
        .struct_t => {
            if (t.id() == bt.Str) return false;
            for (t.fields() orelse return true) |f| {
                if (inlineHolds(c, f.type, target_t, depth + 1)) return true;
            }
            return false;
        },
        else => return true,
    }
}

/// Whether the target of an exclusive borrow in `borrows` can lead to a slice of the type `slice_t`.
fn exclusiveLeads(c: *cy.Chunk, borrows: []const ArgBorrow, slice_t: *cy.Type) bool {
    return exclusiveLeadsBut(c, borrows, slice_t, null);
}

/// `exclusiveLeads` without the borrow `self`, which is what is marked.
fn exclusiveLeadsBut(c: *cy.Chunk, borrows: []const ArgBorrow, slice_t: *cy.Type, self: ?*const ArgBorrow) bool {
    for (borrows) |*b| {
        if (self != null and b == self.?) continue;
        if (b.ex and canFree(b.target_t) and mayLead(c, b.target_t, slice_t, 0)) return true;
    }
    return false;
}

/// Whether a value of type `t` can hold a `target_t`, in its memory or behind it. True when the types do not tell.
fn mayLead(c: *cy.Chunk, t: *cy.Type, target_t: *cy.Type, depth: usize) bool {
    if (t == target_t or depth > 6) return true;
    switch (t.kind()) {
        .int, .float, .bool, .enum_t, .func_ptr => return false,
        .struct_t => {
            if (t.id() == bt.Str) return false;
            if (t.isInstanceOf(c.sema.slice_tmpl)) {
                return mayLead(c, t.sym().instance.?.params[0].asPtr(*cy.Type), target_t, depth + 1);
            }
            for (t.fields() orelse return true) |f| {
                if (mayLead(c, f.type, target_t, depth + 1)) return true;
            }
            return false;
        },
        .option => return mayLead(c, t.cast(.option).child_t, target_t, depth + 1),
        .borrow, .ex_borrow => return mayLead(c, t.getRefLikeChild() orelse return true, target_t, depth + 1),
        .pointer => {
            if (!t.isRefPointer()) return true;
            return mayLead(c, t.cast(.pointer).child_t, target_t, depth + 1);
        },
        else => return true,
    }
}

/// Adds the statement of the runtime check `@borrow_check(args)`. While a write passes marks of its statement
/// (`Chunk.alias_own`), they are passed for the check alone: the address and the size are read into hidden locals
/// first, so no code of the program runs while the marks are passed, and a change of the place by such code (an
/// `@index_addr` that finds the place) still meets them.
fn pushCheck(c: *cy.Chunk, args: []*ir.Expr, node: *ast.Node) !void {
    const own = c.alias_own;
    if (own.len > 0) {
        if (c.ir.seq_pending > 0) try sema_move.seqFlush(c);
        for (args[0..2]) |*arg| {
            if (arg.*.code == .local or arg.*.code == .const64) continue;
            const local = try sema_local.declareHiddenLocal(c, "_chk", arg.*.type, sema.ExprResult.init(arg.*, arg.*.type), node);
            arg.* = (try sema_expr.semaLocal(c, local.id, node)).ir;
        }
        try OwnMarks.emit(c, own, true, node);
    }
    const call = try sema_call.sema_call_ir(c, c.sema.borrow_check_fn, args, node);
    _ = try c.ir.pushStmt(.discard, node, .{ .expr = call.ir });
    if (own.len > 0) try OwnMarks.emit(c, own, false, node);
}

/// Checks before a change of the memory `range` that no mark is in it.
fn emitCheck(c: *cy.Chunk, range: [2]*ir.Expr, node: *ast.Node) !void {
    if (c.ir.seq_pending > 0) try sema_move.seqFlush(c);
    const what = try sema_lit.semaString(c, placeText(c, node), node);
    const args = try c.ir.allocArray(*ir.Expr, 3);
    args[0] = range[0];
    args[1] = range[1];
    args[2] = what.ir;
    try pushCheck(c, args, node);
}

/// Holds the reference of a `scope` argument whose object the result of the call can borrow, for a loop over the result
/// (`markLoopCalls`).
/// - A `^Dyn[T]` given by value is held to the end of the statement. The loop, or the function itself, can replace the
///   place that it was read from and free the object (`for god(b.d) |x|: b.d = ...`).
/// - The computed index of an element that is lent (`gob(&es[i - 1])`) is evaluated once, so that the marks can read
///   the path again. The path keeps the container, which the function could replace (`es = {}`, N-179).
/// - A reference that is lent out of a place read with a call (`gob(&f().r)`) is evaluated once, for the same reason.
fn holdScopeRef(c: *cy.Chunk, slot: **ir.Expr, param_t: *cy.Type, node: *ast.Node) !void {
    const arg = slot.*;
    if (param_t.kind() == .ref_trait) {
        // The function owns the argument and releases it when it returns. The caller keeps a count of its own.
        // The other arguments are evaluated first, as for the receiver of a trait method. That can move this argument
        // into a hidden local.
        const orig = uncopied(c, arg);
        try sema_move.seqFlush(c);
        const owned = slot.*;
        const held = try sema_local.declareHiddenLocal(c, "_ref", owned.type, sema.ExprResult.initOwned(owned), node);
        c.varStack.items[held.id].lifetime = .initTemp();
        var read = try sema_expr.semaLocal(c, held.id, node);
        try c.alias_ptr_subst.append(c.alloc, .{ .local = read.ir, .orig = orig });
        read.addressable = true;
        if (c.move_undo_depth > 0) try c.slot_undo.append(c.alloc, .{ .slot = slot, .orig = owned });
        slot.* = (try sema_expr.sema_copy(c, read, node)).ir;
        return;
    }
    if (arg.code != .address_of) return;
    const place = arg.cast(.address_of).expr;
    if (!isRef(place.type) or place.code != .deref or plainPath(c, place)) return;
    try sema_move.seqFlush(c);
    const flushed = slot.*.cast(.address_of).expr;
    try sema_move.holdPlaceKeys(c, flushed, node);
    if (plainPath(c, flushed)) return;
    try holdPointer(c, &flushed.cast(.deref).expr, .initTemp(), node);
}

/// Adds to `slice_args` the receiver of a `scope` call that lends the elements of a slice in an element of a managed
/// slice (`f(xs[0], xs)` for `cs [&]C`, `xs [][]C`). Replacing the outer element through a copy (`ys[0] = ...`)
/// would free the buffer that the span points into, so the element is marked while the call runs (`markArgSlices`).
/// A borrow into an element of the span is marked where the callee takes it (`isMarkedSpan`).
fn addSpanSource(c: *cy.Chunk, rec: ScopeReceiver, arg: *ir.Expr, node: *ast.Node, key: usize, idx: usize, slice_args: anytype) !void {
    const place = rec.place orelse return;
    // The span points into the buffer of the inner slice whatever its elements are (`f(xs[0], xs)` for `cs [&]int`).
    if (!place.type.isInstanceOf(c.sema.slice_tmpl)) return;
    if ((try sliceOfPlace(c, place)) == null) {
        // A `scope` call gave the slice (`g(id(&xs).*, xs)` for `scope a &[][]T -> scope &[]T`). It can be in an element
        // of a slice that the call borrows, and which element is not known, so all of them are marked while the call
        // runs.
        if (!arg.type.isInstanceOf(c.sema.span_tmpl) and !arg.type.isInstanceOf(c.sema.const_span_tmpl)) return;
        const call = tempCallUnder(c, place) orelse return;
        const call_rec = (try scopeReceiver(c, call)) orelse return;
        const outer = call_rec.place orelse return;
        if (!isManagedSlice(c, outer.type) or !elemType(outer).isInstanceOf(c.sema.slice_tmpl)) return;
        if (!slicePath(c, outer, null) or !liveSlicePath(c, outer)) return;
        const id = try markSliceBuffer(c, outer, false, false, false, node, .initTemp());
        if (id != cy.NullId) try c.call_marks.append(c.alloc, .{ .key = key, .id = id });
        return;
    }
    try slice_args.append(c.alloc, .{ .place = place, .node = node, .idx = idx });
}

/// Marks what the value of a `scope` call borrows (`scopeReceiver`), for the call that takes the value.
fn markReceiver(c: *cy.Chunk, rec: ScopeReceiver, val: *ir.Expr, node: *ast.Node, key: usize, scope_arg: bool) !void {
    // The receiver can itself be read out of another `scope` call (`go(d)[0].span()`).
    if (rec.place) |place| try markPlacesUnder2(c, place, rec.declared, node, key, scope_arg);
    for ([2]?*ir.Expr{ rec.place, rec.target }) |opt_place| {
        const place = opt_place orelse continue;
        try markArg(c, .{ .place = place, .ex = rec.ex, .node = node, .declared = rec.declared }, node, key, scope_arg);
        // A vector of case elements in the value that the call was lent (`g(w.first(), &w)`, N-367). The mark is shared
        // like those of `markScopeResultLists`.
        if (val.type.info.borrow_only and (val.code == .call or val.code == .call_trait) and scopeCalleeOf(c, val) != null and !isMarkedSpan(c, val.type) and findAnchor(place) == null and globalOfPlace(place) == null) {
            var owners: std.ArrayListUnmanaged(BorrowedPlace) = .empty;
            defer owners.deinit(c.alloc);
            if (vectorOwnerOfPlace(c, place)) |owner| try owners.append(c.alloc, .{ .place = owner, .ex = false, .node = node });
            try collectBorrowedVectors(c, place, node, &owners, 0);
            owners: for (owners.items) |owner| {
                // The callee gets exclusively what holds the vector, and can reorder it (`rev(idx(&&arr))`).
                if (val.type.kind() == .ex_borrow) if (val.type.getRefLikeChild()) |t| {
                    if (t.id() == owner.place.type.id() or mayHold(c, t, owner.place.type, 0)) continue :owners;
                };
                const id = try mark(c, owner.place, false, node, .initTemp());
                try c.call_marks.append(c.alloc, .{ .key = key, .id = id });
            }
        }
        // What a `scope` call took from the elements of a span or a slice (`show(pick(cs), ys)`, `g(inner(xs), ys)`) is
        // marked for the call that takes it (N-230). A span of the elements themselves that builtin slicing made
        // (`ini(cs[1..])`, `f(xs)`) marks none, as a span local does: the callee can write through it.
        if ((isMarkedSpan(c, place.type) or isManagedSlice(c, place.type)) and !spanOfElems(c, val, place) and slicePath(c, place, null)) {
            const id = try markSliceBuffer(c, place, rec.ex, false, false, node, .initTemp());
            if (id != cy.NullId) try c.call_marks.append(c.alloc, .{ .key = key, .id = id });
        }
    }
    // As the `scope` argument of the call, what keeps the result of that call checks it (`s := spanit(h.e0())`).
    if (!scope_arg) try markScopeResultLists(c, val, rec.place, if (val.type.kind() == .ex_borrow) val.type.getRefLikeChild() else null, node, key);
}

/// Marks the buffers of the lists that the result of the `scope` call `val` borrows into (`h(1, t.fm())` of
/// `&self.rows[0][1]`) while the call with the key `key` runs, as a local that keeps it does (`holdSliceBuffers`). A
/// copy of a list could otherwise free the element while the call runs (N-241). A span of the elements of a list leaves
/// that list alone, since the callee can write the elements through it (`ini(cs[1..])`), and marks the lists around it
/// (`hs(t.fs())` of `self.rows[0].span()`).
/// The marks are shared: they keep the buffers from being freed, and an exclusive mark of the same buffer would conflict
/// with the marks of the argument itself (`rename(cell(&&zs[1], 0))`). `marked` is the place that the caller marked
/// already (`ScopeReceiver.place`).
/// `ex_t` is the type of what the callee gets exclusively (`int` of `h(t.fm())` for `r &&int`, `[]E` of
/// `repE(t.el())`). The callee can replace it and what is in it, so a list of a type that it can hold is left alone
/// (N-353).
fn markScopeResultLists(c: *cy.Chunk, val_: *ir.Expr, marked: ?*ir.Expr, ex_t: ?*cy.Type, node: *ast.Node, key: usize) anyerror!void {
    var val = val_;
    // A builtin on what the call returned (`hsp(t.fit().ns.span())`, also stacked: `t.fit().ns.span()[1..]`), or a
    // place under it (`h(&t.fit().ns[0])`, N-346): the call. Its result is not the value itself then. An option or a
    // literal that holds the result (`ho(t.fit())` for `r ?&It`, `hv(V{r: t.fit()})`) holds what it borrows.
    var is_result = true;
    while (true) {
        switch (val.code) {
            .lift => {
                val = val.cast(.lift).child;
                continue;
            },
            // A trait object of the result (`VD{d: t.e0c()}` for `d &Dyn[Show]`).
            .trait => {
                val = val.cast(.trait).ref;
                continue;
            },
            .init_case => {
                val = val.cast(.init_case).child;
                continue;
            },
            .init => {
                const init = val.cast(.init);
                for (init.args[0..init.nargs]) |arg| {
                    if (arg.type.info.borrow_only) try markScopeResultLists(c, arg, marked, ex_t, node, key);
                }
                return;
            },
            else => {},
        }
        if ((val.code == .call or val.code == .call_trait) and scopeCalleeOf(c, val) != null) break;
        const under = if (val.code == .call) scopeArgOf(val) orelse return else val;
        val = tempCallUnder(c, under) orelse return;
        is_result = false;
    }
    const span = is_result and (val.type.isInstanceOf(c.sema.span_tmpl) or val.type.isInstanceOf(c.sema.const_span_tmpl));
    if (!val.type.info.borrow_only and !isBorrowType(val.type)) return;
    // The marks cover the lists that the call is lent, not a list inside their elements, which is judged once every
    // body is checked (`checkScopeKeeps`, as for a local that keeps the value). An exclusive result too: its target is
    // then in a list that the call is lent, or is one (`markCallLists`).
    const chain = try appendChain(c, val);
    try c.compiler.scope_keeps.append(c.alloc, .{ .chunk = c, .node = val.node, .chain = chain, .exact_span = span, .arg = true });
    try markCallLists(c, val, span, marked, ex_t, node, key);
}

/// Marks with shared marks the buffers of the lists that the `scope` call `call` lends (`collectSlicePlaces`), skipping
/// `marked`. With `span`, the value is the span that the call returns, and the list whose own elements it is of is left
/// alone (`markScopeResultLists`). With `key`, the marks end with that call (`Chunk.call_marks`), else with the block.
fn markCallLists(c: *cy.Chunk, val: *ir.Expr, span: bool, marked: ?*ir.Expr, ex_t: ?*cy.Type, node: *ast.Node, key: ?usize) !void {
    var slices: std.ArrayListUnmanaged(BorrowedPlace) = .empty;
    defer slices.deinit(c.alloc);
    // Also the lists of a branch expression given as the argument, each read when its branch ran (N-357).
    const saved_branch = c.alias_branch_places;
    c.alias_branch_places = true;
    defer c.alias_branch_places = saved_branch;
    // The marks are taken while the call, the loop or the block runs.
    const saved_keep = c.alias_keep_places;
    c.alias_keep_places = false;
    defer c.alias_keep_places = saved_keep;
    try collectSlicePlaces(c, val, &slices);
    c.alias_branch_places = saved_branch;
    for (slices.items) |sp| {
        // A vector of case elements that the call is lent (`g(&id(&arr)[i].!s, &arr)`, N-367), marked whole, or the
        // element that a place is in.
        if (sp.vec) {
            const target = (if (sp.elems) sp.place else vectorElemPlace(c, sp.place)) orelse continue;
            if (!slicePath(c, target, null)) continue;
            // The callee gets exclusively what holds the vector, and can reorder it (`rev(idx(&&arr))`).
            if (ex_t) |t| if (t.id() == target.type.id() or mayHold(c, t, target.type, 0)) continue;
            const id = try mark(c, target, false, node, if (key != null) .initTemp() else null);
            if (id != cy.NullId) if (key) |k| try c.call_marks.append(c.alloc, .{ .key = k, .id = id });
            continue;
        }
        var cur = sp.place;
        // A span of the elements of the list itself, not of a list inside its elements. Where an element can hold a list
        // of the same type (`type N: kids []N`, `self.kids[0].kids.span()`), the two are not told apart, and the list
        // is marked (N-344).
        const own_elems = span and sp.place.type.isInstanceOf(c.sema.slice_tmpl) and elemType(sp.place).id() == elemType(val).id() and
            !holdsListOf(c, elemType(sp.place), elemType(sp.place), 0);
        var elems = sp.elems and !own_elems;
        while (if (elems) cur else try sliceOfPlace(c, cur)) |slice| {
            elems = false;
            cur = slice;
            // The hidden locals of the statement (`_ref` of `h(1, gp.fm())`, N-347) live while the call runs.
            if (!slicePath(c, slice, null)) continue;
            if (marked) |m| if (samePath(slice, m)) continue;
            // The exclusive target is in the list or is the list (`checkScopeKeeps` refuses one in an inner list), which
            // the callee may change through it. A target in the payload of an element (`&&self.es[0].?` of `es []?E`)
            // is freed when the element's case changes (`ge[0] = none`), so that list stays marked.
            if (ex_t) |t| if ((slice.type.id() == t.id() or mayHold(c, t, slice.type, 0)) and !payloadElem(elemType(slice))) continue;
            if (sp.cond.mask != 0 and condUsable(c, sp.cond)) {
                if (c.alias_mark_sink) |sink| {
                    try sink.append(c.alloc, .{ .slice = .{ .slice = slice, .node = node, .cond = sp.cond } });
                    continue;
                }
                var range = try sliceBufferArgs(c, slice, false, node);
                range = try guardRange(c, range, sp.cond, false, node);
                const gid = try markRange(c, range, false, false, node, if (key != null) .initTemp() else null);
                if (key) |k| try c.call_marks.append(c.alloc, .{ .key = k, .id = gid });
                continue;
            }
            const id = try markSliceBuffer(c, slice, false, false, false, node, if (key != null) .initTemp() else null);
            if (id != cy.NullId) if (key) |k| try c.call_marks.append(c.alloc, .{ .key = k, .id = id });
        }
    }
}

/// Adds to `out` the lists that a `scope` call returning `res_t` is lent through the branch expression `val` given as
/// its argument, each with the condition of its branch: the lists in a struct that a branch borrows
/// (`d0(if (k == 0) &c else &e)` lends `c.its`, N-357), as `collectArgSlices` finds them for a plain argument.
/// With `keep`, what the call returns is kept after the statement, so a place that cannot be found again then is an
/// error. A loop marks its argument while it runs.
fn collectBranchArgSlices(c: *cy.Chunk, val: *ir.Expr, res_t: *cy.Type, keep: bool, out: *std.ArrayListUnmanaged(BorrowedPlace)) anyerror!void {
    return collectBranchArgSlices2(c, val, res_t, keep, out, 0);
}

fn collectBranchArgSlices2(c: *cy.Chunk, val: *ir.Expr, res_t: *cy.Type, keep: bool, out: *std.ArrayListUnmanaged(BorrowedPlace), depth: usize) anyerror!void {
    if (depth > 8) {
        if (!keep) return;
        return c.reportErrorFmt("`{}` nests branch expressions in literals too deeply to check what the call returns from it. Keep a part in a local first.", &.{v(placeText(c, val.node))}, val.node);
    }
    const branch = branchLocalOf(c, val) orelse {
        // The payload of an option made with a branch expression (`d3(op ?else P2{..})` lifts it to `?P2`,
        // `d3(?P2(if ...))`).
        var inner = val;
        if (inner.code == .local) inner = hiddenInit(c, inner) orelse inner;
        if (literalPayload(c, inner)) |payload| {
            const pv = copiedFrom(c, payload);
            if (pv.code == .local and branchLocalOf(c, pv) != null) return collectBranchArgSlices2(c, pv, res_t, keep, out, depth + 1);
        }
        // A part read out of a branch expression (`(if (j == 0) P2{..} else P2{..}).b`): what every branch holds.
        if (branchPartRoot(c, val)) |root| return collectBranchArgSlices2(c, root, res_t, keep, out, depth + 1);
        // A literal whose part is a branch expression (`d2(P2{a: &c, b: if (k == 0) &cl[0] else &e})`).
        const lit = literalOf(c, val) orelse return;
        const init = lit.cast(.init);
        for (init.args[0..init.nargs]) |part| {
            if (!part.type.info.borrow_only) continue;
            const pv = copiedFrom(c, part);
            // A part that is a branch of lists (`PL{xs: if (k == 0) &c.its else &e.its}`), as at the top level.
            if (pv.code == .local and branchLocalOf(c, pv) != null) {
                try checkBranchArgLists(c, pv);
                try collectBranchPlaces(c, pv, false, pv.node, out);
            }
            try collectBranchArgSlices2(c, pv, res_t, keep, out, depth + 1);
        }
        return;
    };
    const target_t = res_t.getRefLikeChild() orelse res_t;
    const borrows = c.alias_branch_borrows.items;
    for (borrows[@min(branch.borrows[0], borrows.len)..@min(branch.borrows[1], borrows.len)]) |b| {
        const from = out.items.len;
        // What a `scope` call gives as a borrow of a list is in the lists of the branch (`appendCallLists`, `lentList`).
        // A `none` borrows nothing.
        if (isScopeCallValue(c, b.expr) or isNoneLit(b.expr)) continue;
        // What a `scope` call gives as a borrow of a struct (`popt(&c, k) ?else &e` of `scope ?&D`) points into what
        // its argument lends: the lists there are marked. One that the struct can be an element of (`fd(&cl, 0)`) holds
        // the lists of the struct in its elements, at an index that is not known.
        var e = b.expr;
        while (e.code == .lift) e = e.cast(.lift).child;
        const call_arg: ?*ir.Expr = if ((e.code == .call or e.code == .call_trait) and scopeCalleeOf(c, e) != null) scopeArgExpr(e) else null;
        // An option or a result made in the branch (`?P2(P2{..})`), or in a local (`oc ?else &e` of `oc ?&D`), read
        // when its branch ran.
        const kind = b.expr.type.kind();
        const lit = literalPayload(c, b.expr);
        const held = if (call_arg == null and lit == null and (kind == .option or kind == .result)) try heldPayload(c, b.expr, b.cond) else null;
        const val_expr = call_arg orelse lit orelse held orelse b.expr;
        try collectArgSlices(c, val_expr, res_t, out);
        // The call can also return a borrow that its argument holds in an option or a case (`hod(&h)` of
        // `return h.od` for `od ?&D`), which `collectHeldSlices` does not follow. What it returns is known once every
        // body is checked (`Func.scope.case_ref`, `checkScopeKeeps`).
        if (call_arg != null and keep) {
            const chain = try appendChain(c, e);
            try c.compiler.scope_keeps.append(c.alloc, .{ .chunk = c, .node = val.node, .chain = chain, .exact_span = false, .branch_call = e.node });
        }
        const mid = out.items.len;
        if (call_arg != null) {
            for (out.items[from..]) |pl| {
                if (!isManagedSlice(c, pl.place.type) or !typeInner(c, elemType(pl.place), target_t, true, 0)) continue;
                if (!keep) break;
                return c.reportErrorFmt("A branch of `{}` can borrow into a list inside an element of a list that a call is lent, which cannot be found again after the statement, so what the call returns from it cannot be checked. Keep the value of the branch expression in a local first.", &.{v(placeText(c, val.node))}, val.node);
            }
        }
        // A place that cannot be found again after the statement (`&cl[k + 0]`, also one part of a literal) would be
        // left unmarked, and so would the payload of an option that is not in a local (`h.oc ?else &e`) or of a result
        // (`r !else &e`). A borrow of a list in a result local is left to `holdSliceBuffers`.
        const list_payload = held != null and isBorrowType(held.?.type) and isManagedSlice(c, held.?.type.getRefLikeChild().?);
        if (keep and !list_payload) {
            var all: std.ArrayListUnmanaged(BorrowedPlace) = .empty;
            defer all.deinit(c.alloc);
            const unchecked = call_arg orelse lit orelse held orelse try payloadRead(c, b.expr);
            try collectArgSlices2(c, unchecked, res_t, &all, false);
            if (all.items.len > mid - from) {
                return c.reportErrorFmt("A branch of `{}` borrows a place that cannot be found again after the statement, so what the call returns from it cannot be checked. Keep the value of the branch expression in a local first.", &.{v(placeText(c, val.node))}, val.node);
            }
        }
        for (out.items[from..mid]) |*pl| {
            pl.cond = b.cond;
            pl.branch_res = val;
        }
        // A branch expression in a part of a literal that the branch gives (`if (k == 0) P2{a: &e, b: if ...} else
        // ..`): its places keep the condition of their own branch, which is inside this one.
        if (call_arg == null) try collectBranchArgSlices2(c, val_expr, res_t, keep, out, depth + 1);
    }
}

/// The hidden local of a branch expression that `val` reads a part of (`(if ...).b`, `(if ...).*.b`), not `val` itself.
fn branchPartRoot(c: *cy.Chunk, val: *ir.Expr) ?*ir.Expr {
    var cur = val;
    var n: usize = 0;
    while (n < 32) : (n += 1) {
        switch (cur.code) {
            .field => cur = cur.cast(.field).rec,
            .deref => cur = cur.cast(.deref).expr,
            .address_of => cur = cur.cast(.address_of).expr,
            .unwrap_nz => cur = cur.cast(.unwrap_nz).option,
            .unwrap_addr => cur = cur.cast(.unwrap_addr).choice,
            .case => cur = cur.cast(.case).child,
            .local => {
                if (cur == val) return null;
                const root = copiedFrom(c, cur);
                if (root.code == .local and branchLocalOf(c, root) != null) return root;
                return null;
            },
            else => return null,
        }
    }
    return null;
}

/// Whether `e` is `none` of an option (`sema_expr.semaNone`).
fn isNoneLit(e: *ir.Expr) bool {
    if (e.type.kind() != .option) return false;
    switch (e.code) {
        .const64, .const8 => return true,
        .init => {
            const child_t = e.type.cast(.option).child_t;
            const init = e.cast(.init);
            for (init.args[0..init.nargs]) |arg| {
                if (arg.type == child_t) return false;
            }
            return true;
        },
        else => return false,
    }
}

/// The literal that `e` is or that the hidden local `e` of the statement holds, also as the payload of an option, a
/// choice case or a builtin conversion made with it (`?P2(P2{..})`).
fn literalOf(c: *cy.Chunk, e_: *ir.Expr) ?*ir.Expr {
    var e = e_;
    if (e.code == .local) e = hiddenInit(c, e) orelse return null;
    if (literalPayload(c, e)) |payload| e = payload;
    while (e.code == .lift) e = e.cast(.lift).child;
    return if (e.code == .init and e.type.kind() != .option) e else null;
}

/// The payload of an option or a result that is made where it is given (`?P2(P2{..})`, a builtin conversion, or `V{..}`
/// lifted to `?V`).
fn literalPayload(c: *cy.Chunk, e_: *ir.Expr) ?*ir.Expr {
    var e = e_;
    var n: usize = 0;
    while (n < 8) : (n += 1) {
        switch (e.code) {
            .lift => e = e.cast(.lift).child,
            .init_case => e = e.cast(.init_case).child,
            .call => {
                const call = e.cast(.call);
                if (definedByProgram(c, call.func) or call.numArgs != 1 or !call.args[0].type.info.borrow_only) break;
                e = call.args[0];
            },
            .init => {
                // An option made with its payload.
                if (e.type.kind() != .option) break;
                const child_t = e.type.cast(.option).child_t;
                const init = e.cast(.init);
                var next: ?*ir.Expr = null;
                for (init.args[0..init.nargs]) |arg| {
                    if (arg.type == child_t) next = arg;
                }
                e = next orelse break;
            },
            else => break,
        }
    }
    if (e == e_) return null;
    const kind = e.type.kind();
    if (kind == .option or kind == .result) return null;
    return e;
}

/// Adds to `out` the places in the elements of managed slices that the branches of the branch expression read out of
/// the hidden local `val` borrow, and the lists that they borrow themselves, each with the condition of its branch.
/// Those without a usable condition (`condUsable`) are marked whichever branch ran, as before the conditions.
fn collectBranchPlaces(c: *cy.Chunk, val: *ir.Expr, for_call: bool, node: *ast.Node, out: *std.ArrayListUnmanaged(BorrowedPlace)) anyerror!void {
    const branch = branchLocalOf(c, val) orelse return;
    const depth = c.semaProcs.items.len;
    const items = c.alias_created.items;
    for (items[@min(branch.created[0], items.len)..@min(branch.created[1], items.len)]) |e| {
        // The call that takes the value made its borrows end with it (`clearBranchCreated`).
        if (e.proc != depth or !e.slice or (e.arg_only and !for_call) or e.call_only) continue;
        const from = out.items.len;
        try collectSlicePlaces(c, e.expr, out);
        for (out.items[from..]) |*pl| {
            pl.cond = e.cond;
            pl.branch_res = val;
        }
    }
    if (branch.lists) |range| {
        for (c.alias_branch_lists.items[range[0]..range[1]]) |blist| {
            try out.append(c.alloc, .{ .place = blist.expr, .ex = false, .node = node, .slice = true, .elems = true, .cond = blist.cond, .own_list = true, .branch_res = val });
        }
    }
}

/// Reports a branch expression as the `scope` argument `arg` whose lists are not known (`h.o ?else &a` of an option
/// field, `os[1] ?else &a`, N-359): it lends the call lists that no mark can find, as an index of the value does
/// (`(h.o ?else &a)[0]`). A branch value at a computed index is the error of `checkBranchIndexes` (N-319).
fn checkBranchArgLists(c: *cy.Chunk, arg: *ir.Expr) !void {
    const val = copiedFrom(c, arg);
    const branch = branchLocalOf(c, val) orelse return;
    if (branch.lists != null or branch.unheld != null or !givesList(c, val.type)) return;
    return c.reportErrorFmt("`{}` gives a list that a branch expression cannot tell, so what the call returns from it cannot be checked. Keep the value of the branch expression in a local first.", &.{v(c.nodeString(val.node))}, val.node);
}

/// Whether a value of type `t` borrows or spans a list whose elements a borrow can point into (`&[]T`, `[&]T`, also in
/// an option or a result).
fn givesList(c: *cy.Chunk, t_: *cy.Type) bool {
    var t = t_;
    if (t.kind() == .option) t = t.cast(.option).child_t;
    if (t.kind() == .result) t = t.cast(.result).child_t;
    if (isMarkedSpan(c, t)) return true;
    if (t.kind() != .borrow and t.kind() != .ex_borrow) return false;
    return isManagedSlice(c, t.getRefLikeChild().?);
}

/// Marks, while the call `key` runs, the lists that a branch expression passed as an argument borrows into
/// (`g(if (b) &xs[i].ns[0] else &d)`, `gs(if (b) xs[i].ns.span() else ds.span())`, N-234). Each mark reads its path
/// only when its branch ran (`guardRange`). A branch without a usable condition is not marked.
fn markBranchArg(c: *cy.Chunk, later_call: bool, code_calls_end: u32, arg: *ir.Expr, node: *ast.Node, key: usize) !void {
    if (!arg.type.info.borrow_only and !isBorrowType(arg.type)) return;
    var places: std.ArrayListUnmanaged(BorrowedPlace) = .empty;
    defer places.deinit(c.alloc);
    try collectArgBranchPlaces(c, arg, node, &places, 0);
    if (places.items.len == 0) return;
    // The branch value is computed before the arguments after it, which could change the place before the call gets
    // it (`gi(if (k == 1) &xs[0].ns[0] else &d, clob())`). A borrow `&p` is taken after them instead (F-260). The
    // count of calls after the argument was analyzed (`ArgSeq.calls`) tells, also for an argument that `seqFlush`
    // moved into a hidden local.
    if (later_call) {
        return c.reportErrorFmt("`{}` borrows into the elements of a list from a branch expression, but a later argument of this call could change the place before the call gets the borrow. Compute that argument in a statement before this one.", &.{v(c.nodeString(node))}, node);
    }
    // So can code of the same argument after the branch expression, such as a later field of a literal that holds the
    // value (`VN{r: if ..., n: clob()}`, N-362). Any call analyzed after the branch counts, whatever the IR became.
    for (places.items) |place| {
        const res = place.branch_res orelse continue;
        const branch = branchLocalOf(c, res) orelse continue;
        if (branch.end_calls == code_calls_end) continue;
        return c.reportErrorFmt("`{}` borrows into the elements of a list from a branch expression, but later code of the same argument, such as a later field of a literal, could change the place before the call gets the borrow. Compute that code in a statement before this one.", &.{v(c.nodeString(node))}, node);
    }
    // The lists to mark are found first: a mark declares a hidden local, which can take the IR id of a local of a
    // branch that has ended, so the paths are checked before any mark.
    var jobs: std.ArrayListUnmanaged(BranchMarkJob) = .empty;
    defer jobs.deinit(c.alloc);
    const lent = lendsLists(places.items);
    for (places.items) |place| {
        // As for a plain argument (`markArgSlices`): the element that holds the place in each list above it, not the
        // list that the value is or spans (`gl(if (k == 0) &a else &b)`, `a.span()`), whose own elements the callee
        // reads again. A list whose elements a `scope` call lends (`&items(&rs)[0].ns[0]`) is marked whole.
        if (lentList(c, place)) {
            try checkBranchPath(c, place, place.place, "call that takes it");
            try jobs.append(c.alloc, .{ .slice = place.place, .cond = place.cond });
        }
        var cur = place.place;
        while (try elemOfPlace(c, cur)) |elem| {
            cur = elem.slice;
            const slice = elem.slice;
            if (!slicePath(c, slice, null)) {
                try checkBranchIndex(c, place, slice, "call that takes it");
                continue;
            }
            if (lent and isLocalPath(slice) and hiddenGoneRoot(c, slice, branchLimit(c, place))) continue;
            try checkBranchPath(c, place, slice, "call that takes it");
            // Narrowed to the element when its index is a local or a constant, as a plain argument is.
            const index: ?*ir.Expr = if (elem.index) |index| (if (index.code == .const64 or (index.code == .local and plainLiveLocal(c, index))) index else null) else null;
            try jobs.append(c.alloc, .{ .slice = slice, .cond = place.cond, .index = index });
        }
    }
    var marked: std.ArrayListUnmanaged(BranchMarked) = .empty;
    defer marked.deinit(c.alloc);
    for (jobs.items) |job| {
        const guarded = condUsable(c, job.cond);
        const cond: BranchCond = if (guarded) job.cond else .{};
        if (for (marked.items) |m| {
            if (samePath(m.slice, job.slice) and m.index == job.index and (m.cond.mask == 0 or (guarded and sameCond(m.cond, cond)))) break true;
        } else false) continue;
        try marked.append(c.alloc, .{ .slice = job.slice, .cond = cond, .index = job.index });
        var range = try sliceBufferArgs(c, job.slice, false, node);
        if (job.index) |index| {
            if (try cloneIndex(c, index)) |i| {
                const elem_size = @max(elemType(job.slice).size(), 1);
                const size = try sema_lit.semaConst(c, elem_size, c.sema.i64_t, node);
                const offset = try c.ir.newExpr(.mul, c.sema.i64_t, node, .{ .left = i, .right = size.ir });
                range[0] = try c.ir.newExpr(.add, c.sema.i64_t, node, .{ .left = range[0], .right = offset });
                range[1] = (try sema_lit.semaConst(c, elem_size, c.sema.i64_t, node)).ir;
            }
        }
        if (guarded) range = try guardRange(c, range, job.cond, false, node);
        const id = try markRange(c, range, false, false, node, .initTemp());
        try c.call_marks.append(c.alloc, .{ .key = key, .id = id });
    }
}

/// The places of the branch values that the argument `arg` is or builds (`V{r: if (k == 1) &xs[0].ns[0] else &d}`,
/// N-356).
fn collectArgBranchPlaces(c: *cy.Chunk, arg: *ir.Expr, node: *ast.Node, out: *std.ArrayListUnmanaged(BorrowedPlace), depth: usize) !void {
    if (depth > 16) return;
    switch (arg.code) {
        .lift => try collectArgBranchPlaces(c, arg.cast(.lift).child, node, out, depth + 1),
        .init_case => try collectArgBranchPlaces(c, arg.cast(.init_case).child, node, out, depth + 1),
        .init => {
            const init = arg.cast(.init);
            for (init.args[0..init.nargs]) |a| try collectArgBranchPlaces(c, a, node, out, depth + 1);
        },
        .local => if (branchLocalOf(c, arg) != null) {
            try collectBranchPlaces(c, arg, true, node, out);
        } else if (hiddenInit(c, arg)) |init| try collectArgBranchPlaces(c, init, node, out, depth + 1),
        // A trait object of a borrow (`&Dyn[T]`) holds the borrow.
        .trait => if (arg.type.kind() == .borrow_trait) try collectArgBranchPlaces(c, arg.cast(.trait).ref, node, out, depth + 1),
        // A field read out of a literal (`V{r: if ...}.r`), the literal of a receiver (`&V{..}`) and a builtin
        // conversion (`?V(V{..})`, N-363).
        .field => try collectArgBranchPlaces(c, arg.cast(.field).rec, node, out, depth + 1),
        .deref => try collectArgBranchPlaces(c, arg.cast(.deref).expr, node, out, depth + 1),
        .unwrap_nz => try collectArgBranchPlaces(c, arg.cast(.unwrap_nz).option, node, out, depth + 1),
        .unwrap_addr => try collectArgBranchPlaces(c, arg.cast(.unwrap_addr).choice, node, out, depth + 1),
        .case => try collectArgBranchPlaces(c, arg.cast(.case).child, node, out, depth + 1),
        .address_of => {
            const place = arg.cast(.address_of).expr;
            switch (place.code) {
                .init, .local, .field, .deref, .unwrap_nz, .unwrap_addr, .case, .call => try collectArgBranchPlaces(c, place, node, out, depth + 1),
                else => {},
            }
        },
        .call => {
            const call = arg.cast(.call);
            if (definedByProgram(c, call.func)) return;
            if (call.numArgs == 1 and call.args[0].type.info.borrow_only) {
                try collectArgBranchPlaces(c, call.args[0], node, out, depth + 1);
            } else if (call.numArgs == 2 and std.mem.startsWith(u8, call.func.name(), "@index")) {
                try collectArgBranchPlaces(c, call.args[0], node, out, depth + 1);
            }
        },
        else => {},
    }
}

/// Whether the value `e` is read out of a literal that the statement made (`W{s: cs.span()}.s`), also through hidden
/// locals of the statement.
fn literalTempRoot(c: *cy.Chunk, e: *ir.Expr) bool {
    var cur = e;
    var n: usize = 0;
    while (n < 32) : (n += 1) {
        switch (cur.code) {
            .init, .init_case => return true,
            .field => cur = cur.cast(.field).rec,
            .lift => cur = cur.cast(.lift).child,
            .local => cur = hiddenInit(c, cur) orelse return false,
            else => return literalPayload(c, cur) != null,
        }
    }
    return false;
}

/// What the hidden local `local` of the statement holds: its source (`tempSrc`) or the value it was declared with.
fn hiddenInit(c: *cy.Chunk, local: *ir.Expr) ?*ir.Expr {
    if (tempSrc(c, local)) |src| return src;
    const id = liveLocalOfIr(c, local.cast(.local).id) orelse return null;
    const l = c.varStack.items[id];
    if (!l.inner.local.hidden) return null;
    return l.inner.local.declIrStart.cast(.declare_local).init;
}

/// An argument of `markCallArgs` whose place is in the elements of a managed slice (`markArgSlices`).
const SliceArg = struct { place: *ir.Expr, node: *ast.Node, idx: usize };

/// Adds to `out` the places of the borrows `&p` into the elements of lists that the value `arg` holds, for the argument
/// `idx`: the fields of a literal (`V{r: &xs[0].ns[0]}`), also one read out of it (`V{..}.r`), the literal of a receiver
/// (`&V{..}` of `V{..}.show()`) and a builtin conversion (`?V(V{..})`, N-363). The call marks them as it marks an
/// argument `&p` (`markArgSlices`).
fn addLiteralSlices(c: *cy.Chunk, arg: *ir.Expr, node: *ast.Node, idx: usize, out: anytype) !void {
    var places: std.ArrayListUnmanaged(*ir.Expr) = .empty;
    defer places.deinit(c.alloc);
    try literalSlices(c, arg, &places, 0, false);
    for (places.items) |place| try out.append(c.alloc, .{ .place = place, .node = node, .idx = idx });
}

fn literalSlices(c: *cy.Chunk, expr: *ir.Expr, out: *std.ArrayListUnmanaged(*ir.Expr), depth: usize, in_value: bool) !void {
    if (depth > 16) return;
    switch (expr.code) {
        .init => {
            const init = expr.cast(.init);
            for (init.args[0..init.nargs]) |a| try literalSlices(c, a, out, depth + 1, true);
        },
        .init_case => try literalSlices(c, expr.cast(.init_case).child, out, depth + 1, true),
        .lift => try literalSlices(c, expr.cast(.lift).child, out, depth + 1, in_value),
        // A part of a literal (`V{..}.r`, `O{o: V{..}}.o.?`, `[1]V{..}[0]`).
        .field => try literalSlices(c, expr.cast(.field).rec, out, depth + 1, in_value),
        .deref => try literalSlices(c, expr.cast(.deref).expr, out, depth + 1, in_value),
        .unwrap_nz => try literalSlices(c, expr.cast(.unwrap_nz).option, out, depth + 1, in_value),
        .unwrap_addr => try literalSlices(c, expr.cast(.unwrap_addr).choice, out, depth + 1, in_value),
        .case => try literalSlices(c, expr.cast(.case).child, out, depth + 1, in_value),
        .trait => try literalSlices(c, expr.cast(.trait).ref, out, depth + 1, in_value),
        .address_of => {
            const place = expr.cast(.address_of).expr;
            // A borrow that the value holds. The argument `&p` itself is marked by `markCallArgs`.
            if (in_value and (try sliceOfPlace(c, place)) != null) {
                try out.append(c.alloc, place);
                return;
            }
            // The literal of a receiver (`&V{..}`), or a part of it.
            try literalSlices(c, place, out, depth + 1, in_value);
        },
        // The hidden local that holds a literal for a receiver or a field read (`V{..}.show()`, `V{..}.r`).
        .local => if (hiddenInit(c, expr)) |init| try literalSlices(c, init, out, depth + 1, in_value),
        .call => {
            const call = expr.cast(.call);
            if (definedByProgram(c, call.func)) return;
            // A builtin conversion of a value (`?V(V{..})`), and an element of a literal (`[1]V{..}[0]`).
            if (call.numArgs == 1 and call.args[0].type.info.borrow_only) {
                try literalSlices(c, call.args[0], out, depth + 1, in_value);
            } else if (call.numArgs == 2 and std.mem.startsWith(u8, call.func.name(), "@index")) {
                try literalSlices(c, call.args[0], out, depth + 1, in_value);
            }
        },
        else => {},
    }
}

/// A list that holds a place of a branch, to mark when that branch ran: all of it, or the element `index`.
const BranchMarkJob = struct { slice: *ir.Expr, cond: BranchCond, index: ?*ir.Expr = null };

/// Whether a `scope` call of a branch lends the elements of the list `place` (`firsts(&xs)`), as opposed to the list
/// that the branch value is or spans itself (`BorrowedPlace.own_list`).
fn lentList(c: *cy.Chunk, place: BorrowedPlace) bool {
    return place.elems and !place.own_list and (isManagedSlice(c, place.place.type) or isMarkedSpan(c, place.place.type)) and
        slicePath(c, place.place, null);
}

fn lendsLists(places: []const BorrowedPlace) bool {
    for (places) |place| {
        if (place.elems and !place.own_list) return true;
    }
    return false;
}

/// Reports a path of a branch that reads a local which has ended (a capture, the hidden local of an inner branch). The
/// IR id of such a local can be taken by a local declared after the branch expression (another branch value of the
/// statement, a mark), so a local counts only when it was declared before the hidden local of the branch
/// (`BorrowedPlace.branch_res`).
fn checkBranchPath(c: *cy.Chunk, place: BorrowedPlace, slice: *ir.Expr, comptime what: []const u8) !void {
    if (pathLocalsLive(c, slice, branchLimit(c, place), 0)) return;
    const what_text = if (c.alias_mark_sink != null and std.mem.eql(u8, what, "loop")) "case" else what;
    return c.reportErrorFmt("`{}` borrows into the elements of a list through a local of a branch that has ended, so the borrow cannot be checked while the {} runs. Keep the value of the branch expression in a local first.", &.{ v(c.nodeString(slice.node)), v(what_text) }, slice.node);
}

/// Reports a list of a branch that cannot be found again (a computed index or a call, N-319). The body of a `?.`
/// chain has no field and is left unmarked, as before.
fn checkBranchIndex(c: *cy.Chunk, place: BorrowedPlace, slice: *ir.Expr, comptime what: []const u8) !void {
    if ((place.cond.mask == 0 and !place.cond.untagged) or !isManagedSlice(c, slice.type)) return;
    const what_text = if (c.alias_mark_sink != null and std.mem.eql(u8, what, "loop")) "case" else what;
    return c.reportErrorFmt("`{}` borrows into the elements of a list in a branch that cannot be found again (a computed index or a call), so the borrow cannot be checked while the {} runs. Compute the index or the list in a statement before this one.", &.{ v(c.nodeString(slice.node)), v(what_text) }, slice.node);
}

/// Marks the `unmarkedPlacesUnder` of `place`.
fn markPlacesUnder(c: *cy.Chunk, place: *ir.Expr, node: *ast.Node, key: usize, scope_arg: bool) !void {
    return markPlacesUnder2(c, place, false, node, key, scope_arg);
}

fn markPlacesUnder2(c: *cy.Chunk, place: *ir.Expr, declared: bool, node: *ast.Node, key: usize, scope_arg: bool) !void {
    var under: std.ArrayListUnmanaged(BorrowedPlace) = .empty;
    defer under.deinit(c.alloc);
    try unmarkedPlacesUnder(c, place, declared, &under);
    for (under.items) |p| try markArg(c, p, node, key, scope_arg);
}

/// Marks the map at `slot`, the receiver of `m[k]` or `m.get_or_put(k, v)`, while the `hash` and `==` of its key run
/// (`sema_call.mapEntryRunsScript`), so that they cannot change the map (N-142). The marks last to the end of the
/// statement like those of any call that returns a borrow, but they are in force only while a map looks for an entry
/// (`core.cy` `@mark_map_scan`). The rest of the statement can change the map (`G.m[k].n = v`,
/// `G.m[k].xs.append(size_of_g())`), as it can with another key type.
fn markMapEntry(c: *cy.Chunk, slot: **ir.Expr, node: *ast.Node, key: usize) !void {
    try holdScopeKeys(c, slot, node);
    var ptr_slot: **ir.Expr = slot;
    if (slot.*.code == .bitcast and slot.*.cast(.bitcast).expr.type.isRefPointer()) ptr_slot = &slot.*.cast(.bitcast).expr;
    var place: *ir.Expr = undefined;
    if (ptr_slot.*.type.kind() == .pointer) {
        try holdPointer(c, ptr_slot, .initTemp(), node);
        place = try c.ir.newExpr(.deref, ptr_slot.*.type.cast(.pointer).child_t, node, .{ .expr = ptr_slot.* });
    } else if (slot.*.code == .address_of) {
        place = slot.*.cast(.address_of).expr;
    } else return;
    const saved = c.mark_map_entry;
    c.mark_map_entry = true;
    defer c.mark_map_entry = saved;
    try markArg(c, .{ .place = place, .ex = false, .node = node }, node, key, true);
}

/// Whether an argument after `arg` can replace the pointer that the borrow argument `arg` goes through. A later
/// argument must make a call (`seq` is the state after `arg` was analyzed), and the pointer must be in a global or a
/// field, or in a local that a later argument borrows (`p.xs[0] = f(&&p)`).
fn argPointerMayChange(c: *cy.Chunk, arg: *ir.Expr, from_ptr: bool, seq: ArgSeq) bool {
    if (c.ir.call_count == seq.calls) return false;
    return switch (if (from_ptr) sema_move.pointerHopOf(arg) else sema_move.pointerHop(arg)) {
        .none => false,
        .stored => true,
        .local => |id| for (c.ir.borrow_roots.items[@min(seq.borrows, c.ir.borrow_roots.items.len)..]) |b| {
            if (b.id == id) break true;
        } else false,
    };
}

/// The value of `ir.Buffer.call_count` and the lengths of `borrow_roots` and `local_writes` after an argument of a call
/// was analyzed. A later argument that calls, borrows or writes raises them.
pub const ArgSeq = struct {
    calls: u32 = 0,
    borrows: u32 = 0,
    writes: u32 = std.math.maxInt(u32),
    /// The length of `Chunk.seq_pending`, before the argument itself is registered.
    pending: u32 = std.math.maxInt(u32),
};

/// Where the arguments of a call start in `Chunk.seq_pending`. The operands before are those of the outer expressions.
fn seqStart(seqs: []const ArgSeq) usize {
    var res: usize = std.math.maxInt(usize);
    for (seqs) |s| res = @min(res, s.pending);
    return res;
}

/// Whether the function finds the place of an assignment or an element (`@set_index`, `@index_addr`).
fn findsPlace(callee: ?*cy.Func) bool {
    const func = callee orelse return false;
    return std.mem.eql(u8, func.name(), "@set_index") or std.mem.eql(u8, func.name(), "@index_addr");
}

/// Marks the place `p`, which the argument at `node` borrows while the call with the argument array `key` runs. The
/// argument of the `scope` parameter (`scope_arg`) also marks the reference whose target holds the place (`h.m` of
/// `&h.m.*`). The callee could replace that reference (`GH.m = ...`). The borrow that the callee returns would then
/// point into the old target, which the statement frees when it ends (N-20).
fn markArg(c: *cy.Chunk, p: BorrowedPlace, node: *ast.Node, key: usize, scope_arg: bool) !void {
    if (scope_arg) {
        // Every reference on the way is marked. Replacing an outer one (`GH2.h` of `&h2.h.m.*`, `GH` of `&GH.m.*`)
        // frees the inner one with its target.
        var opt_ref = try lastHopRef(c, p.place);
        while (opt_ref) |ref| {
            // The next reference is found first, because `anchorOf` can move a pointer of `ref` into a hidden local.
            opt_ref = try lastHopRef(c, ref);
            if (try anchorOf(c, ref, .initTemp(), node)) |anchor| {
                // The message names the reference (`h.m`), which is what the mark checks.
                var buf: std.Io.Writer.Allocating = .init(c.alloc);
                defer buf.deinit();
                try refText(c, &buf.writer, ref);
                // The string literal of the message points into it (`ast.strs` is freed with the source).
                const text = try c.alloc.dupe(u8, buf.written());
                c.parser.ast.strs.append(c.alloc, text) catch |err| {
                    c.alloc.free(text);
                    return err;
                };
                const id = try mark3(c, anchor, false, false, p.node, .initTemp(), text);
                try c.call_marks.append(c.alloc, .{ .key = key, .id = id });
            }
        }
    }
    const anchor = (try anchorOf2(c, p.place, p.declared, .initTemp(), node)) orelse
        // A payload in an element of a vector of a local has no marks of its own. The callee can reorder the vector
        // through another argument (`g(&arr[0].!s, &arr)`, N-366).
        p.vec_at orelse vectorElemPlace(c, p.place) orelse return;
    const id = try mark(c, anchor, p.ex, p.node, .initTemp());
    try c.call_marks.append(c.alloc, .{ .key = key, .id = id });
}

/// The part of a vector to mark for a borrow of `place` in a case element of it (`arr[0]` of `&arr[0].!s`,
/// `self.arr[0]` of `self &W`), when no managed slice holds the place (`sliceOfPlace`). Such an element has no marks of
/// its own, and a span of the vector can reorder it under a borrow of its payload (N-366). The path goes through fields,
/// payloads and elements from a local, also a borrow (`a.*[0]` of `a &[2]C`), and the mark reads it again. An element at
/// a computed index is marked through its whole vector, so the path has constant indexes only. A global or a reference
/// on the way is left to `keptAnchor` and `anchorOf`.
fn vectorElemPlace(c: *cy.Chunk, place: *ir.Expr) ?*ir.Expr {
    return vectorMarkAt(c, place, null);
}

/// `vectorElemPlace`, starting with `start` as the part to mark (a whole value that a `scope` call is lent,
/// `vectorOwnerTarget`).
fn vectorMarkAt(c: *cy.Chunk, place: *ir.Expr, start: ?*ir.Expr) ?*ir.Expr {
    var cur = place;
    var mark_at: ?*ir.Expr = start;
    var n: usize = 0;
    while (n < 64) : (n += 1) {
        switch (cur.code) {
            .local => return mark_at,
            .field => {
                const rec = cur.cast(.field).rec;
                switch (rec.type.kind()) {
                    .pointer, .borrow_trait => return null,
                    else => if (rec.type.isRefPointer()) return null,
                }
                cur = rec;
            },
            .unwrap_nz => cur = cur.cast(.unwrap_nz).option,
            .unwrap_addr => cur = cur.cast(.unwrap_addr).choice,
            .case => cur = cur.cast(.case).child,
            .address_of => cur = cur.cast(.address_of).expr,
            .deref => {
                const inner = cur.cast(.deref).expr;
                if (inner.code != .call) {
                    // A pointer that a call holds in a hidden local (`_seq` of `g(&arr[0].!s, &arr)`) points where its
                    // initializer does.
                    if (inner.code == .local) if (hiddenInit(c, inner)) |init| if (init.code == .address_of) {
                        cur = init.cast(.address_of).expr;
                        continue;
                    };
                    // A payload (`arr[0].!s`, through the pointer of `unwrap_addr`), or through a borrow that a local, a
                    // field or another borrow holds (`a.*` of `a &[2]C`, `q.a.*` of `a &[2]C`, `b.*.*`, N-367). A
                    // stored reference or pointer can be replaced.
                    switch (inner.code) {
                        .local, .field, .deref => if (!isBorrowType(inner.type)) return null,
                        .unwrap_addr, .address_of => {},
                        else => return null,
                    }
                    cur = inner;
                    continue;
                }
                const call = inner.cast(.call);
                if (call.numArgs != 2 or !builtinIndex(c, call.func)) return null;
                const rec = call.args[0];
                const vec = if (rec.code == .address_of) rec.cast(.address_of).expr else if (isBorrowType(rec.type) and (rec.code == .local or rec.code == .field or rec.code == .deref))
                    (c.ir.newExpr(.deref, rec.type.getRefLikeChild() orelse return null, rec.node, .{ .expr = rec }) catch return null)
                else
                    return null;
                if (vec.type.kind() != .vector and vec.type.kind() != .partial_vector) return null;
                if (mark_at == null and caseInPlace(c, cur.type, 0)) mark_at = cur;
                // An element at a computed index: mark the whole vector, whose path has no such index.
                if (!isConst(call.args[1]) and mark_at != null) mark_at = vec;
                cur = vec;
            },
            else => return null,
        }
    }
    return null;
}

/// Marks the elements of the managed slices that the shared borrow argument `place` points into, while the call runs
/// (`xs[0]` and `xs` of `go(&xs[0][0], v)`). The callee can get a copy of such a slice by value, from a global or through
/// a reference, and replacing an element through it would free what the borrow points to (N-56). Each mark is of the
/// element on the way when its index can be read again, so the callee can write the other elements
/// (`db.update(&rows[0], 0)` writing `self.rows[1]`). A slice whose path cannot be read again is skipped for the nearest
/// outer one that can.
/// The other arguments are evaluated before the mark, and the borrow is taken after them (`go(&xs[0][0], f(&&ys))`). An
/// earlier argument whose code is an index (`show(&&xs[change(&&ys)], &ys[1][0])`) runs into a hidden local first. A call
/// that gives a borrow stays in the call, so the borrow after it is not marked, a known hole (N-227).
fn markArgSlices(c: *cy.Chunk, before: []const *ir.Expr, place: *ir.Expr, node: *ast.Node, key: usize) !void {
    if ((try sliceOfPlace(c, place)) == null) return;
    if (c.ir.seq_pending > 0) try sema_move.seqFlush(c);
    for (before) |arg| if (runsCode(c, arg)) {
        // A call that gives a borrow (`go(pick(&&ys), &xs[0])`) stays in the call and would run while the mark holds,
        // so the borrow is not marked (N-227). Its keys are not moved either: they would run before the call.
        if (runsCodeBesidesKeys(c, arg)) return;
        // The code of an index (`&&its[add(&&others)]`) runs into a hidden local before the mark. The arguments before
        // it that the code could change were read into hidden locals already (`seqFlush`).
        try sema_move.holdPlaceKeys(c, arg, node);
        if (runsCode(c, arg)) return;
    };
    var cur = place;
    while (try elemOfPlace(c, cur)) |elem| {
        cur = elem.slice;
        if (!slicePath(c, elem.slice, null)) continue;
        const id = try markSliceBufferAt(c, elem.slice, elem.index, false, false, false, node, .initTemp());
        if (id != cy.NullId) try c.call_marks.append(c.alloc, .{ .key = key, .id = id });
    }
}

/// Marks, while the call runs, the elements of the lists that hold the place of an exclusive argument further out than
/// the list it is in (`xs` of `setN(&&xs[0].ns[0])`, N-354): the callee changes the place and its own list through the
/// borrow, which the marks leave alone, but replacing the element of an outer list (`gi[0] = mk(100)` for `gi` a copy
/// of `xs`) would free it. A place in the payload of an element (`&&es[0].?` of `es []?E`) is freed when the element's
/// case changes (`ge[0] = none`), so that element is marked too.
fn markExArgOuter(c: *cy.Chunk, before: []const *ir.Expr, place: *ir.Expr, node: *ast.Node, key: usize) !void {
    // The list whose element the place is, or is in (`xs[0].ns` of `xs[0].ns[0]`, also for `ns []int`, which
    // `elemOfPlace` passes over).
    const containing = directList(place) orelse return;
    const keep_containing = isManagedSlice(c, containing.type) and payloadElem(elemType(containing)) and throughPayload(place);
    if (c.ir.seq_pending > 0) try sema_move.seqFlush(c);
    for (before) |arg| if (runsCode(c, arg)) {
        if (runsCodeBesidesKeys(c, arg)) return;
        try sema_move.holdPlaceKeys(c, arg, node);
        if (runsCode(c, arg)) return;
    };
    var cur = place;
    var n: usize = 0;
    while (n < 16) : (n += 1) {
        // A list whose pointer a hidden local of the statement holds (`_ref` of `xs[0].ns`): the path it was read from.
        if (cur.code == .local) {
            cur = hiddenSrcPlace(c, cur) orelse break;
            continue;
        }
        const elem = (try elemOfPlace(c, cur)) orelse break;
        cur = elem.slice;
        if (!keep_containing and samePath(elem.slice, containing)) continue;
        if (!slicePath(c, elem.slice, null)) continue;
        const id = try markSliceBufferAt(c, elem.slice, elem.index, false, false, false, node, .initTemp());
        if (id != cy.NullId) try c.call_marks.append(c.alloc, .{ .key = key, .id = id });
    }
}

/// The place that the hidden local `local` of the statement was read from: its source (`tempSrc`), or the place of the
/// borrow or pointer that it was declared with.
fn hiddenSrcPlace(c: *cy.Chunk, local: *ir.Expr) ?*ir.Expr {
    if (tempSrc(c, local)) |src| return src;
    const id = liveLocalOfIr(c, local.cast(.local).id) orelse return null;
    const l = c.varStack.items[id];
    if (!l.inner.local.hidden) return null;
    var init = l.inner.local.declIrStart.cast(.declare_local).init orelse return null;
    while (init.code == .lift) init = init.cast(.lift).child;
    if (init.code == .address_of) return init.cast(.address_of).expr;
    return null;
}

/// The list of the first index on the path `place` (`xs[0].ns` of `xs[0].ns[0].x`).
fn directList(place: *ir.Expr) ?*ir.Expr {
    var cur = place;
    var n: usize = 0;
    while (n < 64) : (n += 1) {
        switch (cur.code) {
            .field => cur = cur.cast(.field).rec,
            .unwrap_nz => cur = cur.cast(.unwrap_nz).option,
            .unwrap_addr => cur = cur.cast(.unwrap_addr).choice,
            .address_of => cur = cur.cast(.address_of).expr,
            .deref => cur = cur.cast(.deref).expr,
            .call => {
                const call = cur.cast(.call);
                if (call.numArgs < 2 or !std.mem.startsWith(u8, call.func.name(), "@index")) return null;
                var list = call.args[0];
                while (list.code == .address_of or list.code == .deref) {
                    list = if (list.code == .address_of) list.cast(.address_of).expr else list.cast(.deref).expr;
                }
                return list;
            },
            else => return null,
        }
    }
    return null;
}

/// Whether the place `expr` is inside the payload of the element that holds it (`es[0].?`, `cs[0].!a.x`), not the
/// element itself.
fn throughPayload(expr: *ir.Expr) bool {
    var cur = expr;
    while (true) {
        switch (cur.code) {
            .unwrap_nz, .unwrap_addr => return true,
            .field => cur = cur.cast(.field).rec,
            .deref => cur = cur.cast(.deref).expr,
            else => return false,
        }
    }
}

/// A copy of the reference (`^T`) of the last hop to `place` (`h.m` of `h.m.xs[0]`, `G` of `G.*`). If `holdPointer`
/// moved the reference into a hidden local, the copy reads it from where the program read it. Null when the
/// program read the reference from a local, which the callee cannot replace, or when it is not a path that can be read
/// again.
fn lastHopRef(c: *cy.Chunk, place: *ir.Expr) !?*ir.Expr {
    var cur = place;
    while (true) {
        switch (cur.code) {
            .field => {
                const rec = cur.cast(.field).rec;
                switch (rec.type.kind()) {
                    .pointer => return refPath(c, rec),
                    .borrow, .ex_borrow, .borrow_trait => return null,
                    else => cur = rec,
                }
            },
            .deref => {
                const inner = cur.cast(.deref).expr;
                if (inner.code == .call) {
                    const call = inner.cast(.call);
                    if (call.numArgs == 0 or call.args[0].code != .address_of) return null;
                    cur = call.args[0].cast(.address_of).expr;
                    continue;
                }
                if (inner.type.kind() == .pointer) return refPath(c, inner);
                return null;
            },
            .unwrap_nz => cur = cur.cast(.unwrap_nz).option,
            else => return null,
        }
    }
}

fn refPath(c: *cy.Chunk, ptr_: *ir.Expr) !?*ir.Expr {
    var ptr = ptr_;
    if (ptr.code == .local) {
        ptr = for (c.alias_ptr_subst.items) |sub| {
            if (sub.local == ptr) break sub.orig;
        } else return null;
        if (ptr.code == .local) return null;
    }
    // A closure holds its own copy of the reference, which no callee can replace. The copy has no address to mark.
    if (ptr.code == .captured) return null;
    if (!ptr.type.isRefPointer() or !plainPath(c, ptr)) return null;
    return clonePlace2(c, ptr, true) catch |err| {
        if (err == error.Unexpected) return null;
        return err;
    };
}

/// The borrows of places behind a reference that a value argument holds (`wrappedPlaces`).
const Wrapped = struct {
    places: std.ArrayListUnmanaged(BorrowedPlace) = .empty,
    /// A part of the value before this one can run code of the program.
    after_call: bool = false,
    /// The value is the initializer of a hidden local that the statement declared before the marks (`tempSlot`):
    /// a pointer cannot be read into another hidden local before it.
    in_local: bool = false,
};

/// Collects in `w` the places that the value argument at `slot` borrows: `&p`, a reference converted to a borrow
/// (`W{p: m}`) and the receiver of a `scope` call, in a struct literal or an option that holds them.
/// The pointer of the last hop is read into a hidden local before the call (`holdPointer`), so it is read before the
/// parts of the value that come first. If one of those parts makes a call, which could change the pointer, the argument
/// is rejected.
fn wrappedPlaces(c: *cy.Chunk, slot: **ir.Expr, w: *Wrapped) !void {
    const expr = slot.*;
    switch (expr.code) {
        .init => {
            const init = expr.cast(.init);
            for (init.args[0..init.nargs]) |*arg| try wrappedPlaces(c, arg, w);
        },
        .init_case => try wrappedPlaces(c, &expr.cast(.init_case).child, w),
        .field => {
            // For a field of a struct literal (`usem(W{p: &m.*}.p)`), collect the borrows of that field's value (N-19).
            if (tempSlot(c, slot, w) orelse lentTempSlot(c, slot, w)) |part| return wrappedPlaces(c, part, w);
            if (rootLocal(c, expr)) |root| try checkBranchArg(c, root);
            if (!plainPath(c, expr)) w.after_call = true;
        },
        .deref, .unwrap_nz => {
            // For an element or a payload of a literal (`[1]W{..}[0]`, `O{o: W{..}}.o.?`, N-20), collect the borrows of
            // that part. At an index that is not a constant, collect those of the whole literal (`lentTempSlot`).
            if (tempSlot(c, slot, w) orelse lentTempSlot(c, slot, w)) |part| return wrappedPlaces(c, part, w);
            if (rootLocal(c, expr)) |root| try checkBranchArg(c, root);
            if (!plainPath(c, expr)) w.after_call = true;
        },
        .lift => try wrappedPlaces(c, &expr.cast(.lift).child, w),
        // A borrow given as a `&Dyn[T]` (`W{d: &h.*}` for `d &Dyn[T]`) borrows the same place.
        .trait => if (expr.type.kind() == .borrow_trait) {
            try wrappedPlaces(c, &expr.cast(.trait).ref, w);
        } else {
            if (!plainPath(c, expr.cast(.trait).ref)) w.after_call = true;
        },
        .address_of => {
            // A raw pointer (`*x`, `Ptr[T]`) is not checked by the borrow rules. Marking it would put
            // `@borrow_push` into every core template that passes one (`@destruct`, `HashMap`).
            const place = expr.cast(.address_of).expr;
            if (!isBorrowType(expr.type)) {
                // A call in it still runs before the borrows after it (`W2{k: *swap().v, p: &h.m.*}`).
                if (!plainPath(c, place)) w.after_call = true;
                return;
            }
            if (w.after_call and pathHolds(place)) return reportWrappedAfterCall(c, expr.node);
            if (w.in_local and pathHolds(place)) return reportWrappedInLocal(c, expr.node);
            if (!plainPath(c, place)) w.after_call = true;
            const ex = expr.type.kind() == .ex_borrow;
            try wrappedPlacesUnder(c, place, false, w);
            try w.places.append(c.alloc, .{ .place = place, .ex = ex, .node = expr.node });
        },
        .bitcast => {
            // A reference converted to a borrow of its target (`W{p: m}` for `p &M`). A reference that a call returns
            // (`W{p: getg()}`) is kept in a hidden local, which the argument then reads.
            const ptr_slot = &expr.cast(.bitcast).expr;
            if (!ptr_slot.*.type.isRefPointer() or !isBorrowType(expr.type)) {
                if (!plainPath(c, expr)) w.after_call = true;
                return;
            }
            if (ptr_slot.*.code != .local) {
                if (w.after_call) return reportWrappedAfterCall(c, expr.node);
                if (w.in_local) return reportWrappedInLocal(c, expr.node);
                try holdPointer(c, ptr_slot, .initTemp(), expr.node);
            }
            const place = try c.ir.newExpr(.deref, ptr_slot.*.type.cast(.pointer).child_t, expr.node, .{ .expr = ptr_slot.* });
            try w.places.append(c.alloc, .{ .place = place, .ex = expr.type.kind() == .ex_borrow, .node = expr.node });
        },
        .call, .call_trait => {
            if (try scopeReceiver(c, expr)) |rec| {
                if (rec.unheld) return reportUnheldRef(c, rec);
                const holds = (rec.place != null and pathHolds(rec.place.?)) or rec.target != null;
                if (w.after_call and holds) return reportWrappedAfterCall(c, rec.node);
                if (w.in_local and holds) return reportWrappedInLocal(c, rec.node);
                if (rec.place) |place| {
                    try wrappedPlacesUnder(c, place, rec.declared, w);
                    try w.places.append(c.alloc, .{ .place = place, .ex = rec.ex, .node = rec.node, .declared = rec.declared });
                }
                if (rec.target) |target| try w.places.append(c.alloc, .{ .place = target, .ex = rec.ex, .node = rec.node, .declared = rec.declared });
            } else if (scopeValueBase(slot)) |base| {
                // The result points into a value that is given to `scope` calls by value (`VS{..}.sp[..]`, N-20).
                try wrappedPlaces(c, base, w);
            }
            w.after_call = true;
        },
        .local => {
            try checkBranchArg(c, expr);
        },
        else => {
            if (!plainPath(c, expr) and !isConst(expr)) w.after_call = true;
        },
    }
}

/// Adds the `unmarkedPlacesUnder` of `place` to `w`. Reports an error for a place whose pointer would have to be read
/// before the parts of the value that come first.
fn wrappedPlacesUnder(c: *cy.Chunk, place: *ir.Expr, declared: bool, w: *Wrapped) !void {
    const start = w.places.items.len;
    try unmarkedPlacesUnder(c, place, declared, &w.places);
    if (!w.after_call and !w.in_local) return;
    for (w.places.items[start..]) |p| {
        if (!pathHolds(p.place)) continue;
        return if (w.after_call) reportWrappedAfterCall(c, p.node) else reportWrappedInLocal(c, p.node);
    }
}

/// The slot of the part of a struct, array or option literal that the value at `slot` reads (`&m.*` of `W{p: &m.*}.p`).
/// The path to the part can go through more fields, constant indexes (`[1]W{W{p: &m.*}}[0].p`) and unwraps
/// (`O{o: &m.*}.o.?`). When the value is the literal itself, the result is its slot. Null when the value does not lead
/// to a literal.
///
/// A literal that owns memory, or one that is indexed or borrowed, is first kept in a hidden local (`semaManage`,
/// `semaEnsureAddressable`). `w.in_local` is set for it. `w.after_call` is set when a part that the literal evaluates
/// before the one that is read can run code of the program (`W2{k: swap(), p: &h.m.*}.p`).
fn tempSlot(c: *cy.Chunk, slot: **ir.Expr, w: *Wrapped) ?**ir.Expr {
    const expr = slot.*;
    switch (expr.code) {
        // A struct or an array literal, or an option made from a value (`?W(W{..})`).
        .init, .lift, .init_case => return slot,
        .local => {
            const decl = (hiddenLocalDecl(c, expr) orelse return null).cast(.declare_local);
            if (decl.init == null) return null;
            // `?*Expr` that is not null has the layout of `*Expr`.
            const init_slot: **ir.Expr = @ptrCast(&decl.init);
            const res = tempSlot(c, init_slot, w) orelse return null;
            w.in_local = true;
            return res;
        },
        .field => {
            const field = expr.cast(.field);
            const rec_slot = tempSlot(c, &field.rec, w) orelse return null;
            return partSlot(c, rec_slot.*, .struct_t, field.idx, w);
        },
        .deref => {
            const inner = expr.cast(.deref).expr;
            switch (inner.code) {
                // An element at a constant index (`[1]W{...}[0]`).
                .call => {
                    const call = inner.cast(.call);
                    if (!builtinIndex(c, call.func) or call.numArgs != 2) return null;
                    if (call.args[0].code != .address_of) return null;
                    const idx = constIndex(call.args[1]) orelse return null;
                    const vec_slot = tempSlot(c, &call.args[0].cast(.address_of).expr, w) orelse return null;
                    return partSlot(c, vec_slot.*, null, idx, w);
                },
                // The payload of an option (`O{o: &m.*}.o.?`).
                .unwrap_addr => {
                    const choice = inner.cast(.unwrap_addr).choice;
                    if (choice.code != .address_of) return null;
                    const opt_slot = tempSlot(c, &choice.cast(.address_of).expr, w) orelse return null;
                    return payloadSlot(opt_slot);
                },
                else => return null,
            }
        },
        .unwrap_nz => {
            const opt_slot = tempSlot(c, &expr.cast(.unwrap_nz).option, w) orelse return null;
            return payloadSlot(opt_slot);
        },
        .call => {
            // An option made by a conversion (`?&M(&m.*)`): the builtin `@init` of the option's literal.
            const call = expr.cast(.call);
            if (call.numArgs != 1 or !builtinFunc(c, call.func, "@init")) return null;
            if (call.args[0].code != .init) return null;
            return @constCast(&call.args[0]);
        },
        else => return null,
    }
}

/// Whether `func` is the builtin function `name`.
pub fn builtinFunc(c: *cy.Chunk, func: *cy.Func, name: []const u8) bool {
    if (!std.mem.eql(u8, func.name(), name)) return false;
    const decl = func.decl orelse return false;
    return c.compiler.chunks.items[decl.src()].is_builtin;
}

/// The slot of the part `idx` of the literal `lit`: a field of a struct (`kind`), else an element of an array.
fn partSlot(c: *cy.Chunk, lit: *ir.Expr, kind: ?cy.types.TypeKind, idx: usize, w: *Wrapped) ?**ir.Expr {
    if (lit.code != .init) return null;
    if (kind) |k| {
        if (lit.type.kind() != k) return null;
    } else switch (lit.type.kind()) {
        .struct_t => return null,
        else => {},
    }
    const init = lit.cast(.init);
    if (idx >= init.nargs) return null;
    for (init.args[0..idx]) |arg| {
        if (sema_move.mayRunScript(c, arg)) w.after_call = true;
    }
    return &init.args[idx];
}

/// The slot of the payload of the option value at `slot` (`.init_case`, `.lift`, the literal of an option `{tag,
/// payload}`), or the slot itself.
fn payloadSlot(slot: **ir.Expr) **ir.Expr {
    var cur = slot;
    while (true) {
        switch (cur.*.code) {
            .lift => cur = &cur.*.cast(.lift).child,
            .init_case => cur = &cur.*.cast(.init_case).child,
            .init => {
                const init = cur.*.cast(.init);
                if (cur.*.type.kind() != .option or init.nargs != 2) return cur;
                cur = &init.args[1];
            },
            else => return cur,
        }
    }
}

fn constIndex(expr: *ir.Expr) ?usize {
    return switch (expr.code) {
        .const8 => expr.cast(.const8).val,
        .const16 => expr.cast(.const16).val,
        .const32 => expr.cast(.const32).val,
        .const64 => std.math.cast(usize, expr.cast(.const64).val),
        else => null,
    };
}

/// The slot of the part of a literal that lends the place at `slot`. This is the borrow in the literal that the place
/// is reached through (`&m.*` of `&W{p: &m.*}.p.xs`), or the literal that holds the place (`W{p: &m.*}` of the receiver
/// of `W{p: &m.*}.wfirst()`).
fn lentTempSlot(c: *cy.Chunk, slot: **ir.Expr, w: *Wrapped) ?**ir.Expr {
    var cur = slot;
    while (true) {
        if (tempSlot(c, cur, w)) |res| return res;
        const expr = cur.*;
        switch (expr.code) {
            .field => {
                const rec = &expr.cast(.field).rec;
                if (isBorrowType(rec.*.type)) return tempSlot(c, rec, w) orelse lentTempSlot(c, rec, w);
                if (rec.*.type.kind() == .pointer) return null;
                cur = rec;
            },
            .deref => {
                const inner = &expr.cast(.deref).expr;
                if (inner.*.code == .call) {
                    const call = inner.*.cast(.call);
                    if (!builtinIndex(c, call.func) or call.numArgs == 0) return null;
                    if (call.args[0].code != .address_of) return null;
                    cur = &call.args[0].cast(.address_of).expr;
                    continue;
                }
                if (isBorrowType(inner.*.type)) return tempSlot(c, inner, w) orelse lentTempSlot(c, inner, w);
                return null;
            },
            .unwrap_nz => cur = &expr.cast(.unwrap_nz).option,
            else => return null,
        }
    }
}

/// The literal at the root of the path `expr` (`W3{..}` of `W3{..}.p.xs`), through fields, borrows, elements, unwraps
/// and hidden locals. Null when the path does not start at a literal.
fn tempRoot(c: *cy.Chunk, expr: *ir.Expr) ?*ir.Expr {
    var cur = expr;
    while (true) {
        switch (cur.code) {
            .init, .lift, .init_case => return cur,
            .local => {
                const decl = (hiddenLocalDecl(c, cur) orelse return null).cast(.declare_local);
                cur = decl.init orelse return null;
            },
            .field => cur = cur.cast(.field).rec,
            .deref => {
                const inner = cur.cast(.deref).expr;
                if (inner.code == .call) {
                    const call = inner.cast(.call);
                    if (!builtinIndex(c, call.func) or call.numArgs == 0) return null;
                    if (call.args[0].code != .address_of) return null;
                    cur = call.args[0].cast(.address_of).expr;
                } else cur = inner;
            },
            .unwrap_nz => cur = cur.cast(.unwrap_nz).option,
            .unwrap_addr => cur = cur.cast(.unwrap_addr).choice,
            .address_of => cur = cur.cast(.address_of).expr,
            .call => {
                const call = cur.cast(.call);
                if (call.numArgs != 1 or !builtinFunc(c, call.func, "@init")) return null;
                cur = call.args[0];
            },
            else => return null,
        }
    }
}

/// The local at the root of the path `expr` (`w` of `w.p.xs`), through hidden locals that copy another local (the
/// receiver `(if (c) W{..} else W{..}).wfirst()` copies the value of the branches).
fn rootLocal(c: *cy.Chunk, expr: *ir.Expr) ?*ir.Expr {
    var cur = expr;
    while (true) {
        switch (cur.code) {
            .local => {
                const decl = (hiddenLocalDecl(c, cur) orelse return cur).cast(.declare_local);
                const init = decl.init orelse return cur;
                if (init.code != .local) return cur;
                cur = init;
            },
            .field => cur = cur.cast(.field).rec,
            .deref => {
                const inner = cur.cast(.deref).expr;
                if (inner.code == .call) {
                    const call = inner.cast(.call);
                    if (call.numArgs == 0 or call.args[0].code != .address_of) return null;
                    cur = call.args[0].cast(.address_of).expr;
                } else cur = inner;
            },
            .unwrap_nz => cur = cur.cast(.unwrap_nz).option,
            .unwrap_addr => cur = cur.cast(.unwrap_addr).choice,
            .address_of => cur = cur.cast(.address_of).expr,
            else => return null,
        }
    }
}

/// The value at the start of a chain of `scope` calls that take their argument by value (`VS{..}.sp` of
/// `VS{..}.sp[..]`). The result of the chain points into that value, so both have the same borrows. Null when `slot` is
/// not such a call.
fn scopeValueBase(slot: **ir.Expr) ?**ir.Expr {
    var cur = slot;
    while (cur.*.code == .call) {
        const call = cur.*.cast(.call);
        const idx = call.func.sig.scope_param_idx;
        if (idx == cy.NullU8 or idx >= call.numArgs) return null;
        const params = call.func.sig.params();
        if (idx < params.len) {
            switch (params[idx].get_type().kind()) {
                .borrow, .ex_borrow => return null,
                else => {},
            }
        }
        cur = @constCast(&call.args[idx]);
    }
    return if (cur == slot) null else cur;
}

/// Whether `expr` (`.local`) reads a hidden local, which the program cannot assign.
pub fn isHiddenLocal(c: *cy.Chunk, expr: *ir.Expr) bool {
    return hiddenLocalDecl(c, expr) != null;
}

/// The declaration of the hidden local that `expr` reads in the current function. This is the last local with its id.
fn hiddenLocalDecl(c: *cy.Chunk, expr: *ir.Expr) ?*ir.Stmt {
    const l = hiddenLocalVar(c, expr) orelse return null;
    return l.inner.local.declIrStart;
}

/// The hidden local of the function that `expr` (`.local`) reads, live or dead.
fn hiddenLocalVar(c: *cy.Chunk, expr: *ir.Expr) ?*sema.Local {
    const ir_id = expr.cast(.local).id;
    var k = c.varStack.items.len;
    while (k > c.proc().varStart) {
        k -= 1;
        const l = &c.varStack.items[k];
        if ((l.type == .local or l.type == .dead) and l.inner.local.id == ir_id) {
            // A hidden parameter (`$self` of a trait thunk) has no declaration.
            if (!l.inner.local.hidden or l.inner.local.isParam) return null;
            return l;
        }
    }
    return null;
}

fn isBorrowType(t: *cy.Type) bool {
    return switch (t.kind()) {
        .borrow, .ex_borrow => true,
        else => false,
    };
}

fn isConst(expr: *ir.Expr) bool {
    return switch (expr.code) {
        .const8, .const16, .const32, .const64, .string => true,
        else => false,
    };
}

/// Whether marking `place` reads the pointer of its last hop into a hidden local (`anchorOf`, `holdPointer`).
fn pathHolds(place: *ir.Expr) bool {
    var cur = place;
    while (true) {
        switch (cur.code) {
            .field => {
                const rec = cur.cast(.field).rec;
                switch (rec.type.kind()) {
                    .pointer => return rec.code != .local,
                    .borrow, .ex_borrow, .borrow_trait => return false,
                    else => cur = rec,
                }
            },
            .deref => {
                const inner = cur.cast(.deref).expr;
                if (inner.code == .call) {
                    const call = inner.cast(.call);
                    if (call.numArgs == 0 or call.args[0].code != .address_of) return false;
                    cur = call.args[0].cast(.address_of).expr;
                    continue;
                }
                return inner.type.kind() == .pointer and inner.code != .local;
            },
            .unwrap_nz => cur = cur.cast(.unwrap_nz).option,
            else => return false,
        }
    }
}

fn reportWrappedAfterCall(c: *cy.Chunk, node: *ast.Node) anyerror {
    return c.reportErrorFmt("`{}` borrows a place behind a reference, but an earlier call in the same argument could change that reference. Keep the reference in a local first (`n := ...`), then borrow through it.", &.{v(placeText(c, node))}, node);
}

/// Reports a borrow in a field of a value that is kept in a hidden local (`usew(V{w: W{p: &h.m.*}, s: 'x'}.w)`). The marks
/// would read the last reference to the borrowed place again, after the statements that come before the call (N-19).
fn reportWrappedInLocal(c: *cy.Chunk, node: *ast.Node) anyerror {
    return c.reportErrorFmt("`{}` borrows a place behind a reference inside a value of which only a field is passed, so the call cannot check the borrow while it runs. Keep the reference in a local first (`n := ...`), then borrow through it.", &.{v(placeText(c, node))}, node);
}

/// Rejects an argument that is the value of an `if` or `switch` expression or of `?else` whose branches borrow places
/// behind a reference (`usew(if (c) W{p: &m.*} else ...)`). The call does not know which branch ran, so it cannot mark
/// the places. A local that keeps the value marks them (`keptPlaces`).
fn checkBranchArg(c: *cy.Chunk, arg: *ir.Expr) !void {
    if (arg.code != .local) return;
    const id = arg.cast(.local).id;
    const depth = c.semaProcs.items.len;
    for (c.alias_created.items) |e| {
        if (e.proc != depth or e.slice or !e.branch_result or e.expr.code != .local) continue;
        if (e.expr.cast(.local).id != id) continue;
        return c.reportErrorFmt("An argument borrows `{}` behind a reference through an `if` or `switch` expression, `?else` or `!else`. The call cannot check such a borrow while it runs. Keep the value in a local first (`w := ...`), then pass it.", &.{v(placeText(c, e.placeNode()))}, arg.node);
    }
}

const ScopeReceiver = struct {
    /// The borrowed place. Null when the call borrows the target of a reference that a borrow points to (`first_of(hr)`
    /// of `hr &^H`). Whoever lent `hr` marked the reference itself.
    place: ?*ir.Expr,
    /// The target of the reference at `place` (`h.*` of `pick(&h)` for `scope hr &^H`). The callee can return a borrow
    /// of a place behind that reference (N-12). `checkReturnHops` rejects one that goes through a further reference.
    target: ?*ir.Expr,
    ex: bool,
    /// The borrow argument (`&h.xs`).
    node: *ast.Node,
    /// The reference whose target the call borrows is read with a call (`first_of(href(&w))`), so its target cannot be
    /// read again to mark it. A caller that needs the mark reports an error (`reportUnheldRef`).
    unheld: bool = false,
    /// With `unheld`: the call is a method of a trait object (`d.fst()` of `d ^Dyn[Fst]`). The mark would need the
    /// type and size of the object, which are not known.
    trait: bool = false,
    /// The call takes the reference `^T` by value (`go(h)` of `scope h ^H`), so it marks nothing itself.
    by_value: bool = false,
    /// With `trait`: the `^Dyn[T]` is an argument of a `scope` function (`go(d)` of `scope d ^Dyn[T]`, `go(&d)`).
    trait_arg: bool = false,
    /// With `trait`: that `^Dyn[T]`, or null when it cannot be read again.
    dyn: ?*ir.Expr = null,
    /// `BorrowedPlace.declared` of `place` and `target`.
    declared: bool = false,
};

/// The place that a value returned by a `scope` call borrows: `G` of `G.span()` or of `G.span()[1..]`, `h.*` of
/// `h.first()` for `h ^H` (N-11). Null when `expr` is not such a call or the borrowed argument is not a place.
fn scopeReceiver(c: *cy.Chunk, expr: *ir.Expr) !?ScopeReceiver {
    var cur = expr;
    var declared = false;
    while (true) {
        // A borrow given as an option (`?&str(d.fst())` passes `d.fst()` lifted to `?&str`, N-43).
        while (cur.code == .lift or cur.code == .init_case) {
            cur = if (cur.code == .lift) cur.cast(.lift).child else cur.cast(.init_case).child;
        }
        if (cur.code == .init and cur.type.kind() == .option) {
            const init = cur.cast(.init);
            for (init.args[0..init.nargs]) |arg| {
                if (try scopeReceiver(c, arg)) |rec| return rec;
            }
            return null;
        }
        // A borrow read out of what a `scope` call returned (`rw(d).p`, `ro(d).?`, `d.res()!`, N-161, N-167).
        switch (cur.code) {
            .field, .deref, .unwrap_nz, .case, .local => {
                if (!cur.type.info.borrow_only) return null;
                cur = tempCallUnder2(c, cur, &declared) orelse return null;
            },
            else => {},
        }
        var arg: *ir.Expr = undefined;
        var param_t: *cy.Type = undefined;
        var ex = false;
        if (cur.code == .call_trait) {
            if (!cur.type.info.borrow_only) return null;
            const call = cur.cast(.call_trait);
            // A trait declaration binds a returned borrow to the receiver without naming it (`cy.NullU8`).
            if (call.scope_idx == cy.NullU8 or call.scope_idx == 0) {
                // A borrow that a method of a trait object returns borrows the object behind the reference.
                return .{ .place = null, .target = null, .ex = false, .node = call.trait.node, .unheld = true, .trait = true,
                    .dyn = substOrig(c, call.trait) };
            }
            if (call.scope_idx >= call.nargs) return null;
            // The result borrows another argument (`d.sel(&s)`), not the object.
            arg = call.args[call.scope_idx];
            param_t = arg.type;
            ex = arg.type.kind() == .ex_borrow;
        } else {
            if (cur.code != .call) return null;
            const call = cur.cast(.call);
            const idx = call.func.sig.scope_param_idx;
            if (idx == cy.NullU8 or idx >= call.numArgs) return null;
            arg = call.args[idx];
            // A receiver (`d.items()` of `d ^H`) is given as the reference, for a parameter `&H`.
            const params = call.func.sig.params();
            param_t = if (idx < params.len) params[idx].get_type() else arg.type;
            ex = param_t.kind() == .ex_borrow;
        }
        const by_value = param_t.isRefPointer();
        // A reference lent as a borrow of its target by a conversion (`first(m)` of `m ^M` for `scope n &M`).
        if (arg.code == .bitcast and arg.cast(.bitcast).expr.type.isRefPointer()) arg = arg.cast(.bitcast).expr;
        // A borrow given as a trait object (`its(&h.*)` for `scope d &Dyn[T]`).
        if (arg.code == .trait and arg.type.kind() == .borrow_trait) {
            arg = arg.cast(.trait).ref;
            if (arg.code == .bitcast and arg.cast(.bitcast).expr.type.isRefPointer()) arg = arg.cast(.bitcast).expr;
        }
        if (arg.code == .address_of) {
            const place = arg.cast(.address_of).expr;
            var res: ScopeReceiver = .{ .place = place, .target = null, .ex = ex, .node = arg.node, .declared = declared };
            if (place.type.isRefPointer()) {
                // A path that releases a key cannot be read again to mark the target. `holdScopeKeys` left no such
                // path.
                if (plainPath(c, place) and !takesKey(c, place)) {
                    res.target = try c.ir.newExpr(.deref, place.type.cast(.pointer).child_t, arg.node, .{ .expr = place });
                } else res.unheld = true;
            } else if (place.type.kind() == .ref_trait) {
                // `go(&d)` of `scope d &^Dyn[T]`: the result can borrow the object.
                res.unheld = true;
                res.trait = true;
                res.trait_arg = true;
                res.dyn = place;
            }
            return res;
        }
        if (arg.type.kind() == .ref_trait) {
            // A `^Dyn[T]` given by value (`go(d)` of `scope d ^Dyn[T]`): the result borrows its object.
            return .{ .place = null, .target = null, .ex = false, .node = arg.node, .unheld = true, .trait = true, .trait_arg = true, .dyn = copiedFrom(c, arg) };
        }
        if (arg.type.isRefPointer()) {
            // A reference lent as the borrow of its target (`h.first()` of `h ^H`).
            if (!plainPath(c, arg)) return .{ .place = null, .target = null, .ex = ex, .node = arg.node, .unheld = true };
            const place = try c.ir.newExpr(.deref, arg.type.cast(.pointer).child_t, arg.node, .{ .expr = arg });
            return .{ .place = place, .target = null, .ex = ex, .node = arg.node, .by_value = by_value, .declared = declared };
        }
        switch (arg.type.kind()) {
            .borrow, .ex_borrow => {
                const ref_t = arg.type.getRefLikeChild().?;
                if (ref_t.kind() == .ref_trait) {
                    const ref = try c.ir.newExpr(.deref, ref_t, arg.node, .{ .expr = arg });
                    return .{ .place = null, .target = null, .ex = ex, .node = arg.node, .unheld = true, .trait = true, .trait_arg = true, .dyn = ref };
                }
                if (ref_t.isRefPointer()) {
                    // A borrow of a reference (`first_of(p)` of `p := &h`, a parameter `hr &^H`): the callee can
                    // return a borrow of a place behind its target.
                    if (!plainPath(c, arg)) return .{ .place = null, .target = null, .ex = ex, .node = arg.node, .unheld = true };
                    const ref = try c.ir.newExpr(.deref, ref_t, arg.node, .{ .expr = arg });
                    const target = try c.ir.newExpr(.deref, ref_t.cast(.pointer).child_t, arg.node, .{ .expr = ref });
                    return .{ .place = null, .target = target, .ex = ex, .node = arg.node, .declared = declared };
                }
            },
            else => {},
        }
        // A span local given to a `scope` parameter (`pick(cs)` of `scope cs [&]C`): the result can borrow its elements,
        // which the call that takes the result marks (`markReceiver`, N-230).
        if (arg.code == .local and isMarkedSpan(c, arg.type)) {
            return .{ .place = arg, .target = null, .ex = ex, .node = arg.node, .declared = declared };
        }
        // A `scope` argument passed by value (`self[a..b]` of `scope Span`) points where its borrows point.
        cur = arg;
    }
}

/// Adds to `out` the places behind a reference that `place` is read out of through the result of `scope` calls
/// (`&go(d)[0]`, `&viar(&h)[0]`), when those calls do not mark them. Such a place is one of these:
/// - the target of a reference that is given by value or that a borrow argument points to
/// - the receiver of a builtin function that marks nothing (`h.rows.span()`, `marksReceiver`)
///
/// The other borrow arguments are marked to the end of the statement. `declared_` is `BorrowedPlace.declared` of
/// `place`.
fn unmarkedPlacesUnder(c: *cy.Chunk, place_: *ir.Expr, declared_: bool, out: *std.ArrayListUnmanaged(BorrowedPlace)) !void {
    var place = place_;
    var declared = declared_;
    while (true) {
        const call = tempCallUnder2(c, place, &declared) orelse return;
        const rec = (try scopeReceiver(c, call)) orelse return;
        declared = declared or rec.declared;
        if (rec.unheld) {
            // The object of a method call is marked to the end of the statement (`markTraitReceiver`).
            if (rec.trait and !rec.trait_arg) return;
            return reportUnheldRef(c, rec);
        }
        if (rec.target) |target| try out.append(c.alloc, .{ .place = target, .ex = rec.ex, .node = rec.node, .declared = declared });
        place = rec.place orelse return;
        if (rec.by_value or !marksReceiver(c, call)) try out.append(c.alloc, .{ .place = place, .ex = rec.ex, .node = rec.node, .declared = declared });
    }
}

/// Whether the `scope` call `expr` marked its receiver itself, to the end of the statement (`markCallArgs`). A builtin
/// function that runs no code of the program (`h.rows.span()`) marks nothing.
fn marksReceiver(c: *cy.Chunk, expr: *ir.Expr) bool {
    if (expr.code != .call) return true;
    const call = expr.cast(.call);
    return callMayRunScript(c, call.func, call.args[0..call.numArgs], &.{});
}

fn checkArgsUnmarkedLater(c: *cy.Chunk, args: []const *ir.Expr, skip: []const bool) !void {
    for (args, 0..) |arg, i| {
        if (i >= skip.len or !skip[i]) try checkUnmarkedLater(c, arg);
    }
}

/// Rejects a value whose borrow is not marked, when something evaluated after the borrow could change the borrowed
/// place (N-162, N-164, N-168). The value is read out of one of these:
/// - a `scope` call that marks nothing (`go(d)[i]` of `scope d ^E`), as in `go(d)[set(h)]` and `two(&go(d)[0], set(h))`
/// - a branch value, whose marks ended with the branch (`(if (c) d.items() else ...)[set(h)]`)
///
/// `noteCallOfCreated` finds the other borrows.
fn checkUnmarkedLater(c: *cy.Chunk, arg: *ir.Expr) !void {
    if (!arg.type.info.borrow_only and !isBorrowType(arg.type)) return;
    var cur = arg;
    while (tempCallUnder(c, cur)) |call| {
        const rec = (try scopeReceiver(c, call)) orelse break;
        const unmarked = rec.trait_arg or rec.by_value or rec.target != null or (rec.unheld and !rec.trait) or !marksReceiver(c, call);
        if (unmarked) {
            if (createdLater(c, call.node)) |node| return reportUnmarkedLater(c, node);
        }
        cur = rec.place orelse break;
    }
    // The value of a branch expression, also under `scope` calls (`(if (c) d.items() else ...)[0..][set(h)]`).
    cur = arg;
    while (tempCallUnder(c, cur)) |call| cur = scopeArgOf(call) orelse return;
    const depth = c.semaProcs.items.len;
    while (true) {
        while (cur.code == .case) cur = cur.cast(.case).child;
        const root = rootLocal(c, cur) orelse return;
        const id = root.cast(.local).id;
        for (c.alias_created.items) |e| {
            if (e.proc != depth or e.slice or !e.branch_result or !e.later or e.expr.code != .local) continue;
            if (e.expr.cast(.local).id == id) return reportUnmarkedLater(c, e.placeNode());
        }
        // A field of the value in a hidden local of its own (`(if (c) rws(d) else ...).p[set(h)]`).
        cur = tempSrc(c, root) orelse return;
    }
}

/// The place node of the `scope` call at `node` when something after it could change the place (`CreatedBorrow.later`).
/// When an overload probe analyzed the call more than once, a discarded copy does not count against the one that was
/// kept.
fn createdLater(c: *cy.Chunk, node: *ast.Node) ?*ast.Node {
    var place_node: ?*ast.Node = null;
    for (c.alias_created.items) |e| {
        if (e.proc != c.semaProcs.items.len or e.slice or e.expr.node != node or !e.call_only) continue;
        if (!e.later) return null;
        place_node = e.placeNode();
    }
    return place_node;
}

/// Clears `CreatedBorrow.later` of the `scope` calls that `arg` is read out of. A call that ran took `arg` and marked
/// what it borrows, so a change counts again only from here.
fn clearUnmarkedLater(c: *cy.Chunk, arg: *ir.Expr) !void {
    var cur = arg;
    while (tempCallUnder(c, cur)) |call| {
        clearCreated(c, call.node, c.semaProcs.items.len, true, false);
        const rec = (try scopeReceiver(c, call)) orelse return;
        cur = rec.place orelse return;
    }
}

fn reportUnmarkedLater(c: *cy.Chunk, node: *ast.Node) anyerror {
    return c.reportErrorFmt("A value borrows `{}` behind a reference, but a later index or argument could change the place before the borrow is used. Compute that index or argument in a statement before this one.", &.{v(placeText(c, node))}, node);
}

/// Whether `expr` gives the same value when it is read again. This holds for fields, dereferences and unwraps of a
/// local or a global, and for elements of a list or a map at a local or a constant index (`hs[i]`, `m['a']`) or at a
/// copy of a key (`copiedKey`).
fn plainPath(c: *cy.Chunk, expr: *ir.Expr) bool {
    return switch (expr.code) {
        .local, .global, .captured => true,
        .field => plainPath(c, expr.cast(.field).rec),
        .deref => {
            const inner = expr.cast(.deref).expr;
            if (inner.code != .call) return plainPath(c, inner);
            const call = inner.cast(.call);
            // Only the index of a builtin type: another call (`href(&w).*`, an `@index_addr` of the program) can
            // run code and give another value when it is read again.
            if (!builtinIndex(c, call.func)) return false;
            if (call.numArgs == 0 or call.args[0].code != .address_of) return false;
            if (!plainPath(c, call.args[0].cast(.address_of).expr)) return false;
            for (call.args[1..call.numArgs]) |arg| {
                switch (arg.code) {
                    .local, .const8, .const16, .const32, .const64, .string => {},
                    else => if (copiedKey(arg) == null) return false,
                }
            }
            return true;
        },
        .unwrap_nz => plainPath(c, expr.cast(.unwrap_nz).option),
        else => false,
    };
}

/// Whether `func` is the `@index_addr` of a builtin type (`List`, `Map`), which runs no code of the program.
pub fn builtinIndex(c: *cy.Chunk, func: *cy.Func) bool {
    return builtinFunc(c, func, "@index_addr");
}

/// Rejects a borrow that a `scope` call returned through the target of a reference that is read with a call, when
/// the borrow is kept past the call (`ScopeReceiver.unheld`).
fn reportUnheldRef(c: *cy.Chunk, rec: ScopeReceiver) anyerror {
    const node = rec.node;
    if (rec.trait_arg) {
        return c.reportErrorFmt("A `scope` call borrows the object of `{}`, which it takes as a trait object. The borrow that it returns cannot be kept by a local, or by a call that can change the object. Read the value in the same expression, or take the concrete type.", &.{v(placeText(c, node))}, node);
    }
    if (rec.trait) {
        return c.reportErrorFmt("A method of the trait object `{}` returns a borrow. The borrow cannot be kept by a local, or by a call that can change the object, because the object behind the reference cannot be checked while the borrow lives. Read the value in the same expression (`print(d.fst().*)`), or call the method on the concrete type.", &.{v(placeText(c, node))}, node);
    }
    return c.reportErrorFmt("A `scope` call borrows the target of the reference `{}`, which is read with a call, and the returned borrow is kept after the call. Keep the reference in a local first (`n := ...`), then pass it.", &.{v(placeText(c, node))}, node);
}

/// The argument array of a call, the key of its marks.
fn callKey(expr: *ir.Expr) ?usize {
    return switch (expr.code) {
        .call => @intFromPtr(expr.cast(.call).args),
        .call_ptr => @intFromPtr(expr.cast(.call_ptr).args),
        .call_union => @intFromPtr(expr.cast(.call_union).args),
        .call_trait => @intFromPtr(expr.cast(.call_trait).args),
        else => null,
    };
}

/// Ends the marks of the call `res` when it returns, so that the rest of the statement can change the places
/// (`g.xs = plus(&g.xs)`). The result is kept in a hidden local.
/// The marks end with the statement instead when the call returns a borrow, which points into a marked place, or when
/// the call does not return.
/// The marks of a call are found by its argument array and not by their position. Analyzing the call can analyze other
/// calls in between (the destructors of a cancel pad), and a call that was matched but not made leaves its marks to the
/// statement.
pub fn endCallMarks(c: *cy.Chunk, res: sema.ExprResult, node: *ast.Node) !sema.ExprResult {
    try noteScopeCall(c, res);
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
    if (res.type.info.borrow_only or (res.type.isPointer() and !res.type.isRefPointer())) return noteScopeMarks(c, res, key, ids.items);
    switch (res.type.kind()) {
        .borrow, .ex_borrow, .borrow_trait => return noteScopeMarks(c, res, key, ids.items),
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

/// Records the marks `ids` of the call with the argument array `key`, which hold until the statement ends because the
/// call returned a borrow (`Chunk.alias_scope_marks`).
fn noteScopeMarks(c: *cy.Chunk, res: sema.ExprResult, key: usize, ids: []const sema.LocalId) !sema.ExprResult {
    for (ids) |id| {
        if (id == cy.NullId) continue;
        try c.alias_scope_marks.append(c.alloc, .{ .key = key, .id = id });
    }
    return res;
}

/// The marks of the statement that the checks of a write pass at runtime (`core.zig` `borrow_own`). Each check passes
/// them only while it runs (`pushCheck`), so nothing of the program runs while they are passed.
///
/// The statement holds a mark for each `scope` call that returned a borrow, until it ends (`endCallMarks`). A write
/// that the statement makes after such a call would meet these marks, though no call or loop up the stack borrows the
/// place (N-249):
/// - The place of the write is reached through such calls (`GB[0] = v` with an `@index_addr` of the program marks `GB`,
///   `p.b[k].s = v` marks `p.b`, `first(&G).* = v` marks `G`). The write is the use of the borrows that they returned.
/// - With `all`, the write is the last step of an assignment. The right side was evaluated into a value that owns its
///   memory, so every borrow that a `scope` call of the statement returned was used up (`GB[0] = GB[1]`,
///   `q.b[0].s += 'z'`, which reads the place first).
/// Without `all`, a call still runs with its arguments after the check (`sema_move.finishGlobalTake`, a builtin that
/// gets the place exclusively), and only the marks of the calls on the way to the place are passed.
///
/// The checks still meet every other mark: a call or a loop up the stack, a local, another fiber. The marks stay in
/// place, so a change of the place by the code that the statement runs (the right side, the `@index_addr` itself) still
/// panics there.
const OwnMarks = struct {
    ids: std.ArrayListUnmanaged(sema.LocalId) = .empty,

    fn begin(c: *cy.Chunk, place: *ir.Expr, all: bool) !OwnMarks {
        var self: OwnMarks = .{};
        errdefer self.ids.deinit(c.alloc);
        const marks = c.alias_scope_marks.items[@min(c.alias_stmt_scope_marks, c.alias_scope_marks.items.len)..];
        if (marks.len == 0) return self;
        if (all) {
            for (marks) |m| try self.add(c, m.id);
        } else {
            var cur = place;
            // The loop ends: each step goes into a part of the expression.
            while (true) {
                switch (cur.code) {
                    .field => cur = cur.cast(.field).rec,
                    .deref => cur = cur.cast(.deref).expr,
                    .unwrap_nz => cur = cur.cast(.unwrap_nz).option,
                    .unwrap_addr => cur = cur.cast(.unwrap_addr).choice,
                    .address_of => cur = cur.cast(.address_of).expr,
                    .bitcast => cur = cur.cast(.bitcast).expr,
                    .local => cur = tempSrc(c, cur) orelse break,
                    .call => {
                        const call = cur.cast(.call);
                        const key = @intFromPtr(call.args);
                        for (marks) |m| {
                            if (m.key == key) try self.add(c, m.id);
                        }
                        // The result borrows the `scope` argument, or the receiver of a builtin access.
                        var idx: usize = call.func.sig.scope_param_idx;
                        if (idx == cy.NullU8) idx = 0;
                        if (idx >= call.numArgs) break;
                        cur = call.args[idx];
                    },
                    else => break,
                }
            }
        }
        return self;
    }

    fn add(self: *OwnMarks, c: *cy.Chunk, id: sema.LocalId) !void {
        // A local that a probe of an overload declared is gone (`checkAmbiguousCall`).
        if (id >= c.varStack.items.len or c.varStack.items[id].type != .local) return;
        if (c.varStack.items[id].decl_t != c.sema.borrow_mark_fn.sig.ret) return;
        if (std.mem.indexOfScalar(sema.LocalId, self.ids.items, id) != null) return;
        try self.ids.append(c.alloc, id);
    }

    /// Runs `body(c, args)` with the marks passed for its checks (`pushCheck`).
    fn run(self: *OwnMarks, c: *cy.Chunk, comptime body: anytype, args: anytype) !void {
        defer self.ids.deinit(c.alloc);
        const saved = c.alias_own;
        c.alias_own = self.ids.items;
        defer c.alias_own = saved;
        try @call(.auto, body, .{c} ++ args);
    }

    fn emit(c: *cy.Chunk, ids: []const sema.LocalId, on: bool, node: *ast.Node) !void {
        for (ids) |id| {
            const args = try c.ir.allocArray(*ir.Expr, 2);
            args[0] = try markIdOf(c, c.varStack.items[id].inner.local.id, node);
            args[1] = (if (on) try sema_lit.semaTrue(c, node) else try sema_lit.semaFalse(c, node)).ir;
            const call = try sema_call.sema_call_ir(c, c.sema.borrow_own_fn, args, node);
            _ = try c.ir.pushStmt(.discard, node, .{ .expr = call.ir });
        }
    }
};

/// Whether a call of `callee` can run code of the program. Like `sema_move.mayRunScript`, and a function value or a
/// trait object argument can be called back. A call that suspends a fiber or resumes one runs code of the program
/// (`#[runs_script]`).
fn callMayRunScript(c: *cy.Chunk, callee: ?*cy.Func, args: []const *ir.Expr, skip: []const bool) bool {
    const func = callee orelse return true;
    if (func.type == .userLambda) return true;
    // `==` of a type that carries no code of the program (`xs[i] == xs[j]` of `[]str`) is builtin code, so the
    // elements that it borrows need no marks for the call.
    if (func.instance != null and !(std.mem.eql(u8, func.name(), "@eq") and cy.sema_call.builtinInstanceRunsNone(c, func))) return true;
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

/// Whether the call of `callee` on a taken place can run code of the program, which could change the place. A method that
/// finds an entry of a map (`get_or_put`) calls the `hash` and `==` of its key.
pub fn takenMayChange(c: *cy.Chunk, callee: ?*cy.Func, args: []const *ir.Expr) bool {
    const func = callee orelse return true;
    // `G.append(v)` of a list of numbers runs no such code, though it is a function of an instance.
    if (cy.sema_call.builtinInstanceRunsNone(c, func)) return false;
    return callMayRunScript(c, func, args, &.{}) or cy.sema_call.mapEntryRunsScript(func);
}

/// Marks `place`, whose value a call takes out while it runs code of the program (`sema_move.finishGlobalTake`): a change
/// of the empty value there would be lost when the value moves back (N-149). A read sees the empty value.
pub fn markTaken(c: *cy.Chunk, place: *ir.Expr, node: *ast.Node) !?sema.LocalId {
    const anchor = (try anchorOf(c, place, .initTemp(), node)) orelse return null;
    return try mark(c, anchor, false, node, .initTemp());
}

/// Marks `place`, which a `for` loop borrows until the block of the loop ends.
/// Returns the mark, or null for a place that the borrow checker counts.
pub fn markLoop(c: *cy.Chunk, place: *ir.Expr, node: *ast.Node) !?sema.LocalId {
    const anchor = (try anchorOf(c, place, null, node)) orelse return null;
    return try mark(c, anchor, false, node, null);
}

/// Marks for a loop the places that the `scope` calls of `iterable` borrow and do not mark themselves (N-162).
/// - Before the iterable is evaluated into its hidden local (`evaluated` false), it marks the receivers of builtin
///   calls (`for h.rows.span() |x|:`). The call then reads the pointer of the receiver from where the mark read it.
/// - After that, it marks the target of a reference given by value or through a borrow (`for go(d) |x|:` of
///   `scope d ^E`, `for its(&d) |x|:` of `scope d &^H`), because an argument before the reference could have changed
///   it.
pub fn markLoopCalls(c: *cy.Chunk, iterable: *ir.Expr, evaluated: bool) !void {
    if (!iterable.type.info.borrow_only and !isBorrowType(iterable.type)) return;
    return markScopeCalls(c, iterable, evaluated);
}

/// `markLoopCalls` for a value, or a place, that is read out of `scope` calls.
fn markScopeCalls(c: *cy.Chunk, iterable: *ir.Expr, evaluated: bool) !void {
    var cur = iterable;
    var declared = false;
    while (tempCallUnder2(c, cur, &declared)) |call| {
        const rec = (try scopeReceiver(c, call)) orelse {
            // A branch expression as the `scope` argument has no place to follow (`for dsp(if (k == 0) &c else &e)`):
            // the lists that each branch lends (N-357).
            if (evaluated) if (scopeArgExpr(call)) |arg| {
                if (branchLocalOf(c, copiedFrom(c, arg)) != null) try markLoopArgSlices(c, call);
            };
            return;
        };
        declared = declared or rec.declared;
        if (rec.unheld) {
            // The object of a method call is marked to the end of the statement (`markTraitReceiver`).
            if (!evaluated or (rec.trait and !rec.trait_arg)) return;
            const ref = rec.dyn orelse return reportUnheldRef(c, rec);
            if (!plainPath(c, ref)) return reportUnheldRef(c, rec);
            _ = try markDyn(c, ref, rec.node, null);
            return;
        }
        if (evaluated) {
            try markLoopArgSlices(c, call);
            if (rec.target) |target| try markLoopPlace(c, try clonePlace(c, target), false, rec);
        }
        const place = rec.place orelse return;
        if (rec.by_value) {
            if (evaluated) try markLoopPlace(c, try clonePlace(c, place), false, rec);
        } else if (!evaluated and !marksReceiver(c, call) and globalOfPlace(place) == null) {
            // A place of a global is marked by `markLoopGlobalCall`.
            try markLoopPlace(c, place, declared, rec);
        }
        cur = place;
    }
}

/// Marks for a loop the elements of the managed slices that the `scope` argument of `call` lends (`for its(&rs) |x|:`,
/// N-172).
fn markLoopArgSlices(c: *cy.Chunk, call: *ir.Expr) !void {
    const scope_arg = scopeArgExpr(call) orelse return;
    var slices: std.ArrayListUnmanaged(BorrowedPlace) = .empty;
    defer slices.deinit(c.alloc);
    try collectArgSlices(c, scope_arg, call.type, &slices);
    // A branch expression as the argument (`for dsp(if (k == 0) &c else &e) |v|`): the lists of the branch that ran
    // (N-357).
    const arg = copiedFrom(c, scope_arg);
    try checkBranchArgLists(c, arg);
    try collectBranchPlaces(c, arg, false, call.node, &slices);
    try collectBranchArgSlices(c, arg, call.type, false, &slices);
    for (slices.items) |s| {
        if (s.cond.mask != 0 and condUsable(c, s.cond)) {
            if (!slicePath(c, s.place, null)) continue;
            var range = try sliceBufferArgs(c, s.place, false, s.node);
            range = try guardRange(c, range, s.cond, false, s.node);
            _ = try markRange(c, range, false, false, s.node, null);
            continue;
        }
        _ = try markSliceBuffer(c, s.place, false, false, false, s.node, null);
    }
}

/// The `scope` argument of the call or trait method call `call`, other than the receiver of a method.
fn scopeArgExpr(call: *ir.Expr) ?*ir.Expr {
    switch (call.code) {
        .call => {
            const data = call.cast(.call);
            const idx = data.func.sig.scope_param_idx;
            if (idx == cy.NullU8 or idx >= data.numArgs) return null;
            return data.args[idx];
        },
        .call_trait => {
            const data = call.cast(.call_trait);
            if (data.scope_idx == cy.NullU8 or data.scope_idx >= data.nargs) return null;
            return data.args[data.scope_idx];
        },
        else => return null,
    }
}

fn markLoopPlace(c: *cy.Chunk, place: *ir.Expr, declared: bool, rec: ScopeReceiver) !void {
    const anchor = (try anchorOf2(c, place, declared, null, rec.node)) orelse return;
    _ = try mark(c, anchor, rec.ex, rec.node, null);
}

/// Records that the capture `id` of a loop over `iterable` holds a borrow that the mark `loop_mark` of the loop checks.
/// The mark ends with the loop, so a local declared before the loop cannot keep the borrow (`checkHoldOutlives`, N-57).
/// An iterable behind a borrow (`h.xs` of `for p.* |&h|`) has no mark of its own. The capture then borrows what the
/// marks of that borrow check.
pub fn noteLoopCapture(c: *cy.Chunk, id: sema.LocalId, iterable: *ir.Expr, loop_mark: ?sema.LocalId) !void {
    if (loop_mark) |first| try c.alias_holders.append(c.alloc, .{ .holder = id, .first = first, .loop = true });
    var srcs: std.ArrayListUnmanaged(sema.LocalId) = .empty;
    defer srcs.deinit(c.alloc);
    try sourceLocals(c, iterable, &srcs);
    const end = c.alias_holders.items.len;
    for (srcs.items) |src| {
        for (0..end) |i| {
            const h = c.alias_holders.items[i];
            if (h.holder == src) try c.alias_holders.append(c.alloc, .{ .holder = id, .first = h.first, .loop = h.loop });
        }
    }
}

/// A mark that a borrow capture of a `switch` case makes (`collectCaptureMarks`).
pub const CaptureMark = union(enum) {
    place: struct { anchor: *ir.Expr, ex: bool, node: *ast.Node },
    /// The object of a `^Dyn[T]`.
    dyn: struct { ref: *ir.Expr, node: *ast.Node },
    /// The elements of a managed slice, when the branch of `cond` ran (`guardRange`).
    slice: struct { slice: *ir.Expr, node: *ast.Node, cond: BranchCond = .{} },
};

/// The control of a `switch` that a capture borrows from: the marks to make in the cases with such a capture.
/// Marks the memory of the `switch` control, the target of its hidden local `anchor` (`control.*`), for a capture by
/// borrow (`markCapture`) of a control that holds a case (N-233). The control can be in the memory of a vector
/// (`arr[0]`, `e.*` of `e := &arr[0]`, `arr[0].!inner`), which has no marks of its own, and a span of it can reorder or
/// replace the element (`sp.reverse()`). The mark covers only the control, and a write that checks no marks (a local
/// that holds the control) is not affected.
pub fn addControlMark(c: *cy.Chunk, control: *SwitchControl, anchor: *ir.Expr) !void {
    try control.marks.append(c.alloc, .{ .place = .{ .anchor = anchor, .ex = false, .node = control.node } });
}

pub const SwitchControl = struct {
    marks: std.ArrayListUnmanaged(CaptureMark) = .empty,
    /// The control as the program wrote it, before a hidden local holds it.
    expr: *ir.Expr,
    node: *ast.Node,

    pub fn deinit(self: *SwitchControl, alloc: std.mem.Allocator) void {
        self.marks.deinit(alloc);
    }
};

/// Collects in `control` the places that a borrow of the payload of the `switch` control points into (`b.c` of
/// `switch b.c:` with `case .s |&x|:`). These are the places that a loop over a borrow of the control would mark
/// (N-171). Only the cases that borrow mark them (`markCapture`), so that another case can change the control. The
/// pointers of the places are held for the statement, as for a loop.
///
/// Called before the control is evaluated into its hidden local (`evaluated` false) and again after it, like
/// `markLoopCalls`. `place` is the control as an addressable place. `created` and `global_created` are the lengths of
/// `Chunk.alias_created` and `Chunk.alias_global_created` before the control.
pub fn collectCaptureMarks(c: *cy.Chunk, control: *SwitchControl, place: *ir.Expr, created: usize, global_created: usize, evaluated: bool) !void {
    const saved = c.alias_mark_sink;
    c.alias_mark_sink = &control.marks;
    defer c.alias_mark_sink = saved;
    // The other values of a literal beside a branch value (`Q{a: if (c) &k else &j, b: &h.xs[0]}`).
    try markLiteralBorrows(c, control.expr, evaluated);
    if (!evaluated) {
        if (branchLocalUnder(c, control.expr)) |local| try markBranchOuterSlices(c, local, control.node);
    }
    if (readsBranchResult(c, control.expr, created, 0)) {
        if (!evaluated) _ = try markLoopBranches(c, control.expr, created, global_created, control.node);
        return;
    }
    // The lists that a `scope` call of the control lends, also through a borrow receiver (`t.c0()` of `t &H`) or a
    // nested call (`idc(t.c0())`), as for an argument (`markCallLists`, N-355).
    if (!evaluated) {
        if (tempCallUnder(c, control.expr)) |call| {
            if (scopeCalleeOf(c, call) != null) {
                const ex_t = if (call.type.kind() == .ex_borrow) call.type.getRefLikeChild() else null;
                try markCallLists(c, call, false, null, ex_t, control.node, null);
            }
        }
    }
    try markScopeCalls(c, control.expr, evaluated);
    if (evaluated) return;
    if (globalOfPlace(place) == null) _ = try markLoopGlobalCall(c, control.expr, control.node);
    // The slices are marked first, because `markLoop` moves a pointer of the path into a hidden local.
    try markOuterSlices(c, place, control.node);
    _ = try markLoop(c, place, control.node);
}

/// Marks what the capture `id` of a `switch` case borrows, until its last use. A local that takes the borrow from the capture
/// cannot outlive the case (`checkHoldOutlives`).
pub fn markCapture(c: *cy.Chunk, id: sema.LocalId, control: *const SwitchControl) !void {
    const first: sema.LocalId = @intCast(c.varStack.items.len);
    for (control.marks.items) |m| {
        switch (m) {
            .place => |p| _ = try mark2(c, p.anchor, p.ex, true, p.node, null),
            .dyn => |d| _ = try markDyn(c, d.ref, d.node, null),
            .slice => |s| {
                if (s.cond.mask != 0 and condUsable(c, s.cond)) {
                    var range = try sliceBufferArgs(c, s.slice, false, s.node);
                    range = try guardRange(c, range, s.cond, false, s.node);
                    _ = try markRange(c, range, false, true, s.node, null);
                } else _ = try markSliceBuffer(c, s.slice, false, true, false, s.node, null);
            },
        }
    }
    const end: sema.LocalId = @intCast(c.varStack.items.len);
    if (end > first) {
        try c.alias_holds.append(c.alloc, .{ .owner = cy.NullId, .first = first, .end = end });
        try c.alias_holders.append(c.alloc, .{ .holder = id, .first = first });
    }
    // The marks of a local that the control reads its borrow from.
    try noteLoopCapture(c, id, control.expr, null);
}

/// Records a borrow of the `switch` control when the value `res` of a case borrows from the capture `id` of the case
/// (`case .s |&x| => &x[0]`). The marks of the capture end with the case. With the record, what keeps the value of the
/// `switch` marks the payload again, as if the case had written a borrow of the control.
/// `branch_srcs` is the length of `Chunk.alias_branch_srcs` before the value. The entries after it come from the inner
/// branches of the value (`=> if (c) &x[0] else &K`).
pub fn noteCaptureValue(c: *cy.Chunk, id: sema.LocalId, control: *const SwitchControl, res: *ir.Expr, branch_srcs: usize) !void {
    if (!res.type.info.borrow_only) return;
    var srcs: std.ArrayListUnmanaged(sema.LocalId) = .empty;
    defer srcs.deinit(c.alloc);
    try sourceLocals2(c, res, &srcs, false);
    const inner = c.alias_branch_srcs.items[@min(branch_srcs, c.alias_branch_srcs.items.len)..];
    if (std.mem.indexOfScalar(sema.LocalId, srcs.items, id) == null and
        std.mem.indexOfScalar(sema.LocalId, inner, id) == null) return;
    const borrow_t = try sema.getBorrowType(c, control.expr.type);
    const borrow = try c.ir.newExpr(.address_of, borrow_t, control.node, .{ .expr = control.expr });
    try noteBorrowExpr(c, sema.ExprResult.init2(borrow));
    try sourceLocals2(c, control.expr, &c.alias_branch_srcs, false);
}

/// Marks for a loop the place in a global that the iterable reads through a `scope` call (`S.rows[i]` of
/// `S.rows[i].span()`, `M['a']` of `M['a'].span()`, N-49). The body can change the global by its name. Returns whether
/// it marked a place. Null for a path of places from the global with no such call (`S.rows[i]`), which `markLoop`
/// marks.
pub fn markLoopGlobalCall(c: *cy.Chunk, iterable: *ir.Expr, node: *ast.Node) !?bool {
    var cur = iterable;
    var steps: usize = 0;
    while (steps < 64) : (steps += 1) {
        switch (cur.code) {
            .field => cur = cur.cast(.field).rec,
            .deref => cur = cur.cast(.deref).expr,
            .unwrap_nz => cur = cur.cast(.unwrap_nz).option,
            .address_of => cur = cur.cast(.address_of).expr,
            .lift => cur = cur.cast(.lift).child,
            .init_case => cur = cur.cast(.init_case).child,
            .call => {
                const call = cur.cast(.call);
                if (call.numArgs == 0) return false;
                const arg = call.args[0];
                if (builtinIndex(c, call.func) or arg.code != .address_of) {
                    cur = arg;
                    continue;
                }
                const place = arg.cast(.address_of).expr;
                if (globalOfPlace(place) == null) {
                    cur = place;
                    continue;
                }
                const held = (try anchorOf(c, place, null, node)) orelse return false;
                _ = try mark(c, held, false, node, null);
                return true;
            },
            .local => cur = tempSrc(c, cur) orelse return false,
            .global => return null,
            else => return false,
        }
    }
    return false;
}

/// Marks the object of the `^Dyn[T]` that a trait method is called on, while the call runs (N-158). The marks of a call
/// that returns a borrow last to the end of the statement (`endCallMarks`), so also while a loop runs over the span that
/// it returned (N-43). The type of the object is not known here, so the runtime reads its size from the object.
/// The object of a `&Dyn[T]` was marked, or counted by the borrow checker, where it was lent.
/// The other arguments are evaluated first (`sema_move.seqFlush`), so that an argument that changes the object
/// (`d.put(grow(h))`) does not meet the mark.
fn markTraitReceiver(c: *cy.Chunk, ret_t: *cy.Type, args: []*ir.Expr, node: *ast.Node) !void {
    // This comes first, since it can replace `args[0]` by a copy that was read before an argument that changes the
    // place.
    try sema_move.seqFlush(c);
    try holdScopeKeys(c, &args[0], node);
    try sema_call.holdTraitReceiver(c, ret_t, args, node);
    const id = try markDyn(c, args[0], node, .initTemp());
    try c.call_marks.append(c.alloc, .{ .key = @intFromPtr(args.ptr), .id = id });
}

/// Marks the object of the `^Dyn[T]` that `ref_` reads. The runtime reads its size from the object.
fn markDyn(c: *cy.Chunk, ref_: *ir.Expr, node: *ast.Node, lifetime: ?sema.Lifetime) !sema.LocalId {
    if (c.alias_mark_sink) |sink| {
        try sink.append(c.alloc, .{ .dyn = .{ .ref = ref_, .node = node } });
        return cy.NullId;
    }
    const func = c.sema.borrow_mark_dyn_fn;
    const ref = sema.ExprResult.init2(try clonePlace(c, ref_));
    const mark_args = try c.ir.allocArray(*ir.Expr, 2);
    mark_args[0] = (try sema_expr.sema_bitcast_nocheck(c, ref, func.sig.params()[0].get_type(), node)).ir;
    mark_args[1] = (try sema_lit.semaString(c, placeText(c, node), node)).ir;
    const call = try sema_call.sema_call_ir(c, func, mark_args, node);
    const local = try sema_local.declareHiddenLocal(c, "_mark", func.sig.ret, call, node);
    if (lifetime) |l| c.varStack.items[local.id].lifetime = l;
    return local.id;
}

/// Whether `expr` is read out of the hidden local of a branch expression of the statement (`created` on), through
/// fields, unwraps, elements and the receiver of a call (`(if (c) hh.items() else ...)[0..]`).
fn readsBranchResult(c: *cy.Chunk, expr: *ir.Expr, created: usize, depth: usize) bool {
    var cur = expr;
    var steps: usize = 0;
    while (steps < 64 and depth < 8) : (steps += 1) {
        switch (cur.code) {
            .field => cur = cur.cast(.field).rec,
            .deref => cur = cur.cast(.deref).expr,
            .address_of => cur = cur.cast(.address_of).expr,
            .unwrap_nz => cur = cur.cast(.unwrap_nz).option,
            .unwrap_addr => cur = cur.cast(.unwrap_addr).choice,
            .lift => cur = cur.cast(.lift).child,
            .init_case => cur = cur.cast(.init_case).child,
            .init => {
                const init = cur.cast(.init);
                for (init.args[0..init.nargs]) |arg| {
                    if (readsBranchResult(c, arg, created, depth + 1)) return true;
                }
                return false;
            },
            .call => {
                const call = cur.cast(.call);
                if (call.numArgs == 0) return false;
                cur = call.args[0];
            },
            .local => {
                if (tempSrc(c, cur)) |src| {
                    cur = src;
                    continue;
                }
                const id = cur.cast(.local).id;
                const proc = c.semaProcs.items.len;
                for (c.alias_created.items[@min(created, c.alias_created.items.len)..]) |e| {
                    if (e.proc == proc and !e.slice and e.branch_result and e.expr.code == .local and e.expr.cast(.local).id == id) return true;
                }
                // A branch value that borrows a place of a global itself (`if (c) &G.xs else &G.xs`, N-53).
                if (declOfIrLocal(c, cur)) |decl| {
                    if (std.mem.indexOfScalar(*ir.Stmt, c.global_place_res.items, decl) != null) return true;
                }
                return false;
            },
            else => return false,
        }
    }
    return false;
}

/// The global that `place` is in, through fields, unwraps and the elements of the lists and maps it holds. Null for a
/// place behind a pointer or a borrow.
fn globalOfPlace(place: *ir.Expr) ?*ir.Expr {
    var cur = place;
    while (true) {
        switch (cur.code) {
            .global => return cur,
            .field => {
                const rec = cur.cast(.field).rec;
                switch (rec.type.kind()) {
                    .pointer, .borrow, .ex_borrow, .borrow_trait => return null,
                    else => cur = rec,
                }
            },
            .unwrap_nz => cur = cur.cast(.unwrap_nz).option,
            .deref => {
                const inner = cur.cast(.deref).expr;
                if (inner.code != .call) return null;
                const call = inner.cast(.call);
                if (call.numArgs == 0 or call.args[0].code != .address_of) return null;
                cur = call.args[0].cast(.address_of).expr;
            },
            else => return null,
        }
    }
}

/// Marks for a loop the places that the branches of the iterable's `if` or `switch` expression borrowed
/// (`for (if (c) hh.items() else ...) |x|:`, N-48). Such an iterable is read out of a hidden local. `created` is the
/// length of `Chunk.alias_created` before the iterable.
/// Returns whether the iterable is such a value.
pub fn markLoopBranches(c: *cy.Chunk, iterable: *ir.Expr, created: usize, global_created: usize, node: *ast.Node) !bool {
    // This includes a value read through the branch value (`(if ...)[0..]`, `(if ...).span()`, `(if ...)[0].tags`,
    // N-49).
    // A branch whose place cannot be marked again (`for (if (c) &ys[k + 1][0] else ...).ns |&v|`, N-320).
    if (branchLocalUnder(c, iterable) orelse placeLocalRoot(iterable)) |local| try checkBranchIndexes(c, local);
    // The lists that hold the places of the branches, which the iterator reads (`for (if (k == 0) xs[0].ns.span() else
    // ys.span()) |v|`, N-338), as for a loop over the place itself (`markOuterSlices`). For a `switch`, the cases that
    // borrow from the control mark them (`markCapture`, N-340).
    // `collectCaptureMarks` has marked those of a `switch` control.
    if (c.alias_mark_sink == null) {
        if (branchLocalUnder(c, iterable)) |local| try markBranchOuterSlices(c, local, node);
    }
    if (!readsBranchResult(c, iterable, created, 0)) return false;
    var places: std.ArrayListUnmanaged(BorrowedPlace) = .empty;
    defer places.deinit(c.alloc);
    const proc = c.semaProcs.items.len;
    for (c.alias_created.items[@min(created, c.alias_created.items.len)..]) |e| {
        if (e.proc != proc or e.slice or e.arg_only) continue;
        if (e.later) if (e.later_deinit) |type_| {
            const type_name = try c.sema.allocTypeName(type_);
            defer c.alloc.free(type_name);
            return c.reportErrorFmt("`{}` borrows a place behind a reference, but a temporary `{}` of the branch is released before the loop starts, and its `@deinit` could change the place. Keep the temporary in a local first.", &.{v(placeText(c, e.placeNode())), v(type_name)}, e.placeNode());
        };
        if (e.call_only) continue;
        try collectPlaces(c, e.expr, &places);
    }
    // A branch that borrows a place of a global itself (`for (if (c) &G.xs else &G.xs) |&x|`, N-53).
    for (c.alias_global_created.items[@min(global_created, c.alias_global_created.items.len)..]) |e| {
        if (e.proc != proc) continue;
        try collectPlaces(c, e.expr, &places);
    }
    try markLoopPlaces(c, places.items);
    return true;
}

/// Marks for a loop, or for the cases of a `switch` that borrow from the control, the places that the iterable borrows.
fn markLoopPlaces(c: *cy.Chunk, places: []const BorrowedPlace) !void {
    for (places) |p| {
        // For a place in a global (`G` of `G.items()`, `G.es[0].tags`), mark what holds it in the global. There is no
        // pointer on the way that would have to be read into a hidden local.
        if (findAnchor(p.place) == null) {
            if (globalOfPlace(p.place) == null) continue;
            const held = (try anchorOf(c, p.place, null, p.node)) orelse continue;
            _ = try mark(c, held, p.ex, p.node, null);
            continue;
        }
        const anchor = findAnchor(p.place).?;
        const copy = cloneAnchor(c, anchor) catch |err| {
            if (err != error.Unexpected) return err;
            return reportUnheldPlace(c, p.node);
        };
        if (!livePlace(c, copy)) return reportUnheldPlace(c, p.node);
        const held = (try anchorOf(c, copy, null, p.node)) orelse continue;
        _ = try mark(c, held, p.ex, p.node, null);
    }
}

/// The literal that `expr` reads, through fields, payloads and the calls of builtin containers
/// (`V.r(&h.xs[0])`, `HP{s: h.xs.span()}.s`, `HP{..}.s[0..]`).
fn literalRoot(c: *cy.Chunk, expr: *ir.Expr) ?*ir.Expr {
    var cur = expr;
    var steps: usize = 0;
    while (steps < 64) : (steps += 1) {
        switch (cur.code) {
            .field => cur = cur.cast(.field).rec,
            .unwrap_nz => cur = cur.cast(.unwrap_nz).option,
            .unwrap_addr => cur = cur.cast(.unwrap_addr).choice,
            .address_of => cur = cur.cast(.address_of).expr,
            .deref => cur = cur.cast(.deref).expr,
            .init, .init_case, .lift => return cur,
            // A literal kept in a hidden local of the statement to be addressed (`[1]W{..}[0..]`).
            .local => {
                if (tempSrc(c, cur)) |src| {
                    cur = src;
                    continue;
                }
                const id = liveLocalOfIr(c, cur.cast(.local).id) orelse return null;
                const local = c.varStack.items[id];
                if (!local.inner.local.hidden) return null;
                const init = local.inner.local.declIrStart.cast(.declare_local).init orelse return null;
                if (init.code != .init and init.code != .init_case and init.code != .lift) return null;
                return init;
            },
            .call => {
                const call = cur.cast(.call);
                // A conversion to an option (`?W(W{p: &h.xs[0]})`).
                if (call.numArgs == 1 and call.args[0].code == .init and call.args[0].type.kind() == .option and
                    builtinFunc(c, call.func, "@init")) return cur;
                // An element or a span of a builtin container (`[1]W{..}[0..]`).
                if (call.numArgs > 0 and !definedByProgram(c, call.func) and (builtinIndex(c, call.func) or call.func.sig.scope_param_idx == 0)) {
                    cur = call.args[0];
                    continue;
                }
                return null;
            },
            else => return null,
        }
    }
    return null;
}

/// Adds to `out` the values that the literal `expr` holds, through literals inside it and conversions to an option.
fn literalLeaves(c: *cy.Chunk, expr: *ir.Expr, out: *std.ArrayListUnmanaged(*ir.Expr), depth: usize) !void {
    if (depth > 16) return;
    switch (expr.code) {
        .init => {
            const init = expr.cast(.init);
            for (init.args[0..init.nargs]) |arg| try literalLeaves(c, arg, out, depth + 1);
        },
        .init_case => try literalLeaves(c, expr.cast(.init_case).child, out, depth + 1),
        .lift => try literalLeaves(c, expr.cast(.lift).child, out, depth + 1),
        .call => {
            const call = expr.cast(.call);
            if (call.numArgs == 1 and call.args[0].code == .init and call.args[0].type.kind() == .option and
                builtinFunc(c, call.func, "@init"))
            {
                return literalLeaves(c, call.args[0], out, depth + 1);
            }
            try out.append(c.alloc, expr);
            // A span or an element of a literal inside the literal (`V.s(HP{s: h.xs.span()}.s[0..])`).
            if (literalRoot(c, expr)) |inner| {
                if (inner != expr) try literalLeaves(c, inner, out, depth + 1);
            }
        },
        else => {
            try out.append(c.alloc, expr);
            // A value read out of a literal inside the literal (`V.r(W{p: &h.xs[0]}.p)`).
            if (literalRoot(c, expr)) |inner| try literalLeaves(c, inner, out, depth + 1);
        },
    }
}

/// Marks what a literal that the control of a `switch` or the iterable of a loop reads borrows (`switch V.r(&h.xs[0]):`,
/// `for HP{s: h.xs.span()}.s |x|:`, N-175). A local that keeps such a literal marks the same (`keptPlaces`,
/// `holdSliceBuffers`). Called before the value is evaluated into its hidden local (`evaluated` false) and after it,
/// like `markLoopCalls`.
/// - A borrow (`&h.xs[0]`) is marked before, as the place of a loop is (`markLoop`), with the slices that hold it.
/// - A `scope` call (`h.xs.span()`, `h.*.firstm()`) is marked as the iterable of a loop (`markScopeCalls`). A call that
///   marks its receiver while the statement runs is not marked again: an exclusive receiver would meet its own mark.
pub fn markLiteralBorrows(c: *cy.Chunk, expr: *ir.Expr, evaluated: bool) !void {
    if (!evaluated) {
        // A loop over the span that a call returns marks the buffer that it points into (`markLoopSlice`, N-327), so
        // only the owner of that buffer has to be marked (`ScopeKeep.exact_span`).
        var top = expr;
        while (top.code == .lift) top = top.cast(.lift).child;
        if ((top.code == .call or top.code == .call_trait) and isMarkedSpan(c, top.type)) {
            try noteScopeKeep(c, top, true);
            if (scopeArgOf(top)) |arg| {
                if (arg.type.info.borrow_only or isBorrowType(arg.type)) try noteIterKeeps(c, arg, 1);
            }
        } else try noteIterKeeps(c, expr, 0);
    }
    const root = literalRoot(c, expr) orelse return;
    var leaves: std.ArrayListUnmanaged(*ir.Expr) = .empty;
    defer leaves.deinit(c.alloc);
    try literalLeaves(c, root, &leaves, 0);
    for (leaves.items) |leaf| {
        const call = leaf.code == .call or leaf.code == .call_trait;
        if (call) try markScopeCalls(c, leaf, evaluated);
        if (evaluated) continue;
        // The slices of a builtin call (`rs[0].span()`) are marked below. A call that runs code of the program marks its
        // arguments while it runs, and an exclusive one would meet a mark made before it.
        if (call and marksReceiver(c, leaf)) continue;
        // The receiver of a builtin call in a global (`G.xs.span()`), which `markScopeCalls` leaves to
        // `markLoopGlobalCall`.
        if (call) _ = try markLoopGlobalCall(c, leaf, leaf.node);
        var places: std.ArrayListUnmanaged(BorrowedPlace) = .empty;
        defer places.deinit(c.alloc);
        {
            // The object of a trait method (`&d.items()[0]`) is marked by the call to the end of the statement, which
            // is the loop or the `switch` (`markTraitReceiver`). `plain` leaves it out of `places`.
            const saved = c.alias_return;
            defer c.alias_return = saved;
            c.alias_return = .plain;
            try collectPlaces(c, leaf, &places);
        }
        // A place of a global (`&G.xs[0]`) has no anchor. `markLoopPlaces` marks what holds it in the global. The
        // receiver of a builtin call is marked by `markScopeCalls`.
        if (!call) try markLoopPlaces(c, places.items);
        var slices: std.ArrayListUnmanaged(BorrowedPlace) = .empty;
        defer slices.deinit(c.alloc);
        {
            const saved_keeps = c.alias_note_keeps;
            c.alias_note_keeps = true;
            defer c.alias_note_keeps = saved_keeps;
            try collectSlicePlaces(c, leaf, &slices);
        }
        for (slices.items) |sp| {
            if (sp.vec) {
                // A vector of case elements that the call borrows into (`for w.items() |&x|`, N-367).
                const target = (if (sp.elems) sp.place else vectorElemPlace(c, sp.place)) orelse continue;
                if (slicePath(c, target, null)) _ = try mark(c, target, false, sp.node, null);
                continue;
            }
            var cur = sp.place;
            var elems = sp.elems;
            while (if (elems) cur else try sliceOfPlace(c, cur)) |slice| {
                if (!elems and try behindRef(c, cur)) break;
                elems = false;
                cur = slice;
                if (!slicePath(c, slice, null)) continue;
                _ = try markSliceBuffer(c, slice, false, false, false, sp.node, null);
            }
        }
    }
}

fn mark(c: *cy.Chunk, anchor: *ir.Expr, ex: bool, node: *ast.Node, lifetime: ?sema.Lifetime) !sema.LocalId {
    return mark2(c, anchor, ex, false, node, lifetime);
}

fn mark2(c: *cy.Chunk, anchor: *ir.Expr, ex: bool, by_local: bool, node: *ast.Node, lifetime: ?sema.Lifetime) !sema.LocalId {
    return mark3(c, anchor, ex, by_local, node, lifetime, placeText(c, node));
}

/// `mark2` with the text of the place for the message.
fn mark3(c: *cy.Chunk, anchor: *ir.Expr, ex: bool, by_local: bool, node: *ast.Node, lifetime: ?sema.Lifetime,
    text: []const u8) !sema.LocalId {
    if (c.alias_mark_sink) |sink| {
        try sink.append(c.alloc, .{ .place = .{ .anchor = anchor, .ex = ex, .node = node } });
        return cy.NullId;
    }
    const range = try rangeArgs(c, anchor, node);
    const ex_res = if (ex) try sema_lit.semaTrue(c, node) else try sema_lit.semaFalse(c, node);
    const local_res = if (by_local) try sema_lit.semaTrue(c, node) else try sema_lit.semaFalse(c, node);
    const what = try sema_lit.semaString(c, text, node);
    const entry_res = if (c.mark_map_entry) try sema_lit.semaTrue(c, node) else try sema_lit.semaFalse(c, node);
    const unchecked_res = if (c.mark_unchecked) try sema_lit.semaTrue(c, node) else try sema_lit.semaFalse(c, node);
    const args = try c.ir.allocArray(*ir.Expr, 7);
    args[5] = entry_res.ir;
    args[6] = unchecked_res.ir;
    args[0] = range[0];
    args[1] = range[1];
    args[2] = ex_res.ir;
    args[3] = local_res.ir;
    args[4] = what.ir;
    const func = c.sema.borrow_mark_fn;
    const call = try sema_call.sema_call_ir(c, func, args, node);
    const local = try sema_local.declareHiddenLocal(c, "_mark", func.sig.ret, call, node);
    if (lifetime) |l| c.varStack.items[local.id].lifetime = l;
    return local.id;
}

/// A mark of a place behind a reference that a local keeps a borrow of (`r := &a.*[0]`, `w := W{p: &a.*[0]}`). The
/// hidden locals from `first` to `end` are the mark and the copies of the references that `holdPointer` keeps. They
/// live until no local borrows `owner`, or to the end of the block. `owner` is the local that the borrow checker counts
/// the borrow on. Without an owner (a borrow through a captured reference) they live to the end of the block.
/// See `docs/decisions/project_alias_exclusivity.md` "지역에 담은 빌림".
pub const AliasHold = struct {
    owner: sema.LocalId,
    first: sema.LocalId,
    end: sema.LocalId,
};

/// A local that holds a borrow that the hold starting at `first` marks. There is an entry for the local that took the
/// borrow and for each local that copied it from there (`Chunk.alias_holders`).
pub const AliasHolder = struct {
    holder: sema.LocalId,
    first: sema.LocalId,
    /// `first` is the mark of a `for` loop (`noteLoopCapture`).
    loop: bool = false,
};

/// A borrow that the statement being analyzed keeps in the local `target` (`r := &a.*[0]`, `h.p = &a.*[0]`), counted
/// on `owner`. `proc` is the depth of the function that analyzes the statement.
pub const AliasPending = struct {
    target: sema.LocalId,
    owner: sema.LocalId,
    init: *ir.Expr,
    proc: usize,
    /// The IR id of `target`. A hidden local of the statement (`_multi`) is gone when the statement ends, and the
    /// local that takes the borrow from it reads it by this id.
    target_ir: u8,
    /// `init` is a `scope` argument that a call lent to the borrow argument behind which `target` is, a value of this
    /// type. The callee can have stored behind it a borrow into what `init` borrows (`dst.p = &xs[0].ns[0]` of
    /// `fn stp(dst &&Bp, scope xs &[]It)`), so the lists in it are marked as for a `scope` call (`collectArgSlices`).
    lend_t: ?*cy.Type = null,
    /// `init` is the arguments of `s.start` in a `scope` block, and `target` a hidden local that stands for the fiber
    /// (`keepFiberBorrows`).
    fiber: bool = false,
};

/// A borrow of a place behind a reference, or with `slice` of a place in the elements of a managed slice, that the
/// statement wrote (`Chunk.alias_created`), in the function at depth `proc`.
pub const CreatedBorrow = struct {
    expr: *ir.Expr,
    proc: usize,
    /// A call that can run code of the program, or a change of a place behind a reference, came after the borrow in the
    /// statement. It could change the place before a local that keeps the borrow is marked. A call that takes the
    /// borrow as an argument marks the place while it runs, which clears this flag.
    later: bool = false,
    /// A call took the borrow as an argument that its result does not borrow from (not `scope`). The borrow ends there.
    arg_only: bool = false,
    /// The node of the places that `collectPlaces` finds in it: the borrow argument of a `scope` call
    /// (`ScopeReceiver.node`), else the node of `expr`.
    place_node: ?*ast.Node = null,
    /// A `scope` call (`first_of(&h)`), recorded only for `later` (`noteScopeCall`). A value that is read out of a
    /// hidden local does not come from it (`keptPlaces`, `deepCreated`): `noteBranchValue` records those.
    call_only: bool = false,
    /// The value of a branch expression (`noteBranchResult`), only for a later argument. A local that keeps it is
    /// checked through the borrows of its branches (`checkNoLaterCall`).
    branch_result: bool = false,
    /// `later` comes from the release of a temporary of this type (`markDeinitLater`).
    later_deinit: ?*cy.Type = null,
    /// A borrow into the elements of a managed slice (`&xs[0][1]`, `pick(xs)`), for `holdSliceBuffers`. A borrow that is
    /// also behind a reference has another entry for that. A call does not mark the elements that its arguments
    /// borrow, so only a local that keeps the borrow looks at `later`.
    slice: bool = false,
    /// With `slice`: `later` before the call that takes the borrow as an argument. Such a call marks no elements, so an
    /// argument after the borrow (`two(&xs[0][1], change())`) still counts against a local that keeps the result.
    later_arg: bool = false,
    /// The branches that ran when the borrow was made (`BranchCond`).
    cond: BranchCond = .{},

    fn placeNode(self: CreatedBorrow) *ast.Node {
        return self.place_node orelse self.expr.node;
    }
};

/// Updates the borrows that the statement wrote (`CreatedBorrow`) for a call of `callee` with `args`.
fn noteCallOfCreated(c: *cy.Chunk, callee: ?*cy.Func, scope_param: u8, args: []const *ir.Expr, skip: []const bool, script: bool) !void {
    const depth = c.semaProcs.items.len;
    // A borrow that a `scope` call returned is made when that call runs, before the arguments after it
    // (`take(first_of(&h), grow(h2))`). A call or a change among those arguments could free the place. A borrow `&p` is
    // taken after the other arguments (F-260).
    for (args, 0..) |arg, i| {
        if (i < skip.len and skip[i]) continue;
        if (laterIn(c, arg, true, false)) |node| {
            return c.reportErrorFmt("An argument borrows `{}` behind a reference, but a later argument of this call could change the place before the call gets the borrow. Compute that argument in a statement before this one.", &.{v(placeText(c, node))}, node);
        }
    }
    try checkArgsUnmarkedLater(c, args, skip);
    if (script) try noteScriptCall(c, args, skip);
    for (args, 0..) |arg, i| {
        if (i < skip.len and skip[i]) continue;
        const arg_only = if (callee != null or scope_param != cy.NullU8) scope_param != i else false;
        switch (arg.code) {
            .local => {
                clearCreated(c, arg.node, depth, script, arg_only);
                clearBranchCreated(c, arg, depth, script);
            },
            .call => clearCreated(c, arg.node, depth, script, arg_only),
            // The borrows that a value argument holds (`pick(W{p: &m.*})`, `usem(W{p: &m.*}.p)`): the call marks them
            // while it runs too (`wrappedPlaces`, N-19, N-20).
            .init, .init_case, .lift, .field, .deref, .unwrap_nz, .address_of => clearWrapped(c, arg, depth, script, arg_only),
            else => {},
        }
    }
}

/// Whether the builtin `@` function `func` can run code of the program. False for one that finds an entry of a map,
/// which the caller checks.
fn builtinHookRunsScript(c: *cy.Chunk, func: *cy.Func, args: []const *ir.Expr) bool {
    if (func.sig.scope_param_idx != cy.NullU8) return false;
    if (std.mem.eql(u8, func.name(), "@copy") and args.len == 1 and args[0].type.kind() == .pointer) {
        // A copy calls no other hook of the type (`sema_expr.sema_copy`).
        var path: cy.sema_call.TypePath = .{};
        return cy.sema_call.copyRunsProgram(args[0].type.cast(.pointer).child_t, &path);
    }
    return !cy.sema_call.builtinInstanceRunsNone(c, func);
}

/// Whether `func` is declared in a module of the program, not in a builtin one.
fn definedByProgram(c: *cy.Chunk, func: *cy.Func) bool {
    const decl = func.decl orelse return false;
    return !c.compiler.chunks.items[decl.src()].is_builtin;
}

/// Records that a call of `args` runs code of the program after the borrows that the statement wrote.
fn noteScriptCall(c: *cy.Chunk, args: []const *ir.Expr, skip: []const bool) !void {
    for (c.alias_created.items) |*e| e.later_arg = e.slice and e.later;
    markCreatedLater(c);
    for (args, 0..) |arg, i| {
        if (i >= skip.len or !skip[i]) try clearUnmarkedLater(c, arg);
    }
}

/// `noteCallOfCreated` for the borrow written at `node`. The same borrow can be analyzed more than once (an overload
/// probe): it is found by its node.
fn clearCreated(c: *cy.Chunk, node: *ast.Node, depth: usize, script: bool, arg_only: bool) void {
    for (c.alias_created.items) |*e| {
        if (e.proc != depth or e.expr.node != node) continue;
        if (script) e.later = e.later_arg;
        if (arg_only) e.arg_only = true;
    }
}

/// `clearCreated` for the borrows of the branches of a branch expression passed as an argument, which the call marks
/// while it runs (`markBranchArg`, N-234). An exclusive one is not marked. They stay
/// borrows of the statement (no `arg_only`): `checkArgBorrows` compares them with the other arguments (`collectBranch`).
fn clearBranchCreated(c: *cy.Chunk, arg: *ir.Expr, depth: usize, script: bool) void {
    if (arg.type.kind() == .ex_borrow) return;
    const branch = branchLocalOf(c, arg) orelse return;
    const items = c.alias_created.items;
    for (items[@min(branch.created[0], items.len)..@min(branch.created[1], items.len)]) |*e| {
        if (e.proc != depth or !e.slice) continue;
        if (script) e.later = e.later_arg;
    }
}

/// `clearCreated` for the borrows in a value argument, the parts that `wrappedPlaces` walks.
fn clearWrapped(c: *cy.Chunk, expr: *ir.Expr, depth: usize, script: bool, arg_only: bool) void {
    switch (expr.code) {
        .init => {
            const init = expr.cast(.init);
            for (init.args[0..init.nargs]) |arg| clearWrapped(c, arg, depth, script, arg_only);
        },
        .init_case => clearWrapped(c, expr.cast(.init_case).child, depth, script, arg_only),
        .lift => clearWrapped(c, expr.cast(.lift).child, depth, script, arg_only),
        // A part of a literal, or a place reached through a borrow it holds (`W3{p: &m.*, q: &m.*}.p`, `[2]W{..}[k].p`,
        // `&W{p: &m.*}.p.xs`): the borrows of the whole literal, which ends with the statement (N-20).
        .field, .deref, .unwrap_nz => if (tempRoot(c, expr)) |root| clearWrapped(c, root, depth, script, arg_only),
        .bitcast => {
            clearCreated(c, expr.node, depth, script, arg_only);
            clearWrapped(c, expr.cast(.bitcast).expr, depth, script, arg_only);
        },
        .address_of => {
            clearCreated(c, expr.node, depth, script, arg_only);
            // A place that a literal holds or reaches through a borrow it holds (`&W{p: &m.*}.p.xs`, N-20).
            if (tempRoot(c, expr.cast(.address_of).expr)) |root| clearWrapped(c, root, depth, script, arg_only);
        },
        .call, .local => clearCreated(c, expr.node, depth, script, arg_only),
        else => {},
    }
}

/// The `later` flags of the borrows that the branches before this one of an `if` or `switch` expression or of
/// `?else` · `!else` wrote (`Chunk.alias_created` from `start` on). Only one branch runs, so a call of this branch does
/// not come after their borrows. `restoreSiblingLater` puts the flags back.
pub const SiblingLater = struct {
    start: usize,
    flags: std.ArrayListUnmanaged(bool) = .empty,
};

/// The index in `Chunk.alias_created` of the first borrow that the default of `?else` or `!else` does not come after.
/// The borrows from there on (`created`) are those of the option or the result, which the default replaces. When the
/// expression kept a borrow in a local (`set(&&b, &h.xs[0]) ?else grow(h2)`), the default does come after its borrows,
/// so the index is the end of the list.
pub fn siblingStart(c: *cy.Chunk, created: usize, pending: usize) usize {
    if (c.alias_pending.items.len > pending) return c.alias_created.items.len;
    return created;
}

pub fn saveSiblingLater(c: *cy.Chunk, start: usize) !SiblingLater {
    var s: SiblingLater = .{ .start = start };
    const items = c.alias_created.items;
    if (start < items.len) {
        try s.flags.ensureTotalCapacity(c.alloc, items.len - start);
        for (items[start..]) |e| s.flags.appendAssumeCapacity(e.later);
    }
    return s;
}

pub fn restoreSiblingLater(c: *cy.Chunk, s: *SiblingLater) void {
    defer s.flags.deinit(c.alloc);
    const items = c.alias_created.items;
    for (s.flags.items, 0..) |later, i| {
        // A discarded overload candidate can drop what it recorded (`resetStmt`), but not what came before it.
        if (s.start + i >= items.len) break;
        items[s.start + i].later = later;
    }
}

/// Takes the branch values of the body of a `?.` chain from the index `vals_start` of `Chunk.alias_branch_vals` on for
/// its hidden local `res`, since the body is a branch too (N-319). Without this an outer branch expression would take
/// them.
pub fn noteChainResult(c: *cy.Chunk, start: usize, vals_start: usize, res: *ir.Expr) !void {
    // A place that indexes a list of the result (`(o?.rows_of(&ys[0])).?[0]`) has no list of a branch to mark.
    const taken = try takeBranchLists(c, vals_start);
    if (res.code != .local) return;
    const n: u32 = @intCast(c.alias_created.items.len);
    try c.alias_branch_locals.append(c.alloc, .{ .res = res, .id = res.cast(.local).id, .decl = declOfIrLocal(c, res),
        .unheld = taken.unheld, .created = .{ @intCast(@min(start, n)), n }, .lists = null, .calls = taken.calls,
        .values = taken.values, .borrows = taken.borrows, .end_calls = c.ir.code_call_count });
}

/// Records the value `res` of an `if` or `switch` expression or of `?else` · `!else`, which is read out of a hidden
/// local and borrows what its branches borrowed (`Chunk.alias_created` from `start` on). Those borrows were made before
/// the arguments that come after the value. The value is therefore recorded like a `scope` call (`call_only`), so that
/// a call that takes it finds a later argument that could change the place (`noteCallOfCreated`,
/// `take(if (c) first_of(&h) else ..., grow(h2))`).
pub fn noteBranchResult(c: *cy.Chunk, start: usize, vals_start: usize, res: *ir.Expr) !void {
    return noteBranchResult2(c, start, start, vals_start, res);
}

/// `noteBranchResult` for a value whose branches wrote only the borrows from `branch_start` on. The ones before are those
/// of the condition (`if (first(&xs).n == 0) &a else &b`).
pub fn noteBranchResult2(c: *cy.Chunk, start: usize, branch_start: usize, vals_start: usize, res: *ir.Expr) !void {
    if (!res.type.info.borrow_only) return;
    // When a branch borrows into a list or a map that a global holds (`if (c) &G.xs[0] else ...`), the hidden local
    // that the value is read out of borrows there too. An inner expression took the entries of its own branches.
    var g = c.alias_global_branch.items.len;
    var buffer = false;
    var unmarked = false;
    while (g > 0 and c.alias_global_branch.items[g - 1].created >= start) {
        g -= 1;
        if (!c.alias_global_branch.items[g].place) buffer = true;
        if (c.alias_global_branch.items[g].unmarked) unmarked = true;
    }
    if (g < c.alias_global_branch.items.len) {
        c.alias_global_branch.items.len = g;
        if (res.code == .local) {
            if (declOfIrLocal(c, res)) |decl| {
                // Or a place of the global itself (`if (c) &G.xs else &G.ys`, N-50).
                try (if (buffer) &c.global_take_res else &c.global_place_res).append(c.alloc, decl);
                if (unmarked) try c.global_unmarked_res.append(c.alloc, decl);
            }
        }
    }
    // The branch values go to the hidden local, which ends with the statement before its kept places are marked
    // (`holdSliceBuffers`): a value whose place cannot be marked again (N-319) and the lists that they borrow (N-320).
    const taken = try takeBranchLists(c, vals_start);
    const depth = c.semaProcs.items.len;
    const items = c.alias_created.items;
    if (res.code == .local) {
        try c.alias_branch_locals.append(c.alloc, .{ .res = res, .id = res.cast(.local).id, .decl = declOfIrLocal(c, res),
            .unheld = taken.unheld, .created = .{ @intCast(@min(branch_start, items.len)), @intCast(items.len) },
            .lists = taken.lists, .span_ok = taken.span_ok, .calls = taken.calls, .values = taken.values, .borrows = taken.borrows, .end_calls = c.ir.code_call_count });
    }
    if (res.code == .local) {
        if (hiddenLocalVar(c, res)) |l| l.inner.local.branch_created = .{ @intCast(@min(branch_start, items.len)), @intCast(items.len) };
    }
    for (items[@min(start, items.len)..]) |e| {
        if (e.proc != depth or e.slice or e.arg_only or e.call_only) continue;
        try c.alias_created.append(c.alloc, .{
            .expr = res, .proc = depth, .place_node = e.placeNode(), .call_only = true, .branch_result = true,
        });
        return;
    }
}

/// Whether the branch value `expr` borrows into a global list or map through a hidden local that no mark can name. Such
/// a local holds the result of a call that took the global, or an inner branch value with such a branch. When the
/// branches of the inner value borrow from the global by its name, the value is marked like them (`markLoopBranches`).
fn unmarkedGlobalBranch(c: *cy.Chunk, expr: *ir.Expr) bool {
    if (!cy.sema_borrow.borrowsIntoGlobalBufferByLocal(c, expr)) return false;
    if (readsBranchResult(c, expr, 0, 0)) return cy.sema_borrow.borrowsIntoUnmarkedBranch(c, expr);
    return true;
}

/// A branch value that borrows into a list or a map that a global holds (`Chunk.alias_global_branch`).
pub const GlobalBranch = struct {
    node: *ast.Node,
    created: usize,
    /// The value borrows a place of the global itself (`&G.xs`), not one in the memory that it manages.
    place: bool = false,
    /// The value borrows into the global through a hidden local (`M.get_or_put(k, v)`, an inner branch value), so a
    /// loop over the branch value cannot mark the global (`markLoopBranches`).
    unmarked: bool = false,
};

/// The declaration of the newest local of the function whose IR id `expr` (`.local`) reads, live or dead.
pub fn declOfIrLocal(c: *cy.Chunk, expr: *ir.Expr) ?*ir.Stmt {
    const ir_id = expr.cast(.local).id;
    var i = c.varStack.items.len;
    while (i > c.proc().varStart) {
        i -= 1;
        const local = &c.varStack.items[i];
        if (local.inner.local.id == ir_id) return @ptrCast(local.inner.local.declIrStart);
    }
    return null;
}

/// The place node of a borrow that the argument `expr` holds, when something after the borrow could change the place
/// (`later`). The borrow is a `scope` call (`first_of(&h)`), a branch value, or `&p` inside a value that the argument
/// builds (`P{p: &h.xs[0]}`). `&p` as the argument itself (`top`) does not count, because it is taken after the other
/// arguments (F-260). The arguments of another call are checked for that call.
fn laterIn(c: *cy.Chunk, expr: *ir.Expr, top: bool, place: bool) ?*ast.Node {
    return laterIn2(c, expr, top, place, top and expr.code == .address_of);
}

/// `laterIn`. With `late`, the argument is `&p`, whose path is read after the other arguments, except for the calls in
/// the path.
fn laterIn2(c: *cy.Chunk, expr: *ir.Expr, top: bool, place: bool, late: bool) ?*ast.Node {
    const depth = c.semaProcs.items.len;
    // A value that holds no borrow was read before the later argument (`xs.insert(xs[0], bump())`). The path of a
    // borrow `&p` (`place`) is followed to the calls that it reads (`&first_of(&h).*`).
    if (!place and !expr.type.info.borrow_only) return null;
    // In the path of a `&p` argument, only a call of the program runs before the other arguments. The index of a
    // builtin type is read with the path, after them (`G['a'].append(grow())`, F-260), and a hidden local there
    // holds the pointer that the path reads.
    // A branch value (`&(if (c) first_of(&h) else ...).*`) was made when its expression ran.
    const index = expr.code == .call and builtinIndex(c, expr.cast(.call).func);
    const only_branch = late and (expr.code != .call or index);
    if (!(top and expr.code == .address_of) and !(late and index)) {
        var later = false;
        var node: ?*ast.Node = null;
        for (c.alias_created.items) |e| {
            if (e.proc != depth or e.slice or e.expr.node != expr.node or e.arg_only) continue;
            if (!e.call_only and (late or e.expr.code != .address_of)) continue;
            if (only_branch and !e.branch_result) continue;
            // A copy that an overload probe analyzed does not count against the one that was kept.
            if (node == null) later = true;
            later = later and e.later;
            node = e.placeNode();
        }
        if (later) return node;
    }
    return switch (expr.code) {
        .init => blk: {
            const init = expr.cast(.init);
            for (init.args[0..init.nargs]) |arg| {
                if (laterIn2(c, arg, false, false, late)) |n| break :blk n;
            }
            break :blk null;
        },
        .init_case => laterIn2(c, expr.cast(.init_case).child, false, false, late),
        .lift => laterIn2(c, expr.cast(.lift).child, false, false, late),
        .field => laterIn2(c, expr.cast(.field).rec, false, place, late),
        // The pointer that a borrow is read through (`opt_of(&h).?` reads the payload through `unwrap_addr`).
        .deref => laterIn2(c, expr.cast(.deref).expr, false, place or expr.type.info.borrow_only, late),
        .unwrap_nz => laterIn2(c, expr.cast(.unwrap_nz).option, false, place, late),
        .unwrap_addr => laterIn2(c, expr.cast(.unwrap_addr).choice, false, place, late),
        .address_of => laterIn2(c, expr.cast(.address_of).expr, false, true, late),
        .local => blk: {
            // A hidden local that a value was moved into to be addressed (`(if (c) opt_of(&h) else none).?`). It can
            // be dead already (moved into the call), so look for the last local of the function with the id.
            const ir_id = expr.cast(.local).id;
            var k = c.varStack.items.len;
            const local = while (k > c.proc().varStart) {
                k -= 1;
                const l = c.varStack.items[k];
                if ((l.type == .local or l.type == .dead) and l.inner.local.id == ir_id) break l.inner.local;
            } else break :blk null;
            // A `&p` argument of a hidden local (a global that the call took, `xs.insert(xs[0], bump())`) holds
            // the value itself.
            if (!local.hidden or local.isParam or late) break :blk null;
            const init = local.declIrStart.cast(.declare_local).init orelse break :blk null;
            break :blk laterIn2(c, init, false, false, late);
        },
        else => null,
    };
}

/// Records that something that can change a place behind a reference came after the borrows that the statement wrote.
fn markCreatedLater(c: *cy.Chunk) void {
    markCreatedLaterTo(c, c.alias_created.items.len);
}

/// Sets `later` on the borrows of the statement when the release of a local from `var_start` up can run a `@deinit` of
/// the program. These locals are released where a branch of an expression ends. The local that keeps a borrow is marked
/// only after the statement, so the `@deinit` could change a borrowed place before that (N-148).
pub fn markDeinitLater(c: *cy.Chunk, var_start: usize) void {
    const depth = c.semaProcs.items.len;
    const start = @min(c.alias_stmt_created, c.alias_created.items.len);
    if (start == c.alias_created.items.len) return;
    const type_ = for (c.varStack.items[@min(var_start, c.varStack.items.len)..]) |local| {
        if (releaseMayChange(c, local)) break local.decl_t;
    } else return;
    for (c.alias_created.items[start..]) |*e| {
        if (e.proc != depth) continue;
        e.later = true;
        e.later_deinit = e.later_deinit orelse type_;
    }
}

/// Whether the release of `local` can run a `@deinit` of the program. This includes the count that `holdPointer` takes
/// (`_ref`). It can be the last one, because the call can replace the reference that it was read from
/// (`&h.xs[b.q.swap(b)]`).
fn releaseMayChange(c: *cy.Chunk, local: sema.Local) bool {
    if (local.type != .local or !local.decl_t.isManaged()) return false;
    return cy.sema_call.destructMayRunScript(c, local.decl_t, 0);
}

/// Marks the places behind a reference that the value `expr` of a `return` borrows (`&h.xs[0]` of `scope h ^H`). The
/// caller does not mark them while the function runs. The locals and the temporaries of the function are released after
/// the value is computed, so with the marks a `@deinit` that changes such a place panics (N-170).
///
/// `late` gets the marks of what the value borrows, for `destructBeforeMarks`. These are the new marks and those of the
/// locals that the value copies its borrows from (`return r`). Any other mark ends in the order of the locals, because
/// it can be of an object that the function releases. The hidden locals of the statement start at `stmt_start`.
pub fn holdReturn(c: *cy.Chunk, expr: *ir.Expr, var_start: usize, stmt_start: usize, late: *std.ArrayListUnmanaged(sema.LocalId)) !void {
    const saved = c.alias_return;
    defer c.alias_return = saved;
    c.alias_return_trait = false;
    c.alias_return = for (c.varStack.items[var_start..]) |local| {
        // The caller owns a param that it lends (`sema_local.lendParams`).
        if (local.type == .local and local.inner.local.isParam and local.inner.local.lent) continue;
        if (releaseMayChange(c, local) and !isMark(local)) break .releases;
    } else .plain;
    const made_start = c.varStack.items.len;
    const pending = AliasPending{ .target = cy.NullId, .owner = cy.NullId, .init = expr, .proc = c.semaProcs.items.len, .target_ir = 0 };
    var places = try keptPlaces(c, pending, c.alias_stmt_created, c.alias_stmt_global_created);
    defer places.deinit(c.alloc);
    for (places.items) |place| try checkNoLaterCall(c, place, pending.proc);
    // In a `plain` return this only checks that no call comes after the borrow.
    if (c.alias_return == .plain) return holdSliceBuffers(c, pending, c.alias_stmt_created, c.alias_stmt_local_writes);
    for (places.items) |place| _ = try holdPlace(c, cy.NullId, place);
    try holdSliceBuffers(c, pending, c.alias_stmt_created, c.alias_stmt_local_writes);
    try addMarks(c, made_start, c.varStack.items.len, late);
    // The object of a trait method call (`return d.at(1)`) was marked by the call (`markTraitReceiver`).
    if (c.alias_return_trait) {
        for (c.varStack.items[stmt_start..made_start], stmt_start..) |local, id| {
            if (local.type != .local or !isMark(local)) continue;
            const init = local.inner.local.declIrStart.cast(.declare_local).init orelse continue;
            if (init.code == .call and init.cast(.call).func == c.sema.borrow_mark_dyn_fn) try late.append(c.alloc, @intCast(id));
        }
    }
    var srcs: std.ArrayListUnmanaged(sema.LocalId) = .empty;
    defer srcs.deinit(c.alloc);
    try sourceLocals(c, expr, &srcs);
    for (srcs.items) |src| {
        // The marks of the elements of a managed slice (`holdSliceBuffers`) have no holder, only the owner.
        for (c.alias_holds.items) |hold| {
            if (hold.owner == cy.NullId or hold.owner != c.varStack.items[src].parent_local) continue;
            const held = for (c.alias_holders.items) |h| {
                if (h.first == hold.first) break true;
            } else false;
            if (!held) try addMarks(c, hold.first, hold.end, late);
        }
        for (c.alias_holders.items) |h| {
            if (h.holder != src) continue;
            const end = for (c.alias_holds.items) |hold| {
                if (hold.first == h.first) break hold.end;
            } else h.first + 1;
            try addMarks(c, h.first, end, late);
        }
    }
}

fn addMarks(c: *cy.Chunk, start: usize, end: usize, out: *std.ArrayListUnmanaged(sema.LocalId)) !void {
    for (c.varStack.items[start..end], start..) |local, id| {
        if (local.type == .local and isMark(local)) try out.append(c.alloc, @intCast(id));
    }
}

/// The kind of the `return` whose value `holdReturn` looks at.
pub const ReturnHold = enum {
    none,
    /// No release of the function can run a `@deinit` of the program.
    plain,
    releases,
};

/// Destructs the locals of the function from `var_start` up for a `return` of a borrow, from the youngest down, and the marks
/// `late` after all of them.
pub fn destructBeforeMarks(c: *cy.Chunk, var_start: usize, late: []const sema.LocalId, node: *ast.Node, skip: ?sema.LocalId) !void {
    var done: std.ArrayListUnmanaged(sema.LocalId) = .empty;
    defer done.deinit(c.alloc);
    // Code after the `return` is on other paths, where the locals are alive.
    defer for (done.items) |id| {
        c.varStack.items[id].type = .local;
    };
    for ([_]bool{ false, true }) |marks| {
        var i = c.varStack.items.len;
        while (i > var_start) {
            i -= 1;
            if (c.varStack.items[i].type != .local or (skip != null and skip.? == i)) continue;
            const is_late = std.mem.indexOfScalar(sema.LocalId, late, @intCast(i)) != null;
            if (is_late != marks) continue;
            try cy.sema_local.semaDestructLocal(c, &c.varStack.items[i], node);
            // The pad of a fiber that is cancelled in a later destructor leaves it out.
            c.varStack.items[i].type = .dead;
            try done.append(c.alloc, @intCast(i));
        }
    }
}

fn isMark(local: sema.Local) bool {
    return local.inner.local.hidden and std.mem.eql(u8, local.name(), "_mark");
}

/// The name of the hidden locals of `holdElemIndexes`.
const held_index_name = "_index";

/// Whether `local` is a hidden local that a mark after the statement reads: an index of `holdElemIndexes`, or a key
/// that each read of a path copies (`copiedKey`, `sema_move.holdPlaceKeys`).
pub fn isKeptKey(local: sema.Local) bool {
    if (local.type != .local or !local.inner.local.hidden) return false;
    return std.mem.eql(u8, local.name(), held_index_name) or std.mem.eql(u8, local.name(), "_key");
}

/// Evaluates the computed indexes of a borrow of an element of an inner list (`&ys[k + 0][0]`) into hidden locals, for
/// a statement that keeps the borrow `init` in a local. After the statement, `holdSliceBuffers` can then read the path
/// again and mark the inner list too, whose elements a copy of the outer one can change (N-222). `init` must not be in
/// a statement of the IR yet.
/// Each borrow in a literal or a call is followed, in the order of the program (`W2{a: &ys[k][0], b: &ys[k + 1][0]}`).
/// Its indexes are evaluated before the rest of `init`, so an index after an operand that runs code would be evaluated
/// too early. Such a borrow is an error, not left unmarked.
pub fn holdElemIndexes(c: *cy.Chunk, init: *ir.Expr, node: *ast.Node) !void {
    var after_code = false;
    try holdElemIndexesIn(c, init, &after_code, node, true);
}

/// The hidden local of a branch expression of the statement (`Chunk.alias_branch_locals`): its IR id, the borrows that
/// its branches wrote as a range of `alias_created`, and a branch value whose place cannot be marked again.
pub const BranchLocal = struct {
    /// The value read out of the local, which the paths that read the value start with.
    res: *ir.Expr,
    id: u32,
    /// The declaration of the local, since an IR id is used again after a block ends and in a lambda.
    decl: ?*ir.Stmt,
    created: [2]u32,
    unheld: ?*ast.Node,
    /// The lists that the branch values borrow (`if (c) &ys[0] else &zs`), as a range of `Chunk.alias_branch_lists`, or
    /// null when a branch value is no such borrow. A place that indexes the value marks them (N-320).
    lists: ?[2]u32,
    /// Every branch value is a span whose list has its owners marked, so a local can keep the value as it is (N-329).
    span_ok: bool = false,
    /// `ir.Buffer.code_call_count` when the branch expression ended: a call after it in the same argument can change
    /// what it borrowed (N-362).
    end_calls: u32 = 0,
    /// The `scope` calls of a program function that the branch values are, also those of an inner branch expression,
    /// as a range of `Chunk.alias_branch_calls`. What a local keeps of the value it keeps of them (`noteScopeKeep`).
    calls: [2]u32 = .{ 0, 0 },
    /// Every branch value, as a range of `Chunk.alias_branch_values`, for what a local keeps of them
    /// (`scopeResultCalls`, `W{p: first(o)}` in a branch).
    values: [2]u32 = .{ 0, 0 },
    /// The borrows of places that are not lists that the branch values are (`&c`), as a range of
    /// `Chunk.alias_branch_borrows`: a `scope` call that takes the value is lent the lists in them (N-357).
    borrows: [2]u32 = .{ 0, 0 },
};

/// The value of a branch (`Chunk.alias_branch_vals`), and the value itself or an inner branch value whose place cannot
/// be marked again (`branchUnmarked`).
pub const BranchVal = struct {
    expr: *ir.Expr,
    unheld: ?*ast.Node,
    cond: BranchCond = .{},
};

/// A list that a branch value borrows (`BranchLocal.lists`) and the branches that gave it.
pub const BranchList = struct {
    expr: *ir.Expr,
    cond: BranchCond = .{},
};

/// The branches of branch expressions that ran when a borrow was made: the fields `mask` of the hidden `_branch` local
/// `tag` have the value `value`. Each branch expression has a field of 4 bits, which a branch sets to its number after
/// its value (`endBranchTag`). A mark of what a branch borrowed reads its path only when that branch ran, so the index
/// of a branch that did not run is not read again (`if (i < 1) &xs[i][0] else &d`, N-220).
pub const BranchCond = struct {
    tag: sema.LocalId = cy.NullId,
    decl: ?*ir.Stmt = null,
    mask: u64 = 0,
    value: u64 = 0,
    /// A branch expression around the borrow had no field (`beginBranchTag`), so the fields of the inner ones can be
    /// left from an earlier run. The path is read as if there were no condition.
    untagged: bool = false,

    fn add(self: *BranchCond, other: BranchCond) void {
        if (other.untagged) self.untagged = true;
        if (other.mask == 0) return;
        if (self.mask != 0 and self.tag != other.tag) return;
        self.tag = other.tag;
        self.decl = other.decl;
        self.mask |= other.mask;
        self.value |= other.value;
    }
};

/// A hidden `_branch` local of a function (`BranchCond`) and the fields that branch expressions took of it.
pub const BranchTagLocal = struct {
    proc: usize,
    id: sema.LocalId,
    decl: *ir.Stmt,
    used: u8,
    /// The hidden locals that a guarded mark reads its address and size into (`guardRange`), declared with the tag.
    addr: sema.LocalId,
    size: sema.LocalId,
};

/// The field of a branch expression in a `_branch` local.
pub const BranchTag = struct {
    id: sema.LocalId,
    decl: *ir.Stmt,
    shift: u6,
};

fn tagLocalLive(c: *cy.Chunk, id: sema.LocalId, decl: ?*ir.Stmt) bool {
    if (id >= c.varStack.items.len) return false;
    const local = c.varStack.items[id];
    return local.type == .local and local.inner.local.declIrStart == decl;
}

/// The `_branch` local of the function being analyzed that is in scope and has a free field.
fn liveBranchTag(c: *cy.Chunk) ?*BranchTagLocal {
    const t = latestBranchTag(c) orelse return null;
    return if (t.used < 16) t else null;
}

/// The last `_branch` local of the function being analyzed that is in scope.
fn latestBranchTag(c: *cy.Chunk) ?*BranchTagLocal {
    const depth = c.semaProcs.items.len;
    var i = c.alias_branch_tags.items.len;
    while (i > 0) {
        i -= 1;
        const t = &c.alias_branch_tags.items[i];
        if (t.proc != depth) continue;
        if (!tagLocalLive(c, t.id, t.decl)) {
            _ = c.alias_branch_tags.orderedRemove(i);
            continue;
        }
        return t;
    }
    return null;
}

/// Declares a `_branch` local before a statement whose text has a branch expression (`else`, `switch`), when the
/// function has none in scope with a free field. It is declared before the statement because the marks of a local that
/// keeps a branch value are made after the statement, once its hidden locals are gone (`holdSliceBuffers`).
pub fn prepareBranchTag(c: *cy.Chunk, node: *ast.Node) !void {
    if (c.semaProcs.items.len == 0 or c.semaBlocks.items.len == 0) return;
    const latest = latestBranchTag(c);
    const live = if (latest) |t| (if (t.used < 16) t else null) else null;
    // A local with fewer free fields than the statement could take is not used for it: an inner expression without a
    // field would keep only the fields of the outer ones.
    if (live) |t| if (t.used == 0) return;
    const text = cy.sema_stmt.ownText(c, node) orelse return;
    const need = cy.sema_stmt.countNames(text, "else") + cy.sema_stmt.countNames(text, "switch");
    if (need == 0) return;
    if (live) |t| if (16 - t.used >= @min(need, 16)) return;
    // The locals of the address and the size of a tag still in scope are used again.
    var scratch: ?[2]sema.LocalId = null;
    if (latest) |t| {
        t.used = 16;
        scratch = .{ t.addr, t.size };
    }
    const i64_t = c.sema.i64_t;
    const local = try sema_local.declareHiddenLocal(c, "_branch", i64_t, try sema_lit.semaConst(c, 0, i64_t, node), node);
    if (scratch == null) {
        const addr = try sema_local.declareHiddenLocal(c, "_baddr", i64_t, try sema_lit.semaConst(c, 0, i64_t, node), node);
        const size = try sema_local.declareHiddenLocal(c, "_bsize", i64_t, try sema_lit.semaConst(c, 0, i64_t, node), node);
        scratch = .{ addr.id, size.id };
    }
    const decl = c.varStack.items[local.id].inner.local.declIrStart;
    try c.alias_branch_tags.append(c.alloc, .{ .proc = c.semaProcs.items.len, .id = local.id, .decl = decl, .used = 0,
        .addr = scratch.?[0], .size = scratch.?[1] });
}

/// Takes a field of the `_branch` local (`prepareBranchTag`) for a branch expression with `n` branches. Null when the
/// expression's value is no borrow or there is no local with a free field: the marks then read every branch's path.
pub fn beginBranchTag(c: *cy.Chunk, n: usize, target_t: ?*cy.Type) ?BranchTag {
    if (c.semaProcs.items.len == 0 or n == 0 or n > 15) return null;
    if (target_t) |t| if (!t.info.borrow_only) return null;
    const t = liveBranchTag(c) orelse return null;
    t.used += 1;
    return .{ .id = t.id, .decl = t.decl, .shift = @intCast((t.used - 1) * 4) };
}

/// Ends the branch `leaf` (from 1) of a branch expression with the field `tag_`: sets the field after the branch's value
/// and adds it to the condition of what the branch borrowed from `created_start` of `Chunk.alias_created` and
/// `vals_start` of `Chunk.alias_branch_vals` on.
pub fn endBranchTag(c: *cy.Chunk, tag_ptr: *?BranchTag, leaf: usize, res_t: *cy.Type, created_start: usize, vals_start: usize, node: *ast.Node) !void {
    const tag = tag_ptr.* orelse return markUntagged(c, res_t, created_start, vals_start);
    if (!res_t.info.borrow_only) {
        // A branch that gives no value (`panic(...)`, `return`) says nothing of the type. A later branch can have
        // written conditions with the field, which must then stay.
        if (leaf != 1 or res_t.id() == bt.Never or !c.block().endReachable) return;
        // The value is no borrow: the field goes back when no expression took a later one.
        tag_ptr.* = null;
        for (c.alias_branch_tags.items) |*t| {
            if (t.id == tag.id and t.decl == tag.decl and t.used > 0 and @as(usize, t.used - 1) * 4 == tag.shift) t.used -= 1;
        }
        return;
    }
    if (!res_t.info.borrow_only or !c.block().endReachable) return;
    if (!tagLocalLive(c, tag.id, tag.decl)) return;
    const mask = @as(u64, 0xF) << tag.shift;
    // A `switch` whose cases a `#for` makes can have more branches than a field holds. Such a branch clears the field,
    // so that no earlier number matches, and its borrows keep no condition (their paths are read again as before).
    const over = leaf > 15;
    const value = if (over) 0 else @as(u64, leaf) << tag.shift;
    const i64_t = c.sema.i64_t;
    const ir_id = c.varStack.items[tag.id].inner.local.id;
    const cur = try c.ir.newExpr(.local, i64_t, node, .{ .id = ir_id });
    const keep = try sema_lit.semaConst(c, ~mask, i64_t, node);
    const cleared = try c.ir.newExpr(.and_op, i64_t, node, .{ .left = cur, .right = keep.ir });
    const leaf_v = try sema_lit.semaConst(c, value, i64_t, node);
    const set = try c.ir.newExpr(.or_op, i64_t, node, .{ .left = cleared, .right = leaf_v.ir });
    _ = try c.ir.pushStmt(.set_local, node, .{ .id = ir_id, .right = set });
    if (over) return markUntagged(c, res_t, created_start, vals_start);
    const cond: BranchCond = .{ .tag = tag.id, .decl = tag.decl, .mask = mask, .value = value };
    const depth = c.semaProcs.items.len;
    for (c.alias_created.items[@min(created_start, c.alias_created.items.len)..]) |*e| {
        if (e.proc == depth) e.cond.add(cond);
    }
    for (c.alias_branch_vals.items[@min(vals_start, c.alias_branch_vals.items.len)..]) |*bv| bv.cond.add(cond);
}

/// Marks what a branch of a borrow expression without a field borrowed (`BranchCond.untagged`).
fn markUntagged(c: *cy.Chunk, res_t: *cy.Type, created_start: usize, vals_start: usize) void {
    if (!res_t.info.borrow_only) return;
    const depth = c.semaProcs.items.len;
    for (c.alias_created.items[@min(created_start, c.alias_created.items.len)..]) |*e| {
        if (e.proc == depth) e.cond.untagged = true;
    }
    for (c.alias_branch_vals.items[@min(vals_start, c.alias_branch_vals.items.len)..]) |*bv| bv.cond.untagged = true;
}

/// Marks the borrows from `start` to `end` of `Chunk.alias_created` as those of a branch without a field: the borrows
/// that computing the option side of `?else` or the result side of `!else` made, which can be kept elsewhere and so
/// stay whichever side ran.
pub fn markUntaggedBetween(c: *cy.Chunk, start: usize, end: usize) void {
    const depth = c.semaProcs.items.len;
    const items = c.alias_created.items;
    for (items[@min(start, items.len)..@min(end, items.len)]) |*e| {
        if (e.proc == depth) e.cond.untagged = true;
    }
}

/// The memory `range` when the branches `cond` ran, else an empty range: the address and the size are read into hidden
/// locals inside an `if` on the `_branch` local, so the path of a branch that did not run is not read.
/// A mark made at once reads the locals declared with the tag. One whose range is read later (a `_hold` group, `fresh`)
/// gets its own.
fn guardRange(c: *cy.Chunk, range: [2]*ir.Expr, cond: BranchCond, fresh: bool, node: *ast.Node) ![2]*ir.Expr {
    const i64_t = c.sema.i64_t;
    var addr_id: u8 = undefined;
    var size_id: u8 = undefined;
    const scratch: ?BranchTagLocal = if (fresh) null else for (c.alias_branch_tags.items) |t| {
        if (t.id == cond.tag and t.decl == cond.decl) break t;
    } else null;
    if (scratch) |t| {
        addr_id = @intCast(c.varStack.items[t.addr].inner.local.id);
        size_id = @intCast(c.varStack.items[t.size].inner.local.id);
        const zero_a = try sema_lit.semaConst(c, 0, i64_t, node);
        _ = try c.ir.pushStmt(.set_local, node, .{ .id = addr_id, .right = zero_a.ir });
        const zero_s = try sema_lit.semaConst(c, 0, i64_t, node);
        _ = try c.ir.pushStmt(.set_local, node, .{ .id = size_id, .right = zero_s.ir });
    } else {
        const zero_a = try sema_lit.semaConst(c, 0, i64_t, node);
        addr_id = @intCast((try sema_local.declareHiddenLocal(c, "_baddr", i64_t, zero_a, node)).ir_id);
        const zero_s = try sema_lit.semaConst(c, 0, i64_t, node);
        size_id = @intCast((try sema_local.declareHiddenLocal(c, "_bsize", i64_t, zero_s, node)).ir_id);
    }
    const tag_id = c.varStack.items[cond.tag].inner.local.id;
    const cur = try c.ir.newExpr(.local, i64_t, node, .{ .id = tag_id });
    const mask = try sema_lit.semaConst(c, cond.mask, i64_t, node);
    const field = try c.ir.newExpr(.and_op, i64_t, node, .{ .left = cur, .right = mask.ir });
    const value = try sema_lit.semaConst(c, cond.value, i64_t, node);
    const test_ = try c.ir.newExpr(.binary_op, c.sema.bool_t, node, .{
        .leftT = i64_t, .rightT = i64_t, .op = .equal_equal, .left = field, .right = value.ir,
    });
    _ = try sema_local.pushBlock(c, node);
    _ = try c.ir.pushStmt(.set_local, node, .{ .id = addr_id, .right = range[0] });
    _ = try c.ir.pushStmt(.set_local, node, .{ .id = size_id, .right = range[1] });
    const stmts = try sema_local.popBlock2(c, false);
    _ = try c.ir.pushStmt(.if_block, node, .{ .cond_expr = test_, .body_head = stmts.first });
    return .{
        try c.ir.newExpr(.local, i64_t, node, .{ .id = addr_id }),
        try c.ir.newExpr(.local, i64_t, node, .{ .id = size_id }),
    };
}

/// Whether `expr` reads a local of the program (not a hidden one) that is in scope.
fn plainLiveLocal(c: *cy.Chunk, expr: *ir.Expr) bool {
    const id = liveLocalOfIr(c, expr.cast(.local).id) orelse return false;
    return !c.varStack.items[id].inner.local.hidden;
}

fn sameCond(a: BranchCond, b: BranchCond) bool {
    return a.tag == b.tag and a.decl == b.decl and a.mask == b.mask and a.value == b.value;
}

/// Whether every local that the path `expr` reads, also in an index, is in scope.
fn pathLocalsLive(c: *cy.Chunk, expr: *ir.Expr, limit: ?usize, depth: usize) bool {
    if (depth > 32) return false;
    return switch (expr.code) {
        .local => blk: {
            const id = liveLocalOfIr(c, expr.cast(.local).id) orelse break :blk false;
            break :blk if (limit) |l| id < l else true;
        },
        .address_of => pathLocalsLive(c, expr.cast(.address_of).expr, limit, depth + 1),
        .field => pathLocalsLive(c, expr.cast(.field).rec, limit, depth + 1),
        .deref => pathLocalsLive(c, expr.cast(.deref).expr, limit, depth + 1),
        .unwrap_nz => pathLocalsLive(c, expr.cast(.unwrap_nz).option, limit, depth + 1),
        .unwrap_addr => pathLocalsLive(c, expr.cast(.unwrap_addr).choice, limit, depth + 1),
        .call => blk: {
            const call = expr.cast(.call);
            for (call.args[0..call.numArgs]) |arg| {
                if (!pathLocalsLive(c, arg, limit, depth + 1)) break :blk false;
            }
            break :blk true;
        },
        else => true,
    };
}

/// Whether the mark of a place under `cond` can read the `_branch` local.
fn condUsable(c: *cy.Chunk, cond: BranchCond) bool {
    return cond.mask != 0 and !cond.untagged and tagLocalLive(c, cond.tag, cond.decl);
}

/// The list whose elements the span `expr` that a call returned is of: the `scope` argument `&list` of the call, when its
/// elements are those of the span (`ys[0].span()`). A list of the same elements inside them is not told apart (N-325).
fn spannedList(c: *cy.Chunk, expr: *ir.Expr) !?*ir.Expr {
    if (expr.code != .call or !isMarkedSpan(c, expr.type)) return null;
    if (scopeCalleeOf(c, expr) != null) return null;
    var arg = scopeArgOf(expr) orelse return null;
    arg = copiedFrom(c, arg);
    const list = if (arg.code == .address_of)
        arg.cast(.address_of).expr
    else if (isBorrowType(arg.type))
        // A borrow of the list (`r.span()` of `r := &ys[0]`).
        try c.ir.newExpr(.deref, arg.type.getRefLikeChild().?, arg.node, .{ .expr = arg })
    else
        return null;
    if (!isManagedSlice(c, list.type) or elemType(list) != elemType(expr)) return null;
    if (!slicePath(c, list, null) or readsStmtLocal(c, list)) return null;
    return list;
}

/// Whether the branch value `expr` is a span whose list has every owner marked at the end of the statement: the lists
/// that hold it can be read again (`slicePath`), so only the list itself may be unmarked (`cube[k + 1].span()`, not
/// `cube[k + 1][0].span()`). A local span was checked where it was made.
fn spanOwnersMarked(c: *cy.Chunk, expr_: *ir.Expr) !bool {
    var expr = expr_;
    while (expr.code == .lift) expr = expr.cast(.lift).child;
    if (!isMarkedSpan(c, expr.type)) return false;
    switch (expr.code) {
        .local => {
            if (branchLocal(c, expr)) |b| return b.span_ok;
            return tempSrc(c, expr) == null;
        },
        .call, .call_trait => {
            var arg = copiedFrom(c, scopeArgOf(expr) orelse return false);
            if (arg.code == .address_of) {
                arg = arg.cast(.address_of).expr;
            } else if (isBorrowType(arg.type) or arg.type.isRefPointer()) {
                const child_t = arg.type.getRefLikeChild() orelse return false;
                arg = try c.ir.newExpr(.deref, child_t, arg.node, .{ .expr = arg });
            }
            return ownersReadable(c, arg);
        },
        else => return false,
    }
}

/// Whether every list that holds `place` in an element can be read again after the statement. A place in what a call
/// returned (`mid(&cube[k + 1]).span()`) is not known.
fn ownersReadable(c: *cy.Chunk, place: *ir.Expr) !bool {
    var cur = place;
    var n: usize = 0;
    while (try sliceOfPlace(c, cur)) |slice| {
        if (n > 32) return false;
        n += 1;
        if (!slicePath(c, slice, null) or readsStmtLocal(c, slice)) return false;
        cur = slice;
    }
    return tempCallUnder(c, cur) == null and !readsStmtLocal(c, cur);
}

/// Adds to `Chunk.alias_branch_lists` the lists that the `scope` call `call`, which returns a span, lends and whose
/// elements are those of the span (`hh.xs` of `hh.items()`). False when there is none.
fn appendSpanCallLists(c: *cy.Chunk, call: *ir.Expr, cond: BranchCond) !bool {
    return appendCallLists(c, call, elemType(call), cond);
}

/// `appendSpanCallLists` for a call that returns lists of elements `elem_t`.
fn appendCallLists(c: *cy.Chunk, call: *ir.Expr, elem_t: *cy.Type, cond: BranchCond) !bool {
    const arg = scopeArgOf(call) orelse return false;
    var lent: std.ArrayListUnmanaged(BorrowedPlace) = .empty;
    defer lent.deinit(c.alloc);
    try collectArgSlices(c, arg, call.type, &lent);
    var found = false;
    for (lent.items) |q| {
        if (!isManagedSlice(c, q.place.type) and !isMarkedSpan(c, q.place.type)) continue;
        if (elemType(q.place) != elem_t) {
            // A list whose elements hold lists of `elem_t` (`outs` of `&s.outs[0].its`) can give an inner one, which
            // no mark of a lent list covers (N-361 review).
            if (holdsListOf(c, elemType(q.place), elem_t, 0)) return false;
            continue;
        }
        // A list read through a local of the statement cannot be marked again.
        if (readsStmtLocal(c, q.place)) return false;
        try c.alias_branch_lists.append(c.alloc, .{ .expr = q.place, .cond = cond });
        found = true;
    }
    return found;
}

/// What a branch expression takes from the values of its branches (`takeBranchLists`).
const TakenBranches = struct {
    unheld: ?*ast.Node = null,
    lists: ?[2]u32 = null,
    span_ok: bool = false,
    calls: [2]u32 = .{ 0, 0 },
    /// Every branch value, as a range of `Chunk.alias_branch_values`, for what a local keeps of them
    /// (`scopeResultCalls`, `W{p: first(o)}` in a branch).
    values: [2]u32 = .{ 0, 0 },
    borrows: [2]u32 = .{ 0, 0 },
};

/// Takes the branch values from the index `start` of `Chunk.alias_branch_vals` on, its length when the branch expression
/// began: the first whose place cannot be marked again (`BranchLocal.unheld`) and the lists that they borrow
/// (`BranchLocal.lists`).
fn takeBranchLists(c: *cy.Chunk, start: usize) !TakenBranches {
    const i = @min(start, c.alias_branch_vals.items.len);
    defer c.alias_branch_vals.items.len = i;
    var res: TakenBranches = .{};
    for (c.alias_branch_vals.items[i..]) |val| {
        if (val.unheld) |node| {
            res.unheld = node;
            break;
        }
    }
    const first_call: u32 = @intCast(c.alias_branch_calls.items.len);
    for (c.alias_branch_vals.items[i..]) |val| {
        var e = val.expr;
        while (e.code == .lift) e = e.cast(.lift).child;
        if ((e.code == .call or e.code == .call_trait) and scopeCalleeOf(c, e) != null) {
            try c.alias_branch_calls.append(c.alloc, e);
        } else if (branchLocal(c, e)) |inner| {
            var k = inner.calls[0];
            while (k < inner.calls[1]) : (k += 1) try c.alias_branch_calls.append(c.alloc, c.alias_branch_calls.items[k]);
        }
    }
    res.calls = .{ first_call, @intCast(c.alias_branch_calls.items.len) };
    const first_value: u32 = @intCast(c.alias_branch_values.items.len);
    for (c.alias_branch_vals.items[i..]) |val| {
        var e = val.expr;
        while (e.code == .lift) e = e.cast(.lift).child;
        if (branchLocal(c, e)) |inner| {
            var k = inner.values[0];
            while (k < inner.values[1]) : (k += 1) try c.alias_branch_values.append(c.alloc, c.alias_branch_values.items[k]);
        } else try c.alias_branch_values.append(c.alloc, e);
    }
    res.values = .{ first_value, @intCast(c.alias_branch_values.items.len) };
    const first_borrow: u32 = @intCast(c.alias_branch_borrows.items.len);
    for (c.alias_branch_vals.items[i..]) |val| {
        var e = val.expr;
        while (e.code == .lift) e = e.cast(.lift).child;
        // The value of an inner branch expression (`if (a) (if (b) &c else &f) else &e`).
        if (branchLocal(c, e)) |inner| {
            var k = inner.borrows[0];
            while (k < inner.borrows[1]) : (k += 1) {
                var b = c.alias_branch_borrows.items[k];
                b.cond.add(val.cond);
                try c.alias_branch_borrows.append(c.alloc, b);
            }
            continue;
        }
        if (!e.type.info.borrow_only) continue;
        // A borrow of a list is in `lists`.
        if (e.code == .address_of and isManagedSlice(c, e.cast(.address_of).expr.type)) continue;
        // Any other borrow, also one in a local (`pc` of `pc := &c`), a literal or a call: `collectArgSlices` finds the
        // lists that it reaches.
        try c.alias_branch_borrows.append(c.alloc, .{ .expr = e, .cond = val.cond });
    }
    res.borrows = .{ first_borrow, @intCast(c.alias_branch_borrows.items.len) };
    res.span_ok = i < c.alias_branch_vals.items.len;
    for (c.alias_branch_vals.items[i..]) |val| {
        if (!try spanOwnersMarked(c, val.expr)) {
            res.span_ok = false;
            break;
        }
    }
    if (i == c.alias_branch_vals.items.len) return res;
    const first: u32 = @intCast(c.alias_branch_lists.items.len);
    for (c.alias_branch_vals.items[i..]) |val| {
        var e = val.expr;
        while (e.code == .lift) e = e.cast(.lift).child;
        if (e.code == .address_of and isManagedSlice(c, e.cast(.address_of).expr.type)) {
            try c.alias_branch_lists.append(c.alloc, .{ .expr = e.cast(.address_of).expr, .cond = val.cond });
            continue;
        }
        // A span of the elements of a list (`ys[0].span()`, `r.span()`).
        if (try spannedList(c, e)) |list| {
            try c.alias_branch_lists.append(c.alloc, .{ .expr = list, .cond = val.cond });
            continue;
        }
        // A span that a `scope` call returns from a list that it lends (`hh.items()`, N-328). A call that returns one
        // of an inner list is refused where it is kept (`Func.scope.inner`).
        if (isMarkedSpan(c, e.type) and (e.code == .call or e.code == .call_trait) and scopeArgOf(e) != null) {
            if (try appendSpanCallLists(c, e, val.cond)) continue;
            return res;
        }
        // A span in a local (`sp`), whose buffer the mark reads through it.
        if (e.code == .local and isMarkedSpan(c, e.type) and branchLocal(c, e) == null and tempSrc(c, e) == null) {
            try c.alias_branch_lists.append(c.alloc, .{ .expr = e, .cond = val.cond });
            continue;
        }
        // A borrow of a list that a `scope` call returns, also in an option or a result (`fl(&b, n) !else &a` of
        // `fl(scope xs &[]It, n int) -> scope !&[]It`): the lists that it lends (N-356).
        if ((e.code == .call or e.code == .call_trait) and scopeArgOf(e) != null) {
            if (listBorrowElem(c, e.type)) |elem_t| {
                // An element that can hold a list of its own type (`type N: kids []N`) lets the call return an inner
                // list (`&xs[0].kids`), which no mark of the lent list covers (N-361, as N-344). A span is refused
                // where it is kept (`Func.scope.inner`).
                if (!holdsListOf(c, elem_t, elem_t, 0) and try appendCallLists(c, e, elem_t, val.cond)) continue;
                return res;
            }
        }
        // The borrow of a list that a local of the program holds, also in an option (`o ?else &a` of `o ?&[]It`): the
        // list through it, read when its branch ran (N-356).
        if (try heldListOf(c, e, val.cond)) |list| {
            try c.alias_branch_lists.append(c.alloc, .{ .expr = list, .cond = val.cond });
            continue;
        }
        // The value of an inner branch expression (`if (a) (if (b) &xs else &ys) else &zs`).
        const inner = branchLocal(c, e) orelse return res;
        const lists = inner.lists orelse return res;
        var k = lists[0];
        while (k < lists[1]) : (k += 1) {
            var list = c.alias_branch_lists.items[k];
            list.cond.add(val.cond);
            try c.alias_branch_lists.append(c.alloc, list);
        }
    }
    res.lists = .{ first, @intCast(c.alias_branch_lists.items.len) };
    return res;
}

/// The element type of the list that a value of type `t` borrows: `&[]T`, also in an option or a result.
fn listBorrowElem(c: *cy.Chunk, t_: *cy.Type) ?*cy.Type {
    var t = t_;
    if (t.kind() == .option) t = t.cast(.option).child_t;
    if (t.kind() == .result) t = t.cast(.result).child_t;
    if (t.kind() != .borrow) return null;
    const child = t.cast(.borrow).child_t;
    if (!isManagedSlice(c, child)) return null;
    return child.sym().instance.?.params[0].asPtr(*cy.Type);
}

/// The list that the local of the program `e` borrows (`o` of `o &[]It` or `o ?&[]It`), when the branch of `cond`
/// can be told apart: the option is unwrapped only when that branch ran (`guardRange`).
fn heldListOf(c: *cy.Chunk, e: *ir.Expr, cond: BranchCond) !?*ir.Expr {
    const cur = (try heldPayload(c, e, cond)) orelse return null;
    const t = cur.type;
    if (t.kind() != .borrow) return null;
    const child = t.cast(.borrow).child_t;
    if (!isManagedSlice(c, child)) return null;
    return try c.ir.newExpr(.deref, child, e.node, .{ .expr = cur });
}

/// The value that the local `e` of the program holds, read out of an option or a result, when the branch that reads it
/// ran (`cond`): `o.?` of `o ?&[]It` or `oc ?&D` as the option side of `?else`.
fn heldPayload(c: *cy.Chunk, e: *ir.Expr, cond: BranchCond) !?*ir.Expr {
    if (e.code != .local or branchLocal(c, e) != null or tempSrc(c, e) != null) return null;
    const id = liveLocalOfIr(c, e.cast(.local).id) orelse return null;
    if (c.varStack.items[id].inner.local.hidden) return null;
    const kind = e.type.kind();
    if ((kind == .option or kind == .result) and !condUsable(c, cond)) return null;
    return try payloadRead(c, e);
}

/// Whether `e` is what a `scope` call returns and it borrows a list (`fl(&b, n)` of `scope !&[]It` as the value side of
/// `!else`), which the lists of the branch take (`appendCallLists`). A call that gives a borrow of a struct
/// (`fd(&cl, 0)` of `scope ?&D`) can point into an element of the list it is lent, at an index that is not known.
fn isScopeCallValue(c: *cy.Chunk, e_: *ir.Expr) bool {
    var e = e_;
    while (e.code == .lift) e = e.cast(.lift).child;
    if (!((e.code == .call or e.code == .call_trait) and scopeCalleeOf(c, e) != null)) return false;
    var t = e.type;
    switch (t.kind()) {
        .option => t = t.cast(.option).child_t,
        .result => t = t.cast(.result).child_t,
        else => {},
    }
    const child = t.getRefLikeChild() orelse return false;
    return isBorrowType(t) and isManagedSlice(c, child);
}

/// The payload of the option or result `e`, read as `o.?` or `r!` read it. Another value is returned as it is.
fn payloadRead(c: *cy.Chunk, e: *ir.Expr) !*ir.Expr {
    var cur = e;
    var t = e.type;
    if (t.kind() == .option) {
        const opt = t.cast(.option);
        t = opt.child_t;
        if (opt.zero_union) {
            cur = try c.ir.newExpr(.unwrap_nz, t, e.node, .{ .option = cur });
        } else {
            // As `o.?` reads it (`sema_expr.semaUnwrapOption`).
            const addr = try c.ir.newExpr(.address_of, try sema.getPtrType(c, e.type), e.node, .{ .expr = cur });
            const loc = try c.ir.newExpr(.unwrap_addr, try sema.getPtrType(c, t), e.node, .{ .choice = addr, .tag = 1 });
            cur = try c.ir.newExpr(.deref, t, e.node, .{ .expr = loc });
        }
    } else if (t.kind() == .result) {
        // As `r!` reads the payload (`sema_access.semaUnwrapResultNoCheck`).
        const res_t = t;
        t = t.cast(.result).child_t;
        const field = try c.ir.newExpr(.field, t, e.node, .{ .idx = 1, .rec = cur });
        cur = try c.ir.newExpr(.case, t, e.node, .{ .child = field, .union_t = res_t, .case = 1 });
    }
    return cur;
}

/// Reports a branch value that borrows an element at a computed index, when the kept value reads the hidden local
/// `init` of that branch expression (`v := if (c) &ys[k + 1][0] else ...`). Each branch would have to hold its index,
/// and the index of the branch that did not run is not known, so the place cannot be marked (N-319).
fn checkBranchIndexes(c: *cy.Chunk, init: *ir.Expr) !void {
    const node = unheldLocal(c, init) orelse return;
    return c.reportErrorFmt("`{}` borrows into the elements of a list in a branch that cannot be found again after the statement (a computed index or a call), so the borrow cannot be checked while a local keeps it. Compute the index or the list in a statement before this one.", &.{v(c.nodeString(node))}, node);
}

/// The entry of `Chunk.alias_branch_locals` for the hidden local that `expr` reads.
fn branchLocal(c: *cy.Chunk, expr: *ir.Expr) ?BranchLocal {
    if (expr.code != .local) return null;
    for (c.alias_branch_locals.items) |e| {
        if (e.res == expr) return e;
    }
    const id = expr.cast(.local).id;
    // A local that ended with the statement has no declaration to compare (`holdSliceBuffers`). A hidden local that the
    // marks declare after it can have its IR id, which the pointer of the value above tells apart.
    const decl = declOfIrLocal(c, expr);
    var i = c.alias_branch_locals.items.len;
    while (i > 0) {
        i -= 1;
        const e = c.alias_branch_locals.items[i];
        if (e.id != id) continue;
        if (decl == null or e.decl == null or e.decl == decl) return e;
    }
    return null;
}

/// Whether the local `expr` holds a span that a branch gives whose list has its owners marked (`BranchLocal.span_ok`). A
/// local keeps it as it is, and so the `scope` calls of its branches (`ScopeKeep.exact_span`).
fn branchSpanOk(c: *cy.Chunk, expr: *ir.Expr) !bool {
    const branch = branchLocalOf(c, expr) orelse return false;
    if (!branch.span_ok) return false;
    // Only a value that a local keeps comes here (`holdElemIndexes`).
    try noteBranchCalls(c, branch, true);
    return true;
}

/// Records the `scope` calls of the branches of `branch` as kept (`noteScopeKeep`).
fn noteBranchCalls(c: *cy.Chunk, branch: BranchLocal, exact_span: bool) !void {
    const calls = c.alias_branch_calls.items;
    for (calls[@min(branch.calls[0], calls.len)..@min(branch.calls[1], calls.len)]) |call| {
        try noteScopeKeep(c, call, exact_span and isMarkedSpan(c, call.type));
    }
}

/// `branchLocal` for a hidden local of the statement that copies the one of a branch expression (a span made
/// addressable to index it, `(if (c) ys[0].span() else ...)[0]`, `Chunk.alias_temp_src`).
fn branchLocalOf(c: *cy.Chunk, expr: *ir.Expr) ?BranchLocal {
    var cur = expr;
    var n: usize = 0;
    while (n < 8) : (n += 1) {
        if (branchLocal(c, cur)) |b| return b;
        if (cur.code != .local) return null;
        const src = tempSrc(c, cur) orelse return null;
        cur = placeLocalRoot(src) orelse return null;
    }
    return null;
}

/// The branch value whose place cannot be marked again, of the branch expression whose hidden local `expr` reads.
fn unheldLocal(c: *cy.Chunk, expr: *ir.Expr) ?*ast.Node {
    return (branchLocalOf(c, expr) orelse return null).unheld;
}

/// Whether the branch value `expr` borrows a place that the end of the statement cannot mark: on the way to the place,
/// a list whose elements own memory is read at an index that cannot be read again (`slicePath`), so its buffer is not
/// marked (`holdSliceBuffers`), as in `&ys[k + 1][0]`. A computed index of the outermost list is read again
/// (`&zs[k + 1].ns[0]`).
pub fn branchUnmarked(c: *cy.Chunk, expr: *ir.Expr) anyerror!bool {
    switch (expr.code) {
        .lift => return branchUnmarked(c, expr.cast(.lift).child),
        .init_case => return branchUnmarked(c, expr.cast(.init_case).child),
        .init => {
            const data = expr.cast(.init);
            for (data.args[0..data.nargs]) |arg| {
                if ((isBorrowType(arg.type) or arg.type.info.borrow_only) and try branchUnmarked(c, arg)) return true;
            }
        },
        .call => {
            const call = expr.cast(.call);
            for (call.args[0..call.numArgs]) |arg| {
                if ((isBorrowType(arg.type) or arg.type.info.borrow_only) and try branchUnmarked(c, arg)) return true;
            }
            if (try lentListUnmarked(c, expr)) return true;
            if (isMarkedSpan(c, expr.type) and elemType(expr).isManaged() and !try spanElemsMarked(c, expr)) return true;
        },
        .call_trait => {
            const call = expr.cast(.call_trait);
            for (call.args[0..call.nargs]) |arg| {
                if ((isBorrowType(arg.type) or arg.type.info.borrow_only) and try branchUnmarked(c, arg)) return true;
            }
            if (try lentListUnmarked(c, expr)) return true;
        },
        .field => return branchUnmarked(c, expr.cast(.field).rec),
        // The value of an inner branch expression (`W{a: if (b) &ys[k][0] else ...}`).
        .local => return unheldLocal(c, expr) != null,
        .deref, .unwrap_nz, .unwrap_addr => {
            const local = placeLocalRoot(expr) orelse return false;
            return unheldLocal(c, local) != null;
        },
        .address_of => {
            const place = expr.cast(.address_of).expr;
            if (placeCallRoot(place)) |call| {
                if (try branchUnmarked(c, call)) return true;
            }
            // A `scope` call whose result a hidden local holds (`&spx(&ys[i])[0]`).
            if (tempCallUnder(c, place)) |call| {
                if (try lentListUnmarked(c, call)) return true;
            }
            if (placeLocalRoot(place)) |local| {
                if (unheldLocal(c, local) != null) return true;
            }
            var cur = place;
            while (try sliceOfPlace(c, cur)) |slice| {
                if ((!slicePath(c, slice, null) or readsStmtLocal(c, slice)) and isManagedSlice(c, slice.type) and
                    elemType(slice).isManaged()) return true;
                // A span that a `scope` call returned over elements that are not those of a list it lends (N-323).
                if (isMarkedSpan(c, slice.type) and elemType(slice).isManaged() and tempCallUnder(c, slice) != null and
                    !try spanElemsMarked(c, slice)) return true;
                cur = slice;
            }
        },
        else => {},
    }
    return false;
}

/// Whether the `scope` call `call` in a branch lends a list whose elements own memory at a path that cannot be read again
/// after the statement (`spx(&ys[i])` with the capture `i` of a `switch` case), so the list that the result borrows
/// into is not marked.
fn lentListUnmarked(c: *cy.Chunk, call: *ir.Expr) !bool {
    if (!call.type.info.borrow_only and !isBorrowType(call.type)) return false;
    const arg = scopeArgOf(call) orelse return false;
    var lent: std.ArrayListUnmanaged(BorrowedPlace) = .empty;
    defer lent.deinit(c.alloc);
    // `collectArgSlices` leaves out a path that is not `slicePath` (`&ys[k + 1]`), so look at the argument first.
    var place = copiedFrom(c, arg);
    if (place.code == .address_of) place = place.cast(.address_of).expr;
    if ((isManagedSlice(c, place.type) or isMarkedSpan(c, place.type)) and elemType(place).isManaged() and
        (!slicePath(c, place, null) or readsStmtLocal(c, place))) return true;
    try collectArgSlices(c, arg, call.type, &lent);
    for (lent.items) |q| {
        if (!isManagedSlice(c, q.place.type) and !isMarkedSpan(c, q.place.type)) continue;
        if (!elemType(q.place).isManaged()) continue;
        if (readsStmtLocal(c, q.place)) return true;
    }
    return false;
}

/// `holdElemIndexes` for a part of the value. `after_code` tells whether an operand before `expr` runs code that is
/// left in place.
/// `kept`: the local keeps `expr` as it is, or a part of a literal of it, not what a call gives for it.
fn holdElemIndexesIn(c: *cy.Chunk, expr: *ir.Expr, after_code: *bool, node: *ast.Node, kept: bool) anyerror!void {
    switch (expr.code) {
        .lift => return holdElemIndexesIn(c, expr.cast(.lift).child, after_code, node, kept),
        .init_case => return holdElemIndexesIn(c, expr.cast(.init_case).child, after_code, node, kept),
        .init => {
            const data = expr.cast(.init);
            for (data.args[0..data.nargs]) |arg| try holdOperandIndexes(c, arg, after_code, node, kept);
        },
        .call => {
            const call = expr.cast(.call);
            for (call.args[0..call.numArgs]) |arg| try holdOperandIndexes(c, arg, after_code, node, false);
        },
        .call_trait => {
            const call = expr.cast(.call_trait);
            for (call.args[0..call.nargs]) |arg| try holdOperandIndexes(c, arg, after_code, node, false);
        },
        // A field of a value that holds a borrow (`mkw(inner(&ys[k][0])).a`).
        .field => return holdElemIndexesIn(c, expr.cast(.field).rec, after_code, node, false),
        // A span that a branch gives, kept as it is (`sp := if (c) rows[k - 1].span() else ...`), marks its buffer when a
        // later statement borrows through it (N-329). Given to a call (`first(if ...)`), what the call returns does not.
        .local => if (!kept or !isMarkedSpan(c, expr.type) or !try branchSpanOk(c, expr)) try checkBranchIndexes(c, expr),
        // `(if (c) opt(&ys[k + 1][0]) else none).?`
        .deref, .unwrap_nz, .unwrap_addr => if (placeLocalRoot(expr)) |local| try checkBranchIndexes(c, local),
        .address_of => {
            try holdPlaceIndexes(c, expr, after_code.*, node);
            // A place in the result of a call that returns a borrow (`&inner(&ys[k + 0][0]).*`, N-318).
            if (placeCallRoot(expr.cast(.address_of).expr)) |call| try holdElemIndexesIn(c, call, after_code, node, false);
            // A place in the value of a branch expression (`&(if (c) &ys[k + 1][0] else ...).ns[0]`, N-319).
            if (placeLocalRoot(expr.cast(.address_of).expr)) |local| try checkBranchIndexes(c, local);
        },
        else => {},
    }
}

/// Whether the path `expr` reads a local of a block inside the statement, which ends before the statement marks what
/// it keeps (`case .a |i| => &ys[i][0]`).
fn readsStmtLocal(c: *cy.Chunk, expr: *ir.Expr) bool {
    var cur = expr;
    while (true) {
        switch (cur.code) {
            .local => {
                const id = liveLocalOfIr(c, cur.cast(.local).id) orelse return true;
                return blockOf(c, id) >= c.alias_stmt_block;
            },
            .field => cur = cur.cast(.field).rec,
            .deref => cur = cur.cast(.deref).expr,
            .unwrap_nz => cur = cur.cast(.unwrap_nz).option,
            .unwrap_addr => cur = cur.cast(.unwrap_addr).choice,
            .address_of => cur = cur.cast(.address_of).expr,
            .call => {
                const call = cur.cast(.call);
                if (call.numArgs != 2) return false;
                if (call.args[1].code == .local and readsStmtLocal(c, call.args[1])) return true;
                cur = call.args[0];
            },
            else => return false,
        }
    }
}

/// The local that the place `expr` is in, through fields, derefs and indexes (`(if (c) &a else &b).ns[0]`).
fn placeLocalRoot(expr: *ir.Expr) ?*ir.Expr {
    var cur = expr;
    while (true) {
        switch (cur.code) {
            .local => return cur,
            .field => cur = cur.cast(.field).rec,
            .deref => cur = cur.cast(.deref).expr,
            .unwrap_nz => cur = cur.cast(.unwrap_nz).option,
            .unwrap_addr => cur = cur.cast(.unwrap_addr).choice,
            .address_of => cur = cur.cast(.address_of).expr,
            .call => {
                const call = cur.cast(.call);
                if (call.numArgs != 2 or !std.mem.eql(u8, call.func.name(), "@index_addr")) return null;
                cur = call.args[0];
            },
            else => return null,
        }
    }
}

/// The call that returns the borrow that the place `expr` is in (`inner(&ys[k][0]).*`, `pick(&a).*.x`, also through
/// an index: `same(&ys[k][0]).ns[1]`). Null for a place in a local or a global, or behind a hook other than an index.
fn placeCallRoot(expr: *ir.Expr) ?*ir.Expr {
    var cur = expr;
    while (true) {
        switch (cur.code) {
            .field => cur = cur.cast(.field).rec,
            .deref => cur = cur.cast(.deref).expr,
            .unwrap_nz => cur = cur.cast(.unwrap_nz).option,
            .unwrap_addr => cur = cur.cast(.unwrap_addr).choice,
            .address_of => cur = cur.cast(.address_of).expr,
            .call => {
                const call = cur.cast(.call);
                if (call.numArgs == 2 and std.mem.eql(u8, call.func.name(), "@index_addr")) {
                    cur = call.args[0];
                    continue;
                }
                if (std.mem.startsWith(u8, call.func.name(), "@")) return null;
                if (!isBorrowType(cur.type) and !cur.type.info.borrow_only) return null;
                return cur;
            },
            .call_trait => {
                if (!isBorrowType(cur.type) and !cur.type.info.borrow_only) return null;
                return cur;
            },
            else => return null,
        }
    }
}

/// Whether `holdElemIndexes` would hold a computed index inside `expr`: an element of a managed slice that a borrow
/// argument points to (`inner(&ys[k][0])`).
pub fn hasElemIndexesToHold(c: *cy.Chunk, expr: *ir.Expr) anyerror!bool {
    switch (expr.code) {
        .lift => return hasElemIndexesToHold(c, expr.cast(.lift).child),
        .init_case => return hasElemIndexesToHold(c, expr.cast(.init_case).child),
        .init => {
            const data = expr.cast(.init);
            for (data.args[0..data.nargs]) |arg| {
                if ((isBorrowType(arg.type) or arg.type.info.borrow_only) and try hasElemIndexesToHold(c, arg)) return true;
            }
        },
        .call => {
            const call = expr.cast(.call);
            for (call.args[0..call.numArgs]) |arg| {
                if ((isBorrowType(arg.type) or arg.type.info.borrow_only) and try hasElemIndexesToHold(c, arg)) return true;
            }
        },
        .call_trait => {
            const call = expr.cast(.call_trait);
            for (call.args[0..call.nargs]) |arg| {
                if ((isBorrowType(arg.type) or arg.type.info.borrow_only) and try hasElemIndexesToHold(c, arg)) return true;
            }
        },
        .field => return hasElemIndexesToHold(c, expr.cast(.field).rec),
        .address_of => {
            const place = expr.cast(.address_of).expr;
            if (placeCallRoot(place)) |call| {
                if (try hasElemIndexesToHold(c, call)) return true;
            }
            if ((try sliceOfPlace(c, place)) == null and !isManagedSlice(c, place.type)) return false;
            return !slicePath(c, place, null) and indexesCanBeHeld(place) and hasComputedIndex(place);
        },
        else => {},
    }
    return false;
}

/// Whether the path of the place `expr` has an index that is not a constant (`indexesCanBeHeld`).
fn hasComputedIndex(expr: *ir.Expr) bool {
    var cur = expr;
    while (true) {
        switch (cur.code) {
            .field => cur = cur.cast(.field).rec,
            .deref => cur = cur.cast(.deref).expr,
            .unwrap_nz => cur = cur.cast(.unwrap_nz).option,
            .unwrap_addr => cur = cur.cast(.unwrap_addr).choice,
            .address_of => cur = cur.cast(.address_of).expr,
            .call => {
                const call = cur.cast(.call);
                if (call.numArgs != 2) return false;
                if (!isConst(call.args[1])) return true;
                cur = call.args[0];
            },
            else => return false,
        }
    }
}

/// Follows an operand that holds a borrow (`holdElemIndexesIn`). An operand that runs code once its indexes are held
/// (a call, an index that is not held) comes before the operands after it.
fn holdOperandIndexes(c: *cy.Chunk, arg: *ir.Expr, after_code: *bool, node: *ast.Node, kept: bool) !void {
    if (isBorrowType(arg.type) or arg.type.info.borrow_only) try holdElemIndexesIn(c, arg, after_code, node, kept);
    if (runsCode(c, arg)) after_code.* = true;
}

/// Holds the computed indexes of the borrow `addr` (`holdElemIndexes`).
fn holdPlaceIndexes(c: *cy.Chunk, addr: *ir.Expr, after_code: bool, node: *ast.Node) !void {
    const place = addr.cast(.address_of).expr;
    // An element of a managed slice, or such a slice itself, whose elements a `scope` call can borrow (`pick(&ys[k])`).
    if ((try sliceOfPlace(c, place)) == null and !isManagedSlice(c, place.type)) return;
    if (slicePath(c, place, null) or !indexesCanBeHeld(place)) return;
    if (after_code) {
        return c.reportErrorFmt("`{}` borrows into the elements of a list at a computed index after an operand that runs code, so the borrow cannot be checked while a local keeps it. Compute that operand or the index in a statement before this one.", &.{v(placeText(c, addr.node))}, addr.node);
    }
    if (c.ir.seq_pending > 0) try sema_move.seqFlush(c);
    var calls: std.ArrayListUnmanaged(*ir.Call) = .empty;
    defer calls.deinit(c.alloc);
    var cur = place;
    while (true) {
        switch (cur.code) {
            .field => cur = cur.cast(.field).rec,
            .deref => cur = cur.cast(.deref).expr,
            .unwrap_nz => cur = cur.cast(.unwrap_nz).option,
            .unwrap_addr => cur = cur.cast(.unwrap_addr).choice,
            .address_of => cur = cur.cast(.address_of).expr,
            .call => {
                const call = cur.cast(.call);
                try calls.append(c.alloc, call);
                cur = call.args[0];
            },
            else => break,
        }
    }
    // The outermost index first, in the order of the program.
    var i = calls.items.len;
    while (i > 0) {
        i -= 1;
        const slot: **ir.Expr = @constCast(&calls.items[i].args[1]);
        const key = slot.*;
        if (isConst(key)) continue;
        // A local of the program stays. A hidden one (`_seq`) ends with the statement.
        if (key.code == .local) {
            if (liveLocalOfIr(c, key.cast(.local).id)) |id| {
                if (!c.varStack.items[id].inner.local.hidden) continue;
            }
        }
        if (c.move_undo_depth > 0) try c.slot_undo.append(c.alloc, .{ .slot = slot, .orig = key });
        const held = try sema_local.declareHiddenLocal(c, held_index_name, key.type, sema.ExprResult.init2(key), node);
        c.varStack.items[held.id].lifetime = .initTemp();
        slot.* = (try sema_expr.semaLocal(c, held.id, node)).ir;
    }
}

/// Whether the path `expr` is one of `slicePath` but for its indexes, and those own no memory. A map takes a key that
/// owns memory each time that the path is read.
fn indexesCanBeHeld(expr: *ir.Expr) bool {
    var cur = expr;
    while (true) {
        switch (cur.code) {
            .local, .global, .captured => return true,
            .field => cur = cur.cast(.field).rec,
            .deref => cur = cur.cast(.deref).expr,
            .unwrap_nz => cur = cur.cast(.unwrap_nz).option,
            .unwrap_addr => cur = cur.cast(.unwrap_addr).choice,
            .address_of => cur = cur.cast(.address_of).expr,
            .call => {
                const call = cur.cast(.call);
                if (call.numArgs != 2 or !std.mem.eql(u8, call.func.name(), "@index_addr")) return false;
                const idx = call.args[1];
                if (idx.type.isManaged() and !isConst(idx)) return false;
                cur = call.args[0];
            },
            else => return false,
        }
    }
}

/// Temporaries of a statement that are released after the borrows that it keeps are marked.
pub const KeptTemps = struct {
    start: sema.LocalId,
    end: sema.LocalId,
    node: *ast.Node,
};

/// Keeps the temporaries from `var_start` up past the end of the statement, when the statement keeps a borrow in a
/// local and a release can run a `@deinit` of the program. They are then released after the borrow is marked
/// (`endStmtHolds`), so that a `@deinit` that changes the borrowed place panics (N-148). Returns whether they were
/// kept. The indexes and keys that the marks read are kept too (`isKeptKey`).
pub fn keepTemps(c: *cy.Chunk, var_start: usize, node: *ast.Node) !bool {
    if (c.alias_pending.items.len <= c.alias_stmt_pending or c.semaBlocks.items.len != c.alias_stmt_block) return false;
    for (c.varStack.items[var_start..]) |local| {
        if (releaseMayChange(c, local) or isKeptKey(local)) break;
    } else return false;
    for (c.varStack.items[var_start..]) |*local| cy.sema_borrow.unbindBorrowLocal(c, local);
    try c.alias_kept_temps.append(c.alloc, .{ .start = @intCast(var_start), .end = @intCast(c.varStack.items.len), .node = node });
    return true;
}

/// Releases what `keepTemps` kept from `start` on. The locals stay in the block, dead.
fn releaseKeptTemps(c: *cy.Chunk, start: usize) !void {
    while (c.alias_kept_temps.items.len > start) {
        const kept = c.alias_kept_temps.pop().?;
        var i = kept.end;
        while (i > kept.start) {
            i -= 1;
            if (c.varStack.items[i].type != .local) continue;
            try cy.sema_local.semaDestructLocal(c, &c.varStack.items[i], kept.node);
            c.varStack.items[i].type = .dead;
        }
    }
}

/// `markCreatedLater` for the first `end` borrows.
fn markCreatedLaterTo(c: *cy.Chunk, end: usize) void {
    const depth = c.semaProcs.items.len;
    for (c.alias_created.items[0..@min(end, c.alias_created.items.len)]) |*e| {
        if (e.proc == depth) e.later = true;
    }
}

/// A pointer that `holdPointer` moved into a hidden local for the statement (`Chunk.alias_ptr_subst`). A path that is
/// read again after the statement reads the pointer again.
pub const PtrSubst = struct {
    local: *ir.Expr,
    orig: *ir.Expr,
};

/// Where the per-statement lists of the runtime exclusivity check start for a statement (`sema_stmt.semaStmt`).
pub const StmtMark = struct {
    pending: usize,
    created: usize,
    subst: usize,
    temp_src: usize,
    branch_srcs: usize,
    branch_locals: usize,
    branch_vals: usize,
    branch_lists: usize,
    branch_calls: usize,
    branch_values: usize,
    global_branch: usize,
    global_created: usize,
    local_writes: usize,
    borrow_roots: usize,
    kept_temps: usize,
    scope_marks: usize,
};

/// A branch value that borrows a place of a global itself (`Chunk.alias_global_created`).
pub const GlobalCreated = struct {
    expr: *ir.Expr,
    proc: usize,
};

pub fn stmtMark(c: *cy.Chunk) StmtMark {
    return .{
        .pending = c.alias_pending.items.len,
        .created = c.alias_created.items.len,
        .subst = c.alias_ptr_subst.items.len,
        .temp_src = c.alias_temp_src.items.len,
        .branch_srcs = c.alias_branch_srcs.items.len,
        .branch_locals = c.alias_branch_locals.items.len,
        .branch_vals = c.alias_branch_vals.items.len,
        .branch_lists = c.alias_branch_lists.items.len,
        .branch_calls = c.alias_branch_calls.items.len,
        .branch_values = c.alias_branch_values.items.len,
        .global_branch = c.alias_global_branch.items.len,
        .global_created = c.alias_global_created.items.len,
        .local_writes = c.ir.local_writes.items.len,
        .borrow_roots = c.ir.borrow_roots.items.len,
        .kept_temps = c.alias_kept_temps.items.len,
        .scope_marks = c.alias_scope_marks.items.len,
    };
}

/// Drops what a statement or a discarded overload candidate recorded after `m`.
pub fn resetStmt(c: *cy.Chunk, m: StmtMark) void {
    c.alias_slot_requests.clearRetainingCapacity();
    c.alias_pending.items.len = @min(c.alias_pending.items.len, m.pending);
    c.alias_created.items.len = @min(c.alias_created.items.len, m.created);
    c.alias_scope_marks.items.len = @min(c.alias_scope_marks.items.len, m.scope_marks);
    c.alias_ptr_subst.items.len = @min(c.alias_ptr_subst.items.len, m.subst);
    c.alias_temp_src.items.len = @min(c.alias_temp_src.items.len, m.temp_src);
    c.alias_branch_srcs.items.len = @min(c.alias_branch_srcs.items.len, m.branch_srcs);
    c.alias_branch_locals.items.len = @min(c.alias_branch_locals.items.len, m.branch_locals);
    c.alias_branch_vals.items.len = @min(c.alias_branch_vals.items.len, m.branch_vals);
    c.alias_branch_lists.items.len = @min(c.alias_branch_lists.items.len, m.branch_lists);
    c.alias_branch_calls.items.len = @min(c.alias_branch_calls.items.len, m.branch_calls);
    c.alias_branch_values.items.len = @min(c.alias_branch_values.items.len, m.branch_values);
    c.alias_global_branch.items.len = @min(c.alias_global_branch.items.len, m.global_branch);
    c.alias_global_created.items.len = @min(c.alias_global_created.items.len, m.global_created);
    c.ir.truncLocalWrites(m.local_writes);
    c.alias_kept_temps.items.len = @min(c.alias_kept_temps.items.len, m.kept_temps);
}

/// Records that a fiber of a `scope` block keeps the borrows of the arguments `lit` of `s.start` until the block ends.
/// A local that kept them would mark the places that the checks cannot follow otherwise: a place in the elements of a
/// list (`&ys[1]`, which a copy of the list `xs := ys` can replace), in a list of plain data behind a borrow
/// (`&q.*[0]`), or behind a reference. A mark that lasts past the body does not exist, so such a borrow is refused when
/// the statement ends (`checkFiberHolds`, N-374). The local of the block `scope_local` stands for the fibers: the marks
/// would be made as for a local of the body, with no `_hold` local (`holdSliceBuffers`).
pub fn keepFiberBorrows(c: *cy.Chunk, scope_local: sema.LocalId, lit: *ir.Expr) !void {
    try c.alias_pending.append(c.alloc, .{
        .target = scope_local, .owner = cy.NullId, .init = lit, .proc = c.semaProcs.items.len,
        .target_ir = c.varStack.items[scope_local].inner.local.id, .fiber = true,
    });
}

fn reportFiberBorrow(c: *cy.Chunk, node: *ast.Node) anyerror {
    return c.reportErrorFmt("A fiber of the `scope` block cannot take `{}`: it borrows into the elements of a list or behind a reference, which is not checked while the fibers run. Give the fiber the list itself (`&xs`) and an index instead.", &.{v(placeText(c, node))}, node);
}

/// Refuses the borrows of the arguments of a fiber (`keepFiberBorrows`) when keeping them made a mark from the local
/// `first` on, or when they come from a local whose borrow a mark checks.
fn checkFiberHolds(c: *cy.Chunk, p: AliasPending, first: usize) !void {
    var node: ?*ast.Node = null;
    var id = first;
    while (id < c.varStack.items.len) : (id += 1) {
        const local = c.varStack.items[id];
        if (local.type != .local) continue;
        node = local.inner.local.declIrStart.node;
        break;
    }
    if (node == null) {
        var srcs: std.ArrayListUnmanaged(sema.LocalId) = .empty;
        defer srcs.deinit(c.alloc);
        try sourceLocals(c, p.init, &srcs);
        for (srcs.items) |src| {
            if (src == p.target) continue;
            if (localKeepsMarks(c, src)) {
                const name = c.varStack.items[src].name();
                return c.reportErrorFmt("A fiber of the `scope` block cannot take the borrow that `{}` holds: a mark checks it for `{}`, which can end before the fibers are done. Give the fiber what holds the place (`&xs`) and an index instead.", &.{ v(name), v(name) }, p.init.node);
            }
        }
        return;
    }
    // The argument of the literal that the mark is for (`first(&ys)`, not `ys`).
    var at = node.?;
    if (p.init.code == .init) {
        const init = p.init.cast(.init);
        const pos = at.pos();
        for (init.args[0..init.nargs]) |arg| {
            if (arg.node.pos() <= pos and pos < arg.node.end()) {
                at = arg.node;
                break;
            }
        }
    }
    return reportFiberBorrow(c, at);
}

/// Records that the statement keeps the borrow `init` of `owner` in the local `target`.
pub fn keepLocalBorrow(c: *cy.Chunk, target: sema.LocalId, owner: sema.LocalId, init: *ir.Expr) !void {
    try c.alias_pending.append(c.alloc, .{
        .target = target, .owner = owner, .init = init, .proc = c.semaProcs.items.len,
        .target_ir = c.varStack.items[target].inner.local.id, .lend_t = c.alias_lend_t,
    });
}

/// Records a borrow `&p` or `&&p` that the program wrote. A borrow that an `if` or a `switch` expression gives is read
/// out of a hidden local, which does not tell the place. The places that such a kept borrow can point to are therefore
/// those that its statement borrowed.
pub fn noteBorrowExpr(c: *cy.Chunk, res: sema.ExprResult) !void {
    if (res.ir.code != .address_of) return;
    const place = res.ir.cast(.address_of).expr;
    // A place in a case element of a vector of a local is marked like the elements of a list (`&arr[0]` for the value
    // of `switch arr[0]: case .s |&x| => x`, `vectorElemPlace`, N-366).
    if ((try sliceOfPlace(c, place)) != null or vectorElemPlace(c, place) != null) {
        try c.alias_created.append(c.alloc, .{ .expr = res.ir, .proc = c.semaProcs.items.len, .slice = true });
    }
    if (findAnchor(place) == null and !try callBehindRef(c, place, 0)) return;
    try c.alias_created.append(c.alloc, .{ .expr = res.ir, .proc = c.semaProcs.items.len });
}

/// Whether the place is read through a `scope` call that borrows a place behind a reference (`&hh.items()[0]` and
/// `&hh.fst().*` of `hh ^H`, `tempCallUnder`).
fn callBehindRef(c: *cy.Chunk, place: *ir.Expr, depth: usize) !bool {
    if (depth > 8) return false;
    const call = tempCallUnder(c, place) orelse return false;
    const rec = (try scopeReceiver(c, call)) orelse return false;
    if (rec.unheld or rec.target != null) return true;
    const p = rec.place orelse return false;
    // A global itself is no anchor (`findAnchor`): a borrow into what it holds is `sema_borrow.borrowsIntoGlobalBuffer`.
    return findAnchor(p) != null or try callBehindRef(c, p, depth + 1);
}

/// Records a borrow that a `scope` call returned (`first_of(&h)`) as the value of a branch of an `if` or `switch`
/// expression or of `?else` (`sema_borrow.joinBranchOwner`), like `noteBorrowExpr`. The value is read out of a hidden
/// local, so `keptPlaces` finds the places from this record.
pub fn noteBranchValue(c: *cy.Chunk, res: sema.ExprResult) !void {
    if (cy.sema_borrow.borrowsIntoGlobalBuffer(c, res.ir)) {
        try c.alias_global_branch.append(c.alloc, .{ .node = res.ir.node, .created = c.alias_created.items.len,
            .unmarked = unmarkedGlobalBranch(c, res.ir) });
    } else if (cy.sema_borrow.borrowsGlobalPlace(c, res.ir)) {
        try c.alias_global_branch.append(c.alloc, .{ .node = res.ir.node, .created = c.alias_created.items.len, .place = true });
        // A local or a loop that keeps the value marks the place (`gg := if (c) &G else &G`, N-53). Only the branch
        // values are recorded. A borrow of the global that a condition or an argument takes (`if (cnt(&G) > 0) ...`) is
        // not kept.
        try c.alias_global_created.append(c.alloc, .{ .expr = res.ir, .proc = c.semaProcs.items.len });
    }
    try sourceLocals2(c, res.ir, &c.alias_branch_srcs, false);
    // Or the value of an inner branch expression that took such a value (`if (a) (if (b) &ys[k][0] else ...) else ...`).
    const inner: ?*ast.Node = if (res.ir.code == .address_of)
        (if (placeLocalRoot(res.ir.cast(.address_of).expr)) |l| unheldLocal(c, l) else null)
    else
        unheldLocal(c, res.ir);
    const unheld = inner orelse if (try branchUnmarked(c, res.ir)) res.ir.node else null;
    try c.alias_branch_vals.append(c.alloc, .{ .expr = res.ir, .unheld = unheld });
    return noteScopeValue(c, res, false);
}

/// Records a `scope` call (`first_of(&h)`) whose result borrows a place behind a reference, so that a later call or
/// change in the statement is found (`CreatedBorrow.later`). Such a change matters when it comes before a local that
/// keeps the result is marked (`checkNoLaterCall`), or before a call that takes the result as an argument runs
/// (`noteCallOfCreated`).
fn noteScopeCall(c: *cy.Chunk, res: sema.ExprResult) !void {
    if (res.ir.code != .call) return;
    if (res.ir.cast(.call).func.sig.scope_param_idx == cy.NullU8) return;
    return noteScopeValue(c, res, true);
}

fn noteScopeValue(c: *cy.Chunk, res: sema.ExprResult, call_only: bool) !void {
    var cur = res.ir;
    while (true) {
        switch (cur.code) {
            .lift => cur = cur.cast(.lift).child,
            .init_case => cur = cur.cast(.init_case).child,
            else => break,
        }
    }
    if (cur.code == .init or isOptionInit(c, cur)) {
        // For a literal that a branch gives (`if (c) W{p: h.at(1)} else ...`), record the calls in it.
        const init = if (cur.code == .init) cur.cast(.init) else cur.cast(.call).args[0].cast(.init);
        for (init.args[0..init.nargs]) |arg| {
            if (arg.type.info.borrow_only) try noteScopeValue(c, sema.ExprResult.init2(arg), call_only);
        }
        return;
    }
    // A place in what a `scope` call returned (`&pk(&ys[0]).ns[0]`) records what the call borrows.
    const in_call = cur.code == .address_of and tempCallUnder(c, cur.cast(.address_of).expr) != null;
    if (cur.code != .call and cur.code != .call_trait and !in_call) return;
    var slices: std.ArrayListUnmanaged(BorrowedPlace) = .empty;
    defer slices.deinit(c.alloc);
    try collectSlicePlaces(c, cur, &slices);
    if (slices.items.len > 0) {
        var entry = CreatedBorrow{
            .expr = res.ir, .proc = c.semaProcs.items.len, .place_node = slices.items[0].node, .call_only = call_only, .slice = true,
        };
        // An argument after the borrow could already have replaced the element (`two(&rs[0][1], chg())`).
        var found = false;
        for (c.alias_created.items) |e| {
            // An entry from another analysis of this same call is not an argument of it.
            if (e.proc != entry.proc or !e.slice or e.placeNode() != entry.placeNode() or e.expr.node == entry.expr.node) continue;
            entry.later = (!found or entry.later) and e.later;
            entry.later_deinit = entry.later_deinit orelse e.later_deinit;
            found = true;
        }
        try c.alias_created.append(c.alloc, entry);
    }
    if (in_call) return;
    const rec = (try scopeReceiver(c, cur)) orelse return;
    // A place reached through a pointer that the compiler made (`n?.name_ref()` borrows `n` through one) is a
    // place of a local, which the borrow checker counts.
    const behind_ref = rec.unheld or rec.target != null or (rec.place != null and refAnchored(rec.place.?));
    if (!behind_ref) return;
    try c.alias_created.append(c.alloc, .{
        .expr = res.ir, .proc = c.semaProcs.items.len, .place_node = rec.node, .call_only = call_only,
    });
}

/// Whether `place` is in a global or behind a reference (`^T`), like `findAnchor` without a raw pointer.
fn refAnchored(place: *ir.Expr) bool {
    var cur = place;
    while (true) {
        switch (cur.code) {
            .global, .captured => return true,
            .field => {
                const rec = cur.cast(.field).rec;
                switch (rec.type.kind()) {
                    .pointer => return rec.type.isRefPointer(),
                    .borrow, .ex_borrow, .borrow_trait => return false,
                    else => cur = rec,
                }
            },
            .deref => {
                const inner = cur.cast(.deref).expr;
                if (inner.code == .call) {
                    const call = inner.cast(.call);
                    if (call.numArgs == 0 or call.args[0].code != .address_of) return false;
                    cur = call.args[0].cast(.address_of).expr;
                    continue;
                }
                if (inner.code == .unwrap_addr and inner.cast(.unwrap_addr).choice.code == .address_of) {
                    // The payload of an option (`h.o.?.xs` of `o ?T`) is in the option, which is in its holder (`anchorOf`).
                    cur = inner.cast(.unwrap_addr).choice.cast(.address_of).expr;
                    continue;
                }
                return inner.type.isRefPointer();
            },
            .unwrap_nz => cur = cur.cast(.unwrap_nz).option,
            else => return false,
        }
    }
}

/// After a statement, marks the places behind a reference that the borrows it kept in locals point into, so that a
/// change through another name (`b := a`, then `b.* << 1`) panics while the borrow is alive (`AliasHold`).
pub fn endStmtHolds(c: *cy.Chunk, m: StmtMark) !void {
    defer resetStmt(c, m);
    try holdPending(c, m.pending, m.created, m.global_created, m.local_writes);
    try releaseKeptTemps(c, m.kept_temps);
    try addHoldSlots(c);
}

/// Marks the places behind a reference that the capture `target` of `if (e) |r|:` or `while (e) |r|:` borrows
/// (`if (opt_of(&h)) |r|`), before the body that uses it. The hold has no owner and lasts while the capture does
/// (`holdersLive`), so the marks end with the body, as the borrow checker counts a capture.
pub fn holdCapture(c: *cy.Chunk, target: sema.LocalId, init: *ir.Expr) !void {
    const start = c.alias_pending.items.len;
    defer c.alias_pending.items.len = start;
    try keepLocalBorrow(c, target, cy.NullId, init);
    // Only the borrows that the head wrote, not those of the statements around it.
    try holdPending(c, start, c.alias_stmt_created, c.alias_stmt_global_created, c.alias_stmt_local_writes);
}

/// `endStmtHolds` for the borrows kept from `pending` on. `created` is where the borrows that the statement wrote
/// start (`keptPlaces`).
fn holdPending(c: *cy.Chunk, pending: usize, created: usize, global_created: usize, writes: usize) !void {
    // The marks that this statement made, each with the node of the borrow that it marks. Another local that keeps the
    // same borrow (`r, k := &&a.*[0], 1` keeps it in `_multi` and in `r`) shares the mark.
    // The place is compared too, since one borrow can mark two places: the result of `via(&j.n)` (`scope n &^N`) borrows
    // `j.n` and its target, both at the node of the argument (N-180).
    var made: std.ArrayListUnmanaged(struct { node: *ast.Node, place: *ir.Expr, first: sema.LocalId }) = .empty;
    defer made.deinit(c.alloc);
    var i = pending;
    while (i < c.alias_pending.items.len) : (i += 1) {
        var p = c.alias_pending.items[i];
        // A borrow read from a hidden local of the statement that is gone (`r, k = e, 1` reads `_multi`) comes from
        // what that local was given.
        if (p.init.code == .local) {
            var k = i;
            while (k > pending) {
                k -= 1;
                const t = c.alias_pending.items[k];
                if (t.target_ir != p.init.cast(.local).id) continue;
                // The hidden local can also stay to the end of the block after it gave its value away (`_multi` of
                // `gg, n := &G, 1`).
                if (t.target < c.varStack.items.len and !c.varStack.items[t.target].inner.local.hidden) continue;
                p.init = t.init;
                break;
            }
        }
        // A hidden local of the statement (`_multi` of `r, k := &a.*[0], 1`) passed the borrow on and is gone. The
        // borrow is marked for the local that took it from there.
        if (p.target >= c.varStack.items.len) continue;
        var firsts: std.ArrayListUnmanaged(sema.LocalId) = .empty;
        defer firsts.deinit(c.alloc);
        const fiber_first = c.varStack.items.len;
        var places = try keptPlaces(c, p, created, global_created);
        defer places.deinit(c.alloc);
        places: for (places.items) |place| {
            for (made.items) |e| {
                if (e.node == place.node and samePath(e.place, place.place)) {
                    try firsts.append(c.alloc, e.first);
                    continue :places;
                }
            }
            try checkNoLaterCall(c, place, p.proc);
            // The mark reads the place again after the statement, through the local that the path starts from. A
            // statement that sets that local (`cur = &cur.next.?.*`, `v, r = &r.next.?.*, s`) would mark another place.
            if (rootWritten(c, place.place, writes)) {
                if (rootIsLocal(place.place, p.target_ir)) {
                    const advice = if (isCursorLocal(c, p.target_ir)) "Keep the cursor as a reference (`^T`)." else "Take the borrow into another local first.";
                    return c.reportErrorFmt("`{}` is set to a borrow of a place behind a reference that it reaches itself, so the place cannot be checked after the statement. {}", &.{v(rootName(c, place.place)), v(advice)}, place.node);
                }
                return c.reportErrorFmt("`{}` keeps a borrow of a place behind a reference that `{}` reaches, which the same statement changes, so the place cannot be checked after it. Change `{}` in another statement.", &.{v(keeperName(c, p, place.node)), v(rootName(c, place.place)), v(rootName(c, place.place))}, place.node);
            }
            if (try holdPlace(c, p.owner, place)) |first| {
                try firsts.append(c.alloc, first);
                try made.append(c.alloc, .{ .node = place.node, .place = place.place, .first = first });
            }
        }
        try checkHoldOutlives(c, p, firsts.items);
        try holdSliceBuffers(c, p, created, writes);
        if (p.fiber) try checkFiberHolds(c, p, fiber_first);
    }
}

/// Rejects the borrows that the head of a statement keeps in a local (`if set(&&w, &a.*[0]):`). This is checked before
/// a statement of the body, because such a borrow would be marked only after the body.
pub fn checkHeadHolds(c: *cy.Chunk, m: StmtMark) !void {
    _ = m;
    if (c.alias_pending.items.len == 0) return;
    for (c.alias_pending.items) |p| {
        if (p.proc != c.semaProcs.items.len) continue;
        var places = try keptPlaces(c, p, 0, 0);
        defer places.deinit(c.alloc);
        if (places.items.len == 0) continue;
        return c.reportErrorFmt("`{}` borrows a place behind a reference, and the head of this statement keeps the borrow in a local. Take the borrow in a statement before it.", &.{v(placeText(c, places.items[0].node))}, places.items[0].node);
    }
}

/// The places behind a reference that the kept borrow `p` points into. When the value of `p` does not show them because
/// it is read out of a hidden local, the result is the borrows of such places that the statement wrote from `created`
/// on.
fn keptPlaces(c: *cy.Chunk, p: AliasPending, created: usize, global_created: usize) !std.ArrayListUnmanaged(BorrowedPlace) {
    var places: std.ArrayListUnmanaged(BorrowedPlace) = .empty;
    errdefer places.deinit(c.alloc);
    try collectPlaces(c, p.init, &places);
    dropUnanchored(&places);
    // For a value read out of a hidden local of the statement, take what the branches borrowed. The value is a branch
    // value (`if (c) hh.fst() else ...`), or an element of a span that a branch gave
    // (`&(if (c) hh.items() else ...)[0]`, N-48).
    // The same goes for a value that shows other places beside such a read (`W2{a: &K, b: if (c) &G else &G}`, N-53).
    if ((places.items.len == 0 and sourceLocal(c, p.init) == null) or readsGoneLocal(c, p.init, 0)) {
        for (c.alias_created.items[@min(created, c.alias_created.items.len)..]) |e| {
            if (e.proc != p.proc or e.slice or e.arg_only or e.call_only) continue;
            try collectPlaces(c, e.expr, &places);
        }
        // The branches can also borrow a place of a global itself (`gg := if (c) &G else &G`, `o ?else &G`, N-53).
        for (c.alias_global_created.items[@min(global_created, c.alias_global_created.items.len)..]) |e| {
            if (e.proc != p.proc) continue;
            try collectPlaces(c, e.expr, &places);
        }
        dropUnanchored(&places);
    }
    return places;
}

/// Whether the value `expr` reads a local that ended with the statement (the hidden local of a branch expression in
/// `W2{a: &K, b: if (c) &G else &G}`).
fn readsGoneLocal(c: *cy.Chunk, expr: *ir.Expr, depth: usize) bool {
    if (depth > 16) return false;
    return switch (expr.code) {
        .local => liveLocalOfIr(c, expr.cast(.local).id) == null,
        .init => {
            const init = expr.cast(.init);
            for (init.args[0..init.nargs]) |arg| {
                if (readsGoneLocal(c, arg, depth + 1)) return true;
            }
            return false;
        },
        .init_case => readsGoneLocal(c, expr.cast(.init_case).child, depth + 1),
        .lift => readsGoneLocal(c, expr.cast(.lift).child, depth + 1),
        .trait => readsGoneLocal(c, expr.cast(.trait).ref, depth + 1),
        .field => readsGoneLocal(c, expr.cast(.field).rec, depth + 1),
        .deref => readsGoneLocal(c, expr.cast(.deref).expr, depth + 1),
        .address_of => readsGoneLocal(c, expr.cast(.address_of).expr, depth + 1),
        .unwrap_nz => readsGoneLocal(c, expr.cast(.unwrap_nz).option, depth + 1),
        .unwrap_addr => readsGoneLocal(c, expr.cast(.unwrap_addr).choice, depth + 1),
        else => false,
    };
}

/// The anchor of a place that a local keeps a borrow of. This is the result of `findAnchor`, or a place of a global
/// itself that manages memory (`gg := &G`, `xs := &G.xs`, N-51). A borrow taken through the local (`&gg.xs[0]`) points
/// into that memory. An assignment to the global by its name would free the memory, so the place is marked while the
/// local lives.
fn keptAnchor(place: *ir.Expr) ?*ir.Expr {
    if (findAnchor(place)) |anchor| return anchor;
    // A value that holds a case is marked too: a write of another case takes away the payload (N-231).
    if (!place.type.isBorrowMarked()) return null;
    // Follow fields and the elements of a `[N]T` (`&GV[0].xs`), whose anchor is the vector. Such a path can be read
    // again (`clonePlace`).
    var cur = place;
    var anchor = place;
    while (true) {
        switch (cur.code) {
            .global => return anchor,
            .field => {
                const rec = cur.cast(.field).rec;
                switch (rec.type.kind()) {
                    .pointer, .borrow, .ex_borrow, .borrow_trait => return null,
                    else => if (rec.type.isRefPointer()) return null,
                }
                cur = rec;
            },
            .deref => {
                const inner = cur.cast(.deref).expr;
                if (inner.code != .call) return null;
                const call = inner.cast(.call);
                if (call.numArgs == 0 or call.args[0].code != .address_of) return null;
                const vec = call.args[0].cast(.address_of).expr;
                if (vec.type.kind() != .vector and vec.type.kind() != .partial_vector) return null;
                cur = vec;
                anchor = vec;
            },
            else => return null,
        }
    }
}

fn dropUnanchored(places: *std.ArrayListUnmanaged(BorrowedPlace)) void {
    var i: usize = 0;
    while (i < places.items.len) {
        if (keptAnchor(places.items[i].place) == null) {
            _ = places.swapRemove(i);
        } else i += 1;
    }
}

/// Marks the place `p`, which is behind a reference. The path to the place is read again after the statement. It
/// consists only of fields, dereferences, unwraps and live locals, so it reaches the same place. A pointer that a call
/// of the statement held in a hidden local (`first(&self.h.xs)`) is read again from where the call read it.
fn holdPlace(c: *cy.Chunk, owner: sema.LocalId, p: BorrowedPlace) !?sema.LocalId {
    const anchor = keptAnchor(p.place) orelse return null;
    const copy = cloneAnchor(c, anchor) catch |err| {
        if (err != error.Unexpected) return err;
        return reportUnheldPlace(c, p.node);
    };
    if (!livePlace(c, copy)) return reportUnheldPlace(c, p.node);
    const first: sema.LocalId = @intCast(c.varStack.items.len);
    const held = (try anchorOf(c, copy, null, p.node)) orelse return null;
    _ = try mark2(c, held, p.ex, true, p.node, null);
    try c.alias_holds.append(c.alloc, .{ .owner = owner, .first = first, .end = @intCast(c.varStack.items.len) });
    return first;
}

/// Rejects the borrow of `place` when a call of the statement after the borrow (`r, k := &h.xs[0], grow(h2)`,
/// `W{p: &h.xs[0], k: grow(h2)}`) could change the place before the mark, which comes after the statement. A call that
/// takes the borrow as an argument does not count, because it marks the place while it runs.
fn checkNoLaterCall(c: *cy.Chunk, place: BorrowedPlace, proc: usize) !void {
    var found = false;
    var later = true;
    var deinit: ?*cy.Type = null;
    for (c.alias_created.items) |e| {
        if (e.proc != proc or e.slice != place.slice or e.branch_result or e.placeNode() != place.node) continue;
        found = true;
        // A copy that an overload probe analyzed does not count against the one that was kept.
        later = later and e.later;
        deinit = deinit orelse e.later_deinit;
    }
    if (found and later) {
        if (place.vec) {
            return c.reportErrorFmt("`{}` borrows into a case element of a vector. A later call or change in this statement could reorder the vector before the borrow is checked. Take the borrow in a statement of its own, or after that call.", &.{v(placeText(c, place.node))}, place.node);
        }
        if (place.slice) {
            if (deinit) |type_| {
                const type_name = try c.sema.allocTypeName(type_);
                defer c.alloc.free(type_name);
                return c.reportErrorFmt("`{}` borrows into the elements of a list, which copies of the list share. A temporary `{}` of this statement is released before the borrow is checked, and its `@deinit` could replace the element. Keep the temporary in a local first, or compute what needs it in a statement before this one.", &.{v(placeText(c, place.node)), v(type_name)}, place.node);
            }
            return c.reportErrorFmt("`{}` borrows into the elements of a list, which copies of the list share. A later call or change in this statement could replace the element before the borrow is checked. Take the borrow in a statement of its own, or after that call.", &.{v(placeText(c, place.node))}, place.node);
        }
        if (c.alias_return != .none) {
            return c.reportErrorFmt("`{}` borrows a place behind a reference, but a later call, change or release of a temporary in this `return` could change the place before the caller gets the borrow. Compute what needs it in a statement before the `return`.", &.{v(placeText(c, place.node))}, place.node);
        }
        if (deinit) |type_| {
            const type_name = try c.sema.allocTypeName(type_);
            defer c.alloc.free(type_name);
            return c.reportErrorFmt("`{}` borrows a place behind a reference, but a temporary `{}` of this statement is released before the local that keeps the borrow is checked, and its `@deinit` could change the place. Keep the temporary in a local first, or compute what needs it in a statement before this one.", &.{v(placeText(c, place.node)), v(type_name)}, place.node);
        }
        return c.reportErrorFmt("`{}` borrows a place behind a reference, but a later call or change in this statement could change the place before the local that keeps the borrow is checked. Take the borrow in a statement of its own, or after that call.", &.{v(placeText(c, place.node))}, place.node);
    }
}

fn reportUnheldPlace(c: *cy.Chunk, node: *ast.Node) anyerror {
    if (node.type() == .ident) {
        // The reference is in a local already. A later argument can replace it, so the call has a copy that ends with
        // the statement (`sema_move.seqPushPlaceArg`).
        return c.reportErrorFmt("The result borrows from `{}`, but a later argument of this call can replace `{}`. Compute that argument in a statement before this one.", &.{v(placeText(c, node)), v(placeText(c, node))}, node);
    }
    return c.reportErrorFmt("`{}` borrows a place behind a reference that is read with a call or an index, and a local keeps the borrow. Keep the reference in a local first (`n := ...`), then borrow through it.", &.{v(placeText(c, node))}, node);
}

/// The live local of the current function whose IR id is `id`.
pub fn liveLocalOfIr(c: *cy.Chunk, id: u8) ?sema.LocalId {
    var k = c.varStack.items.len;
    while (k > c.proc().varStart) {
        k -= 1;
        const local = c.varStack.items[k];
        if (local.type == .local and local.inner.local.id == id) return @intCast(k);
    }
    return null;
}

/// Whether the locals that the path `expr` reads are alive.
fn livePlace(c: *cy.Chunk, expr: *ir.Expr) bool {
    return switch (expr.code) {
        .local => blk: {
            const id = liveLocalOfIr(c, expr.cast(.local).id) orelse break :blk false;
            // A hidden local (`_ref` of `holdPointer`) ended with the statement, and its id can be taken again. One
            // that `keepTemps` kept for the marks is still there, and so is an index of `holdElemIndexes` that a declaration
            // keeps to the end of the block (`o, n := &ys[k + 0][0], 1`).
            const local = c.varStack.items[id];
            break :blk !local.inner.local.hidden or keptTemp(c, id) or std.mem.eql(u8, local.name(), held_index_name);
        },
        // An element of a map whose key a hidden local keeps for the marks, which copy it (`via(&g.m[s])` of
        // `scope n &^N` marks the target of `g.m[s]`, N-180). Another index is not read again (`r := &hs[0].xs[0]` is an
        // error, N-16).
        .call => blk: {
            const call = expr.cast(.call);
            if (!builtinIndex(c, call.func) or call.numArgs == 0 or !livePlace(c, call.args[0])) break :blk false;
            var kept = false;
            for (call.args[1..call.numArgs]) |arg| {
                if (isConst(arg)) continue;
                const key = copiedKey(arg) orelse arg;
                if (key.code != .local or !livePlace(c, key)) break :blk false;
                // A `str` key is lent to the call, so its hidden local is read without a copy (`holdPlaceKeys`).
                if (copiedKey(arg) != null or isHeldStrKey(c, key)) kept = true;
            }
            break :blk kept;
        },
        .global, .captured => true,
        .field => livePlace(c, expr.cast(.field).rec),
        .deref => livePlace(c, expr.cast(.deref).expr),
        .unwrap_nz => livePlace(c, expr.cast(.unwrap_nz).option),
        .unwrap_addr => livePlace(c, expr.cast(.unwrap_addr).choice),
        .address_of => livePlace(c, expr.cast(.address_of).expr),
        else => false,
    };
}

fn isHeldStrKey(c: *cy.Chunk, key: *ir.Expr) bool {
    if (key.type.id() != bt.Str) return false;
    const id = liveLocalOfIr(c, key.cast(.local).id) orelse return false;
    return isKeptKey(c.varStack.items[id]);
}

/// Whether the local `id` is one that `keepTemps` kept past the statement.
fn keptTemp(c: *cy.Chunk, id: sema.LocalId) bool {
    for (c.alias_kept_temps.items) |kept| {
        if (id >= kept.start and id < kept.end) return true;
    }
    return false;
}

/// The local that the value `expr` is read from (`r`, `w.p`), when it is a live local of the function.
fn sourceLocal(c: *cy.Chunk, expr: *ir.Expr) ?sema.LocalId {
    var cur = expr;
    while (true) {
        switch (cur.code) {
            .local => return liveLocalOfIr(c, cur.cast(.local).id),
            .field => cur = cur.cast(.field).rec,
            .deref => cur = cur.cast(.deref).expr,
            .unwrap_nz => cur = cur.cast(.unwrap_nz).option,
            .unwrap_addr => cur = cur.cast(.unwrap_addr).choice,
            .address_of => cur = cur.cast(.address_of).expr,
            .lift => cur = cur.cast(.lift).child,
            .init_case => cur = cur.cast(.init_case).child,
            .call => {
                // The `scope` argument that a call's result borrows from (`id(e)`).
                const call = cur.cast(.call);
                const idx = call.func.sig.scope_param_idx;
                if (idx == cy.NullU8 or idx >= call.numArgs) return null;
                cur = call.args[idx];
            },
            else => return null,
        }
    }
}

/// The local that the value `expr` is read from, as in `sourceLocal`, but dead or alive. It is also found through an
/// element of a span that the local holds (`&s[1]`) and through the hidden local that keeps the result of a call
/// (`&s[0..3][1]`).
fn valueLocal(c: *cy.Chunk, expr: *ir.Expr) ?*ir.Expr {
    var cur = expr;
    while (true) {
        cur = substOrig(c, cur);
        switch (cur.code) {
            .local => cur = tempSrc(c, cur) orelse return cur,
            .field => cur = cur.cast(.field).rec,
            .deref => cur = cur.cast(.deref).expr,
            .unwrap_nz => cur = cur.cast(.unwrap_nz).option,
            .unwrap_addr => cur = cur.cast(.unwrap_addr).choice,
            .address_of => cur = cur.cast(.address_of).expr,
            .lift => cur = cur.cast(.lift).child,
            .init_case => cur = cur.cast(.init_case).child,
            .bitcast => cur = cur.cast(.bitcast).expr,
            .call => {
                const call = cur.cast(.call);
                if (call.numArgs > 0 and builtinIndex(c, call.func)) {
                    cur = call.args[0];
                    continue;
                }
                const idx = call.func.sig.scope_param_idx;
                if (idx == cy.NullU8 or idx >= call.numArgs) return null;
                cur = call.args[idx];
            },
            else => return null,
        }
    }
}

/// The local with the IR id `id` that a `return` moved out (`return w`, `return move w`). The caller gets its borrows.
fn returnedLocal(c: *cy.Chunk, id: u8) ?sema.LocalId {
    if (c.alias_return == .none) return null;
    var k = c.varStack.items.len;
    while (k > c.proc().varStart) {
        k -= 1;
        const local = c.varStack.items[k];
        // Not the hidden local of a branch expression that ended (`return if (c) r else r`).
        if (local.type == .dead and local.inner.local.id == id and !local.inner.local.hidden) return @intCast(k);
    }
    return null;
}

/// Adds to `out` the live locals that the value `expr` copies borrows from. These are the `valueLocal` of `expr`, and
/// those of the values that a struct literal or an option holds (`w = W{p: r}`, `out = r` of `out ?&T`). An option `?&T`
/// is built with `.init`.
fn sourceLocals(c: *cy.Chunk, expr: *ir.Expr, out: *std.ArrayListUnmanaged(sema.LocalId)) !void {
    return sourceLocals2(c, expr, out, true);
}

/// `sourceLocals`. With `branches`, a value read out of a hidden local takes the sources of the statement's branches.
/// `branches` is false while those sources are being recorded (`noteBranchValue`), because the sources of an inner
/// branch expression are there already.
fn sourceLocals2(c: *cy.Chunk, expr: *ir.Expr, out: *std.ArrayListUnmanaged(sema.LocalId), branches: bool) !void {
    // A raw pointer that is an element (`last = s[0]`) is not followed to the span. The program has to check it.
    const raw = expr.type.kind() == .pointer and !expr.type.isRefPointer();
    if (raw) {
        if (sourceLocal(c, expr)) |src| return out.append(c.alloc, src);
    } else if (valueLocal(c, expr)) |local| {
        if (liveLocalOfIr(c, local.cast(.local).id) orelse returnedLocal(c, local.cast(.local).id)) |src| {
            return out.append(c.alloc, src);
        }
        // For a value read out of a hidden local of the statement (`out = if (c) r else r`), take the locals that the
        // branches of the statement gave.
        if (!branches) return;
        const items = c.alias_branch_srcs.items;
        return out.appendSlice(c.alloc, items[@min(c.alias_stmt_branch_srcs, items.len)..]);
    }
    switch (expr.code) {
        .init => {
            const init = expr.cast(.init);
            for (init.args[0..init.nargs]) |arg| {
                // A value read out of a borrow (`P{p: r, k: s[1]}` with `k int`) holds none.
                if (!isBorrowType(arg.type) and !arg.type.info.borrow_only and arg.type.kind() != .pointer) continue;
                try sourceLocals2(c, arg, out, branches);
            }
        },
        // A conversion to an option (`?W(W{p: r})`).
        .call => if (isOptionInit(c, expr)) try sourceLocals2(c, expr.cast(.call).args[0], out, branches),
        .init_case => try sourceLocals2(c, expr.cast(.init_case).child, out, branches),
        .lift => try sourceLocals2(c, expr.cast(.lift).child, out, branches),
        .trait => if (expr.type.kind() == .borrow_trait) try sourceLocals2(c, expr.cast(.trait).ref, out, branches),
        else => {},
    }
}

const BorrowedPlace = struct {
    place: *ir.Expr,
    ex: bool,
    node: *ast.Node,
    /// For `holdSliceBuffers`: `place` is in the elements of a managed slice.
    slice: bool = false,
    /// With `slice`: `place` is a managed slice itself, whose elements the result of a `scope` call can borrow
    /// (`pick(xs)`).
    elems: bool = false,
    /// `place` is in the initializer of a hidden local that the statement declared (`g.xs` of `&g.xs.span()[0]`, whose
    /// span is in a `_temp`). The initializer cannot be changed to read a hidden local that comes later (`anchorOf2`).
    declared: bool = false,
    /// The branches that ran when the place was borrowed (`BranchCond`).
    cond: BranchCond = .{},
    /// With `elems`: the place is the list that a branch value is or spans itself (`BranchLocal.lists`), not one whose
    /// elements a `scope` call lends.
    own_list: bool = false,
    /// The hidden local of the branch expression that gave the place (`collectBranchPlaces`).
    branch_res: ?*ir.Expr = null,
    /// With `elems`: the `scope` call that is lent the list (`collectArgSlices` under `collectSlicePlaces`).
    lent_to: ?*ir.Expr = null,
    /// With `slice`: `place` is in a case element of a vector that no managed slice holds (`vectorElemPlace`, N-366).
    vec: bool = false,
    /// For `markArg`: the part of a vector to mark, found before the argument was moved into a hidden local.
    vec_at: ?*ir.Expr = null,
};

/// Adds to `out` the places that the value `expr` borrows: `&p`, the receiver of a `scope` call, and those in a struct
/// literal or an option that holds them.
fn collectPlaces(c: *cy.Chunk, expr: *ir.Expr, out: *std.ArrayListUnmanaged(BorrowedPlace)) !void {
    switch (expr.code) {
        .address_of => {
            if (try traitCallUnder(c, expr.cast(.address_of).expr)) |rec| return collectUnheld(c, rec);
            // For an element of the span that a `scope` call returned (`&hh.items()[0]`), add what the call borrows.
            if (tempCallUnder(c, expr.cast(.address_of).expr)) |call| try collectPlaces(c, call, out);
            const ex = expr.type.kind() == .ex_borrow;
            try out.append(c.alloc, .{ .place = expr.cast(.address_of).expr, .ex = ex, .node = expr.node });
        },
        .call, .call_trait => {
            if (expr.code == .call) {
                // For a conversion to an option (`?&str(&hh.items()[0])`, `?W(W{p: hh.fst()})`), add what the value
                // borrows.
                const call = expr.cast(.call);
                if (call.numArgs == 1 and call.args[0].code == .init and call.args[0].type.kind() == .option and
                    builtinFunc(c, call.func, "@init"))
                {
                    return collectPlaces(c, call.args[0], out);
                }
            }
            if (try scopeReceiver(c, expr)) |rec| {
                if (rec.unheld) return collectUnheld(c, rec);
                if (rec.place) |place| {
                    // For a receiver read out of another `scope` call (`hh.elems()[0].tags.span()`), add what that call
                    // borrows.
                    if (tempCallUnder(c, place)) |call| try collectPlaces(c, call, out);
                    try out.append(c.alloc, .{ .place = place, .ex = rec.ex, .node = rec.node });
                }
                if (rec.target) |target| try out.append(c.alloc, .{ .place = target, .ex = rec.ex, .node = rec.node });
            }
        },
        .init => {
            const init = expr.cast(.init);
            for (init.args[0..init.nargs]) |arg| try collectPlaces(c, arg, out);
        },
        .init_case => try collectPlaces(c, expr.cast(.init_case).child, out),
        .lift => try collectPlaces(c, expr.cast(.lift).child, out),
        // A borrow read out of what a `scope` call returned (`s := d.res()!`, `k := rw(d).p`, N-161, N-167).
        .field, .deref, .unwrap_nz, .case, .local => if (expr.type.info.borrow_only) {
            if (tempCallUnder(c, expr)) |call| try collectPlaces(c, call, out);
        },
        .trait => if (expr.type.kind() == .borrow_trait) try collectPlaces(c, expr.cast(.trait).ref, out),
        .bitcast => {
            // A reference converted to a borrow of its target (`var r &M = m`, `W{p: m}` for `p &M`, N-17).
            const inner = expr.cast(.bitcast).expr;
            if (inner.type.isRefPointer() and isBorrowType(expr.type) and plainPath(c, inner)) {
                const place = try c.ir.newExpr(.deref, inner.type.cast(.pointer).child_t, expr.node, .{ .expr = inner });
                try out.append(c.alloc, .{ .place = place, .ex = false, .node = expr.node });
            }
        },
        else => {},
    }
}

/// `collectPlaces` for a borrow of an object that has no place (`ScopeReceiver.unheld`). A local cannot keep such a
/// borrow. For a `return` (`holdReturn`) the object is marked to the end of the statement, by the call of the trait
/// method or here.
fn collectUnheld(c: *cy.Chunk, rec: ScopeReceiver) !void {
    switch (c.alias_return) {
        .none => return reportUnheldRef(c, rec),
        .plain => {},
        .releases => {
            const method = rec.trait and !rec.trait_arg;
            if (method) c.alias_return_trait = true;
            const ref = rec.dyn orelse return reportUnheldRef(c, rec);
            if (!plainPath(c, ref) or readsGoneLocal(c, ref, 0)) {
                // The mark of the call lasts to the end of the `return`, except in a branch (`if (c) d.at(1) else ...`).
                if (method) return;
                return reportUnheldRef(c, rec);
            }
            _ = try markDyn(c, ref, rec.node, null);
        },
    }
}

/// A copy of the anchor that `findAnchor` gave (`clonePlace2`). For a list behind a reference, `findAnchor` gave the
/// index call (`@index_addr(p, 0)` of `p[0]`, `p ^[]E`), and the copy is the target of the reference (`p.*`).
fn cloneAnchor(c: *cy.Chunk, anchor: *ir.Expr) !*ir.Expr {
    if (anchor.code != .call) return clonePlace2(c, anchor, true);
    const ptr = try clonePlace2(c, anchor.cast(.call).args[0], true);
    return c.ir.newExpr(.deref, ptr.type.cast(.pointer).child_t, ptr.node, .{ .expr = ptr });
}

/// `anchorOf` without holding the pointer: the anchor of `place`, or null.
fn findAnchor(place: *ir.Expr) ?*ir.Expr {
    var cur = place;
    var anchor = place;
    // A borrow of a global stays valid when the global changes. A borrow of the payload of a global option
    // (`r := &G.?`) does not, because `G = none` leaves it pointing at `none`.
    var through_nz = false;
    while (true) {
        switch (cur.code) {
            .global, .captured => return if (through_nz) anchor else null,
            .local => return null,
            .field => {
                const field = cur.cast(.field);
                switch (field.rec.type.kind()) {
                    .pointer => return anchor,
                    .borrow, .ex_borrow, .borrow_trait => return null,
                    else => cur = field.rec,
                }
            },
            .deref => {
                const inner = cur.cast(.deref).expr;
                if (inner.code == .call) {
                    const call = inner.cast(.call);
                    if (call.numArgs == 0) return null;
                    const rec = call.args[0];
                    // For a list behind a reference (`p[0]` of `p ^[]E`, `anchorOf`), the anchor is the index call. A
                    // mark reads the target of the reference from it (`cloneAnchor`).
                    if (rec.code != .address_of) return if (rec.type.isRefPointer()) inner else null;
                    cur = rec.cast(.address_of).expr;
                    anchor = cur;
                    continue;
                }
                // The payload of a case (`arr[0].!s`) is in the place of the choice, which can change its case like
                // an option (N-368).
                if (inner.code == .unwrap_addr) {
                    const choice = inner.cast(.unwrap_addr).choice;
                    if (choice.code != .address_of) return anchor;
                    const at = choice.cast(.address_of).expr;
                    if (anchor == cur) anchor = at;
                    cur = at;
                    through_nz = true;
                    continue;
                }
                if (inner.type.kind() == .pointer) return anchor;
                return null;
            },
            .unwrap_nz => {
                const option = cur.cast(.unwrap_nz).option;
                if (anchor == cur) anchor = option;
                cur = option;
                through_nz = true;
            },
            else => return null,
        }
    }
}

/// Ends the marks of the current block whose owner no local borrows any more. Called after each statement of a block,
/// together with the non-lexical end of the borrows (`sema_stmt.endBorrowsAfter`).
pub fn endFreeHolds(c: *cy.Chunk, node: *ast.Node) !void {
    if (c.alias_holds.items.len == 0) return;
    const block_start = c.block().varStart;
    var i: usize = 0;
    while (i < c.alias_holds.items.len) {
        const h = c.alias_holds.items[i];
        const live = if (h.owner == cy.NullId) holdersLive(c, h.first) else ownerBorrowed(c, h.owner);
        if (h.first < block_start or h.end > c.varStack.items.len or live) {
            i += 1;
            continue;
        }
        var id = h.end;
        while (id > h.first) {
            id -= 1;
            const local = &c.varStack.items[id];
            if (local.type != .local) continue;
            try sema_local.semaDestructLocal(c, local, node);
            local.type = .dead;
        }
        removeHold(c, i);
    }
}

fn removeHold(c: *cy.Chunk, i: usize) void {
    const first = c.alias_holds.items[i].first;
    _ = c.alias_holds.orderedRemove(i);
    var k: usize = 0;
    while (k < c.alias_holders.items.len) {
        if (c.alias_holders.items[k].first == first) {
            _ = c.alias_holders.swapRemove(k);
        } else k += 1;
    }
}

/// Whether a hold without an owner (a borrow through a captured reference) is still needed. This is so while a local
/// that holds its borrow (`Chunk.alias_holders`) is alive and the borrow of that local did not end
/// (`Local.borrow_ended`). A hold without a holder lasts to the end of its block.
fn holdersLive(c: *cy.Chunk, first: sema.LocalId) bool {
    var any = false;
    for (c.alias_holders.items) |h| {
        if (h.first != first) continue;
        any = true;
        if (h.holder >= c.varStack.items.len) continue;
        const local = c.varStack.items[h.holder];
        if (local.type == .local and !local.borrow_ended) return true;
    }
    return !any;
}

/// Whether the local `id` keeps a borrow that a runtime mark checks while the local lives (`Chunk.alias_holders`).
pub fn holdsMark(c: *cy.Chunk, id: sema.LocalId) bool {
    for (c.alias_holders.items) |h| {
        if (h.holder == id) return true;
    }
    return false;
}

/// Whether a local still borrows `owner`, as the borrow checker counts it.
fn ownerBorrowed(c: *cy.Chunk, owner: sema.LocalId) bool {
    if (owner >= c.varStack.items.len) return false;
    const local = c.varStack.items[owner];
    if (local.active_borrows > 0 or local.active_ex_borrows > 0) return true;
    for (c.borrow_loans.items) |loan| {
        if (loan.owner == owner) return true;
    }
    return false;
}

/// The hidden `_hold` local `slot` of the local `target`, which a later block of statements can give a borrow into the
/// elements of a managed slice (`var best ?&str = none`, then `if c: best = &xs[0][0]`). A mark of such a borrow cannot
/// be a local of the inner block, which ends before `target` does. So the marks are pushed as one group, whose last id
/// and size `slot` keeps (`core.zig` `borrowEnd`). The group ends with `slot`: when no local borrows the owner any more
/// (`endFreeHolds`), or when the block of `target` ends. The next borrow that a block gives `target` ends the group
/// before (N-56).
pub const HoldSlot = struct {
    target: sema.LocalId,
    slot: sema.LocalId,
};

/// Asks for the `_hold` local of `target` (`HoldSlot`) when its type can hold a borrow and a later statement with a
/// block can name it. It is declared when the statement ends, after the marks and the temporaries of the statement.
pub fn requestHoldSlot(c: *cy.Chunk, target: sema.LocalId) !void {
    const local = c.varStack.items[target];
    if (local.type != .local) return;
    if (!isBorrowType(local.decl_t) and !local.decl_t.info.borrow_only) return;
    const ctx = c.stmt_ctx;
    if (ctx.block != c.semaBlocks.items.len - 1 or ctx.idx >= ctx.stmts.len) return;
    if (!cy.sema_stmt.laterBlockNames(c, ctx.stmts, ctx.idx, local.name(), isBorrowType(local.decl_t))) return;
    try c.alias_slot_requests.append(c.alloc, target);
}

/// `requestHoldSlot` for the locals that a block has before its statements: the parameters of a function and the
/// captures of `if opt |p|`, `switch` and loops. Their `_hold` locals are declared before the first statement.
pub fn addBlockHoldSlots(c: *cy.Chunk, stmts: []const *ast.Node) !void {
    if (c.semaBlocks.items.len == 0 or c.semaProcs.items.len == 0) return;
    const start = c.semaBlocks.items[c.semaBlocks.items.len - 1].varStart;
    const end = c.varStack.items.len;
    var id: usize = start;
    while (id < end) : (id += 1) {
        const local = c.varStack.items[id];
        if (local.type != .local) continue;
        if (!isBorrowType(local.decl_t) and !local.decl_t.info.borrow_only) continue;
        if (!cy.sema_stmt.blockNamesFrom(c, stmts, 0, local.name(), isBorrowType(local.decl_t))) continue;
        const slot = try declareMarkSlot(c, stmts[0]);
        try c.alias_hold_slots.append(c.alloc, .{ .target = @intCast(id), .slot = slot });
    }
}

fn addHoldSlots(c: *cy.Chunk) !void {
    for (c.alias_slot_requests.items) |target| try addHoldSlot(c, target);
    c.alias_slot_requests.clearRetainingCapacity();
}

fn addHoldSlot(c: *cy.Chunk, target: sema.LocalId) !void {
    if (target >= c.varStack.items.len or c.varStack.items[target].type != .local) return;
    const node = c.varStack.items[target].inner.local.declIrStart.node;
    const slot = try declareMarkSlot(c, node);
    try c.alias_hold_slots.append(c.alloc, .{ .target = target, .slot = slot });
}

/// Declares a `_hold` local with no marks yet (id 0).
fn declareMarkSlot(c: *cy.Chunk, node: *ast.Node) !sema.LocalId {
    const mark_t = c.sema.borrow_mark_fn.sig.ret;
    const args = try c.ir.allocArray(*ir.Expr, 1);
    args[0] = (try sema_lit.semaConst(c, 0, c.sema.i64_t, node)).ir;
    const init = try c.ir.newExpr(.init, mark_t, node, .{ .nargs = 1, .args = args.ptr });
    const slot = try sema_local.declareHiddenLocal(c, "_hold", mark_t, sema.ExprResult.init(init, mark_t), node);
    return slot.id;
}

/// Adds to `out` the `_hold` locals of the locals that `init` copies (`other := best`). A later assignment to `best` ends
/// its group, so the copy gets copies of the marks.
fn copiedSlotMarks(c: *cy.Chunk, target: sema.LocalId, init: *ir.Expr, out: *std.ArrayListUnmanaged(sema.LocalId)) !void {
    if (c.alias_hold_slots.items.len == 0) return;
    var srcs: std.ArrayListUnmanaged(sema.LocalId) = .empty;
    defer srcs.deinit(c.alloc);
    try sourceLocals(c, init, &srcs);
    for (srcs.items) |src| {
        if (src == target) continue;
        for (c.alias_hold_slots.items) |e| {
            if (e.target == src and c.varStack.items[e.slot].type == .local) try out.append(c.alloc, e.slot);
        }
    }
}

/// The `_hold` local of `target` when `target` belongs to an outer block, or null.
fn holdSlotOf(c: *cy.Chunk, target: sema.LocalId) ?sema.LocalId {
    if (blockOf(c, target) == c.semaBlocks.items.len - 1) return null;
    var i = c.alias_hold_slots.items.len;
    while (i > 0) {
        i -= 1;
        const e = c.alias_hold_slots.items[i];
        if (e.target == target) return e.slot;
    }
    return null;
}

/// Pushes the marks of `ranges`, and copies of the marks in the locals `dups`, as the group of the `_hold` local `slot`
/// (`HoldSlot`), after ending its group before.
fn pushHoldGroup(c: *cy.Chunk, slot: sema.LocalId, owner: sema.LocalId, target: sema.LocalId, ranges: []const SlotRange, dups: []const sema.LocalId, node: *ast.Node) !void {
    if (ranges.len == 0 and dups.len == 0) return;
    const mark_t = c.sema.borrow_mark_fn.sig.ret;
    const ir_id = c.varStack.items[slot].inner.local.id;
    if (c.varStack.items[slot].type == .local) {
        const pop_args = try c.ir.allocArray(*ir.Expr, 1);
        pop_args[0] = try markIdOf(c, ir_id, node);
        const pop = try sema_call.sema_call_ir(c, c.sema.borrow_pop_fn, pop_args, node);
        _ = try c.ir.pushStmt(.discard, node, .{ .expr = pop.ir });
    }
    // The group starts at the next id. Its marks follow each other.
    const next = try sema_call.sema_call_ir(c, c.sema.borrow_next_fn, &.{}, node);
    _ = try c.ir.pushStmt(.set_field, node, .{ .field = try markIdOf(c, ir_id, node), .right = next.ir });
    for (ranges) |r| {
        const args = try c.ir.allocArray(*ir.Expr, 7);
        args[0] = r.range[0];
        args[1] = r.range[1];
        args[2] = (if (r.ex) try sema_lit.semaTrue(c, r.node) else try sema_lit.semaFalse(c, r.node)).ir;
        args[3] = (try sema_lit.semaTrue(c, r.node)).ir;
        args[4] = (try sema_lit.semaString(c, placeText(c, r.node), r.node)).ir;
        args[5] = (try sema_lit.semaFalse(c, r.node)).ir;
        args[6] = (try sema_lit.semaFalse(c, r.node)).ir;
        const push = try sema_call.sema_call_ir(c, c.sema.borrow_push_fn, args, r.node);
        _ = try c.ir.pushStmt(.discard, r.node, .{ .expr = push.ir });
    }
    for (dups) |dup| {
        const args = try c.ir.allocArray(*ir.Expr, 1);
        args[0] = try markIdOf(c, c.varStack.items[dup].inner.local.id, node);
        const call = try sema_call.sema_call_ir(c, c.sema.borrow_dup_fn, args, node);
        _ = try c.ir.pushStmt(.discard, node, .{ .expr = call.ir });
    }
    const group_args = try c.ir.allocArray(*ir.Expr, 1);
    group_args[0] = try markIdOf(c, ir_id, node);
    const group = try sema_call.sema_call_ir(c, c.sema.borrow_group_fn, group_args, node);
    _ = try c.ir.pushStmt(.set_field, node, .{ .field = try markIdOf(c, ir_id, node), .right = group.ir });
    _ = mark_t;
    // The group ends with the borrow, as the marks of a local of this block do. A group that ended can start again.
    c.varStack.items[slot].type = .local;
    try c.alias_holds.append(c.alloc, .{ .owner = owner, .first = slot, .end = slot + 1 });
    try c.alias_slice_marks.append(c.alloc, .{ .holder = target, .first = slot, .end = slot + 1 });
}

/// The `id` field of the mark local with the IR id `ir_id`.
fn markIdOf(c: *cy.Chunk, ir_id: u8, node: *ast.Node) !*ir.Expr {
    const mark_t = c.sema.borrow_mark_fn.sig.ret;
    const local = try c.ir.newExpr(.local, mark_t, node, .{ .id = ir_id });
    return c.ir.newExpr(.field, c.sema.i64_t, node, .{ .rec = local, .idx = 0 });
}

/// The mark locals `first` to `end` of the borrows into the elements of managed slices that the local `holder` keeps.
/// A local of an outer block that copies the borrow (`best = r`, `best = x` of `for xs |&x|`) gets copies of them in its
/// `_hold` local, since these end with the block of `holder` (N-56).
pub const SliceMarks = struct {
    holder: sema.LocalId,
    first: sema.LocalId,
    end: sema.LocalId,
};

/// Records the marks that a loop made for the capture `holder` (`SliceMarks`).
pub fn noteSliceMarks(c: *cy.Chunk, holder: sema.LocalId, first: sema.LocalId, end: sema.LocalId) !void {
    if (end > first) try c.alias_slice_marks.append(c.alloc, .{ .holder = holder, .first = first, .end = end });
}

/// Adds to `out` the mark locals of the borrows that `init` copies from locals of blocks inside the block of `target`
/// (`SliceMarks`).
fn copiedSliceMarks(c: *cy.Chunk, target: sema.LocalId, init: *ir.Expr, out: *std.ArrayListUnmanaged(sema.LocalId)) !void {
    if (c.alias_slice_marks.items.len == 0) return;
    var srcs: std.ArrayListUnmanaged(sema.LocalId) = .empty;
    defer srcs.deinit(c.alloc);
    try sourceLocals(c, init, &srcs);
    const target_block = blockOf(c, target);
    const mark_t = c.sema.borrow_mark_fn.sig.ret;
    for (srcs.items) |src| {
        if (src == target) continue;
        for (c.alias_slice_marks.items) |e| {
            if (e.holder != src or blockOf(c, e.first) <= target_block) continue;
            var id = e.first;
            while (id < e.end) : (id += 1) {
                const local = c.varStack.items[id];
                if (local.type == .local and local.decl_t == mark_t) try out.append(c.alloc, id);
            }
        }
    }
}

/// A range of memory that a `_hold` local marks (`pushHoldGroup`).
const SlotRange = struct {
    range: [2]*ir.Expr,
    ex: bool,
    node: *ast.Node,
};

/// Drops the marks whose hidden locals were popped (`sema_local.popLocals2`), and the holders that were popped.
pub fn dropHolds(c: *cy.Chunk, var_start: usize) void {
    var k: usize = 0;
    while (k < c.alias_hold_slots.items.len) {
        if (c.alias_hold_slots.items[k].slot >= var_start) {
            _ = c.alias_hold_slots.swapRemove(k);
        } else k += 1;
    }
    k = 0;
    while (k < c.alias_slice_marks.items.len) {
        const e = c.alias_slice_marks.items[k];
        if (e.end > var_start or e.holder >= var_start) {
            _ = c.alias_slice_marks.swapRemove(k);
        } else k += 1;
    }
    var i: usize = 0;
    while (i < c.alias_holds.items.len) {
        if (c.alias_holds.items[i].end > var_start) {
            removeHold(c, i);
        } else i += 1;
    }
    i = 0;
    while (i < c.alias_holders.items.len) {
        if (c.alias_holders.items[i].holder >= var_start) {
            _ = c.alias_holders.swapRemove(i);
        } else i += 1;
    }
}

/// Whether the iterable of a `for` loop of a `scope` function (`&hr.next.?.xs`, or a reference `l ^[]str`) is a place
/// behind a reference that the caller does not check. The capture of such a loop cannot be returned
/// (`noteDeepCapture`).
pub fn deepIterable(c: *cy.Chunk, iterable: *ir.Expr) bool {
    const param = scopeParam(c) orelse return false;
    return deepRef(c, iterable, param, true, 0) != null;
}

/// Marks the capture `id` of a loop over a `deepIterable` as a local that a `scope` function cannot return
/// (`Local.borrow_deep`).
pub fn noteDeepCapture(c: *cy.Chunk, id: sema.LocalId) void {
    c.varStack.items[id].borrow_deep = true;
}

/// Whether the local `id` holds a borrow through a reference other than the `scope` parameter (`Local.borrow_deep`).
fn isDeepLocal(c: *cy.Chunk, id: sema.LocalId) bool {
    return c.varStack.items[id].borrow_deep;
}

/// The index of the block that declared the local `id`.
fn blockOf(c: *cy.Chunk, id: sema.LocalId) usize {
    var b = c.semaBlocks.items.len;
    while (b > 0) {
        b -= 1;
        if (c.semaBlocks.items[b].varStart <= id) return b;
    }
    return 0;
}

/// Records the local that keeps the borrow `p` as a holder of the marks of the borrow. These are the marks that the
/// statement made for it (`made`), and those of the local that it copies the borrow from (`out = r`, `r = w.p`).
/// Reports an error when a local of an outer block would keep a borrow whose mark lives in this block, which ends first
/// (`if c: r = &a.*[1]`).
fn checkHoldOutlives(c: *cy.Chunk, p: AliasPending, made: []const sema.LocalId) !void {
    if (p.fiber) return;
    // A value read through a borrow (`last = r.*`) holds no borrow.
    if (!isBorrowType(p.init.type) and !p.init.type.info.borrow_only and
        (p.init.type.kind() != .pointer or p.init.type.isRefPointer())) return;
    const target_block = blockOf(c, p.target);
    var firsts: std.ArrayListUnmanaged(AliasHolder) = .empty;
    defer firsts.deinit(c.alloc);
    for (made) |first| try firsts.append(c.alloc, .{ .holder = p.target, .first = first });
    var srcs: std.ArrayListUnmanaged(sema.LocalId) = .empty;
    defer srcs.deinit(c.alloc);
    try sourceLocals(c, p.init, &srcs);
    for (srcs.items) |src| {
        if (src == p.target) continue;
        for (c.alias_holders.items) |h| {
            if (h.holder == src) try firsts.append(c.alloc, .{ .holder = p.target, .first = h.first, .loop = h.loop });
        }
    }
    for (firsts.items) |h| {
        if (blockOf(c, h.first) > target_block) {
            const name = c.varStack.items[p.target].name();
            if (h.loop) {
                return c.reportErrorFmt("`{}` would keep a borrow of a loop capture after the loop ends, but the place behind a reference is checked only while the loop runs. Borrow the place before the loop and iterate that (`l := &p.*`, then `for l |&x|:`), or keep a copy of the value.", &.{v(name)}, p.init.node);
            }
            return c.reportErrorFmt("`{}` would keep a borrow of a place behind a reference after this block ends, but the place is checked only while the block runs. Declare a new local in this block for the borrow, or keep a reference (`^T`) instead of a borrow.", &.{v(name)}, p.init.node);
        }
        try c.alias_holders.append(c.alloc, h);
    }
}

/// Checks before an assignment to `place` that no call or loop up the stack borrows it. A value that owns memory is
/// checked, because the assignment frees what the value held. A value that holds a case in place is checked too, because
/// another case (`none`) takes away the payload that a borrow can point to (`Type.isBorrowMarked`). Any other value is
/// not checked.
pub fn checkWrite(c: *cy.Chunk, place: *ir.Expr, node: *ast.Node) !void {
    return checkWriteOwn(c, place, node, c.alias_created.items.len, true);
}

/// `checkWrite` for a write that comes after the first `created` borrows of the statement (`Chunk.alias_created`). The
/// write counts as a later change only for those. The borrows after them are the arguments of a call that takes its
/// receiver out (`sema_move.finishGlobalTake`), which uses them while it runs.
pub fn checkWriteAfter(c: *cy.Chunk, place: *ir.Expr, node: *ast.Node, created: usize) !void {
    return checkWriteOwn(c, place, node, created, false);
}

/// `checkWriteAfter` that passes the marks that the statement itself holds for its `scope` calls (`OwnMarks`). `all`:
/// the write is the last step of an assignment.
fn checkWriteOwn(c: *cy.Chunk, place: *ir.Expr, node: *ast.Node, created: usize, all: bool) !void {
    if (!place.type.isBorrowMarked()) return;
    var own = try OwnMarks.begin(c, place, all);
    try own.run(c, checkWriteAfter2, .{ place, node, created });
}

fn checkWriteAfter2(c: *cy.Chunk, place: *ir.Expr, node: *ast.Node, created: usize) !void {
    // A zero union option (`?fn() -> int`) can be borrowed past its unwrap (`&m.cb.?`). Assigning `none` would leave
    // the borrow pointing at nothing. A write of another case would leave a borrow into the payload (`switch xs[0]: case .f |&x|`) at a payload of
    // another type (N-229).
    if (!place.type.isBorrowMarked()) return;
    try checkSliceElemWrite(c, place, null, node);
    // A builtin module writes the elements of a buffer through a raw pointer (`buf[i] = buf[j]` of `reverse`, the
    // `self.ptr[idx] = val` of `Slice.@set_index`). A mark of the buffer (`holdSliceBuffers`) would see that as a
    // change of a borrowed element, so it is not checked. The program's own write was checked where the program wrote
    // it. The body of a template instance is analyzed in another chunk, so the source of the node tells whether the
    // write is builtin.
    if (c.compiler.chunks.items[node.src()].is_builtin and rawPointerPlace(place)) return;
    const anchor = (try anchorOf(c, place, .initTemp(), node)) orelse return;
    markCreatedLaterTo(c, created);
    if (c.ir.seq_pending > 0) try cy.sema_move.seqFlush(c);
    const range = try rangeArgs(c, anchor, node);
    const what = try sema_lit.semaString(c, try writeText(c, place.type, node), node);
    const args = try c.ir.allocArray(*ir.Expr, 3);
    args[0] = range[0];
    args[1] = range[1];
    args[2] = what.ir;
    try pushCheck(c, args, node);
}

/// Whether `place` is reached through a raw pointer (`Ptr[T]`, `*T`), not a reference or a borrow.
fn rawPointerPlace(place: *ir.Expr) bool {
    var cur = place;
    while (true) {
        switch (cur.code) {
            .field => cur = cur.cast(.field).rec,
            .deref => {
                const inner = cur.cast(.deref).expr;
                return inner.type.kind() == .pointer and !inner.type.isRefPointer();
            },
            else => return false,
        }
    }
}

/// Whether `t` is a `[]T` of managed elements. Copies of a slice share its element buffer (`project_slice_append_aliasing.md`
/// decision 4), and writing an element frees what a borrow into the old element points to. An element that holds a case
/// in place counts too: writing another case leaves a borrow into the payload at a payload of another type (N-229,
/// `Type.isBorrowMarked`). Any other element is written in place.
fn isManagedSlice(c: *cy.Chunk, t: *cy.Type) bool {
    if (!t.isInstanceOf(c.sema.slice_tmpl)) return false;
    return t.sym().instance.?.params[0].asPtr(*cy.Type).isBorrowMarked();
}

/// A local keeps a borrow into an element of a span that its statement made (`t := &cs[0..][0]`). The span ends with the
/// statement, so the borrow cannot be marked through it (N-230).
fn reportTempSpan(c: *cy.Chunk, node: *ast.Node) anyerror {
    return c.reportErrorFmt("`{}` keeps a borrow into an element of a span that the statement makes, so the element cannot be checked after it. Declare the span as a local first (`ds := cs[0..]`).", &.{v(placeText(c, node))}, node);
}

/// Whether the place is in the elements of a managed slice or a span whose borrows are marked (`elemOfPlace`). A write
/// there is checked against the marks at runtime.
pub fn inMarkedBuffer(c: *cy.Chunk, place: *ir.Expr) !bool {
    return (try elemOfPlace(c, place)) != null;
}

/// Whether `expr` is a span of the elements of the slice or span `place` that builtin slicing made from it
/// (`xs.span()`, `cs[1..]`, `xs` given as `[&]T`), with no element or field on the way. A span inside an element
/// (`xs[0].kids.span()`) or one that a function of the program returned is not, whatever its type.
fn spanOfElems(c: *cy.Chunk, expr: *ir.Expr, place: *ir.Expr) bool {
    if (!expr.type.isInstanceOf(c.sema.span_tmpl) and !expr.type.isInstanceOf(c.sema.const_span_tmpl)) return false;
    const want = plainRef(place);
    var cur = expr;
    // The loop ends: each step goes into a part of the expression.
    while (true) {
        cur = plainRef(copiedFrom(c, cur));
        if (samePath(cur, want)) return true;
        switch (cur.code) {
            .address_of => cur = cur.cast(.address_of).expr,
            .call => {
                const call = cur.cast(.call);
                if (call.numArgs == 0 or builtinIndex(c, call.func)) return false;
                const decl = call.func.decl orelse return false;
                if (!c.compiler.chunks.items[decl.src()].is_builtin) return false;
                const t = cur.type;
                if (!t.isInstanceOf(c.sema.span_tmpl) and !t.isInstanceOf(c.sema.const_span_tmpl) and !isManagedSlice(c, t)) return false;
                cur = call.args[0];
            },
            .local => cur = tempSrc(c, cur) orelse return false,
            else => return false,
        }
    }
}

/// `place` without a borrow taken and read back (`(&xs).*`).
fn plainRef(place: *ir.Expr) *ir.Expr {
    var cur = place;
    while (cur.code == .deref and cur.cast(.deref).expr.code == .address_of) cur = cur.cast(.deref).expr.cast(.address_of).expr;
    return cur;
}

/// A span that a builtin slicing of another span made (`cs[0..]`, also read out of a hidden local of the statement).
/// No path reaches its elements again, unlike a span that a `scope` call returned (`rs(d).p`, `hh.items()`), whose
/// receiver is marked.
fn spanOfSpan(c: *cy.Chunk, slice: *ir.Expr) bool {
    var cur = slice;
    if (cur.code == .local) cur = tempSrc(c, cur) orelse return false;
    if (cur.code != .call or !isMarkedSpan(c, cur.type)) return false;
    const call = cur.cast(.call);
    return call.numArgs > 0 and isMarkedSpan(c, call.args[0].type);
}

/// Whether `t` is a span (`[&]T`, `[&const]T`) of elements that `isManagedSlice` would mark. A span lends the elements of
/// a slice to a call (`f(xs)` for `cs [&]C`), and a copy of the slice can replace them while a borrow into one is alive
/// (`switch cs[0]: case .s |&x|`, N-230). A borrow into an element of the span is marked like one of the slice
/// (`elemOfPlace`), and so is the caller's slice not: the caller does nothing for the call
/// (`project_case_payload_borrows.md`).
fn isMarkedSpan(c: *cy.Chunk, t: *cy.Type) bool {
    if (!t.isInstanceOf(c.sema.span_tmpl) and !t.isInstanceOf(c.sema.const_span_tmpl)) return false;
    return t.sym().instance.?.params[0].asPtr(*cy.Type).isBorrowMarked();
}

/// The nearest `[]T` of managed elements whose buffer holds `place` (`xs[0]` of `xs[0][0]`, `h.xs` of
/// `h.xs[0].tags`, `es.*` of `es[0]` for `es &[]E`), or null when `place` is in no such buffer.
fn sliceOfPlace(c: *cy.Chunk, place: *ir.Expr) !?*ir.Expr {
    const elem = (try elemOfPlace(c, place)) orelse return null;
    return elem.slice;
}

/// The nearest managed slice whose buffer holds `place` (`sliceOfPlace`), and the index of the element there.
fn elemOfPlace(c: *cy.Chunk, place: *ir.Expr) !?struct { slice: *ir.Expr, index: ?*ir.Expr } {
    var cur = place;
    while (true) {
        switch (cur.code) {
            .field => cur = cur.cast(.field).rec,
            .unwrap_nz => cur = cur.cast(.unwrap_nz).option,
            // The payload of an option (`xs[0].o.?.s`) is in the option.
            .unwrap_addr => cur = cur.cast(.unwrap_addr).choice,
            .address_of => cur = cur.cast(.address_of).expr,
            .deref => {
                const inner = cur.cast(.deref).expr;
                if (inner.code != .call) {
                    cur = inner;
                    continue;
                }
                const call = inner.cast(.call);
                const slice = (try sliceOfElem(c, call)) orelse return null;
                if (isManagedSlice(c, slice.type) or isMarkedSpan(c, slice.type)) return .{ .slice = slice, .index = if (call.numArgs == 2) call.args[1] else null };
                cur = slice;
            },
            else => return null,
        }
    }
}

/// Whether the path from `place` up to the element of the managed slice that holds it (`elemOfPlace`) reads through a
/// reference (`^T`).
fn behindRef(c: *cy.Chunk, place: *ir.Expr) !bool {
    var cur = place;
    while (true) {
        switch (cur.code) {
            .field => {
                cur = cur.cast(.field).rec;
                if (cur.type.isRefPointer()) return true;
            },
            .unwrap_nz => cur = cur.cast(.unwrap_nz).option,
            .unwrap_addr => cur = cur.cast(.unwrap_addr).choice,
            .address_of => cur = cur.cast(.address_of).expr,
            .deref => {
                const inner = cur.cast(.deref).expr;
                if (inner.code != .call) {
                    if (inner.type.isRefPointer()) return true;
                    cur = inner;
                    continue;
                }
                const slice = (try sliceOfElem(c, inner.cast(.call))) orelse return false;
                if (isManagedSlice(c, slice.type) or isMarkedSpan(c, slice.type)) return false;
                cur = slice;
            },
            else => return false,
        }
    }
}

/// The container that the `@index_addr` call `call` takes an element of, or null.
fn sliceOfElem(c: *cy.Chunk, call: *ir.Call) !?*ir.Expr {
    if (call.numArgs == 0 or !std.mem.eql(u8, call.func.name(), "@index_addr")) return null;
    const rec = call.args[0];
    if (rec.code == .address_of) return rec.cast(.address_of).expr;
    // A slice behind a borrow or a reference that the index reads through (`es[0]` of `es &[]E`).
    if (rec.type.kind() != .borrow and rec.type.kind() != .ex_borrow and !rec.type.isRefPointer()) return null;
    const child_t = rec.type.getRefLikeChild() orelse return null;
    return try c.ir.newExpr(.deref, child_t, rec.node, .{ .expr = rec });
}

/// The address and the size of the elements that the slice `slice` sees: its `ptr`, and its `_len` times the element
/// size. `slice` is a path that can be read again (`slicePath`).
fn sliceBufferArgs(c: *cy.Chunk, slice: *ir.Expr, unsubst: bool, node: *ast.Node) ![2]*ir.Expr {
    const fields = slice.type.fields().?;
    var ptr_idx: u8 = 0;
    var len_idx: u8 = 0;
    for (fields, 0..) |f, i| {
        const name = f.sym.head.name();
        // A slice (`ptr`, `_len`) or a span (`base`, `length`, `isMarkedSpan`).
        if (std.mem.eql(u8, name, "ptr") or std.mem.eql(u8, name, "base")) ptr_idx = @intCast(i);
        if (std.mem.eql(u8, name, "_len") or std.mem.eql(u8, name, "length")) len_idx = @intCast(i);
    }
    const elem_t = slice.type.sym().instance.?.params[0].asPtr(*cy.Type);
    // A path that reads a pointer or an element below a payload keeps the check of the case: for another case it would
    // follow any bytes (`g.c.!w.q.rows`, whose write is checked before the program reads the path).
    const unchecked = uncheckedSafe(slice);
    const ptr_rec = try maybeUnchecked(c, try clonePathHere(c, slice, unsubst), unchecked);
    const ptr = try c.ir.newExpr(.field, fields[ptr_idx].type, node, .{ .rec = ptr_rec, .idx = ptr_idx });
    var addr = (try sema_expr.sema_bitcast_nocheck(c, sema.ExprResult.init2(ptr), c.sema.i64_t, node)).ir;
    const len_rec = try maybeUnchecked(c, try clonePathHere(c, slice, unsubst), unchecked);
    const len = try c.ir.newExpr(.field, fields[len_idx].type, node, .{ .rec = len_rec, .idx = len_idx });
    const elem_size = try sema_lit.semaConst(c, @max(elem_t.size(), 1), c.sema.i64_t, node);
    var size = try c.ir.newExpr(.mul, c.sema.i64_t, node, .{ .left = len, .right = elem_size.ir });
    // A slice in the payload of an option or a choice (`t.rows.?` of `rows ?[][]int`, N-174) is there only for its
    // case. For another case the range is empty, and the payload is read without the check of the case.
    if (!unchecked) return .{ addr, size };
    if (try caseFactor(c, slice, unsubst, node)) |factor| {
        addr = try c.ir.newExpr(.mul, c.sema.i64_t, node, .{ .left = addr, .right = factor });
        size = try c.ir.newExpr(.mul, c.sema.i64_t, node, .{ .left = size, .right = (try caseFactor(c, slice, unsubst, node)).? });
    }
    return .{ addr, size };
}

fn maybeUnchecked(c: *cy.Chunk, path: *ir.Expr, unchecked: bool) !*ir.Expr {
    return if (unchecked) uncheckedPath(c, path) else path;
}

/// Whether the path `slice` reads only fields and payloads after its first payload (`unwrap_addr`), as the paths of
/// `collectHeldSlices` do. Only such a path can be read without the check of the case.
fn uncheckedSafe(slice: *ir.Expr) bool {
    var risky = false;
    var cur = slice;
    while (true) {
        switch (cur.code) {
            .field => {
                cur = cur.cast(.field).rec;
                // A field read through a pointer (`q.rows` of `q ^Q`).
                if (cur.type.kind() == .pointer or isBorrowType(cur.type)) risky = true;
            },
            .address_of => cur = cur.cast(.address_of).expr,
            .deref => {
                const inner = cur.cast(.deref).expr;
                if (inner.code != .unwrap_addr) risky = true;
                cur = inner;
            },
            .unwrap_nz => {
                risky = true;
                cur = cur.cast(.unwrap_nz).option;
            },
            .call => {
                const call = cur.cast(.call);
                risky = true;
                if (call.numArgs == 0) return true;
                cur = call.args[0];
            },
            .unwrap_addr => {
                if (risky) return false;
                cur = cur.cast(.unwrap_addr).choice;
            },
            else => return true,
        }
    }
}

/// `path`, a copy made by `cloneSlicePath`, with the payloads of options and choices (`unwrap_addr`) read without the
/// check of the case. `sliceBufferArgs` multiplies the range by `caseFactor`.
fn uncheckedPath(c: *cy.Chunk, path: *ir.Expr) !*ir.Expr {
    switch (path.code) {
        .field => path.cast(.field).rec = try uncheckedPath(c, path.cast(.field).rec),
        .deref => path.cast(.deref).expr = try uncheckedPath(c, path.cast(.deref).expr),
        .address_of => path.cast(.address_of).expr = try uncheckedPath(c, path.cast(.address_of).expr),
        .unwrap_nz => path.cast(.unwrap_nz).option = try uncheckedPath(c, path.cast(.unwrap_nz).option),
        .call => {
            const call = path.cast(.call);
            if (call.numArgs > 0) @constCast(call.args)[0] = try uncheckedPath(c, call.args[0]);
        },
        .unwrap_addr => {
            // The payload is at offset 8 (`mir_bc` `unwrap_addr`).
            const choice = try uncheckedPath(c, path.cast(.unwrap_addr).choice);
            const addr = try sema_expr.sema_bitcast_nocheck(c, sema.ExprResult.init2(choice), c.sema.i64_t, path.node);
            const offset = try sema_lit.semaConst(c, 8, c.sema.i64_t, path.node);
            const sum = try c.ir.newExpr(.add, c.sema.i64_t, path.node, .{ .left = addr.ir, .right = offset.ir });
            return (try sema_expr.sema_bitcast_nocheck(c, sema.ExprResult.init2(sum), path.type, path.node)).ir;
        },
        else => {},
    }
    return path;
}

/// 1 when each option and choice on the path `slice` holds the case that the path reads, otherwise 0. Null when the
/// path reads no payload.
fn caseFactor(c: *cy.Chunk, slice: *ir.Expr, unsubst: bool, node: *ast.Node) !?*ir.Expr {
    var factor: ?*ir.Expr = null;
    var cur = slice;
    while (true) {
        switch (cur.code) {
            .field => cur = cur.cast(.field).rec,
            .deref => cur = cur.cast(.deref).expr,
            .address_of => cur = cur.cast(.address_of).expr,
            .unwrap_nz => cur = cur.cast(.unwrap_nz).option,
            .call => {
                const call = cur.cast(.call);
                if (call.numArgs == 0) break;
                cur = call.args[0];
            },
            .unwrap_addr => {
                const unwrap = cur.cast(.unwrap_addr);
                const choice = try uncheckedPath(c, try clonePathHere(c, unwrap.choice, unsubst));
                const tag_ptr = try sema_expr.sema_bitcast_nocheck(c, sema.ExprResult.init2(choice), c.sema.ptr_int_t, node);
                const tag = try c.ir.newExpr(.deref, c.sema.i64_t, node, .{ .expr = tag_ptr.ir });
                const want = try sema_lit.semaConst(c, unwrap.tag, c.sema.i64_t, node);
                const diff = try c.ir.newExpr(.sub, c.sema.i64_t, node, .{ .left = tag, .right = want.ir });
                const same = try c.ir.newExpr(.is_zero, c.sema.bool_t, node, .{ .child = diff });
                const byte = try sema_expr.sema_bitcast_nocheck(c, sema.ExprResult.init2(same), c.sema.r8_t, node);
                const one = (try sema_lit.semaZext(c, c.sema.i64_t, 8, byte, node)).ir;
                factor = if (factor) |f| try c.ir.newExpr(.mul, c.sema.i64_t, node, .{ .left = f, .right = one }) else one;
                cur = unwrap.choice;
            },
            else => break,
        }
    }
    return factor;
}


/// Whether the local that the path `expr` starts from is in `c.ir.local_writes[writes..]`: the statement assigned it.
/// Only an assignment counts, not an exclusive borrow (`firstm(&&xs)`), and a field that the path does not go through
/// (`h.n` for `h.items`) does not count either. The local that keeps the borrow counts too (`cur = &cur.kids[0]`): the
/// mark reads the path after the statement, through the new value.
fn rootWritten(c: *cy.Chunk, expr: *ir.Expr, writes: usize) bool {
    const root = placeLocalRoot(expr) orelse return false;
    if (root.code != .local) return false;
    const id = root.cast(.local).id;
    // A hidden local of the statement is set by it.
    const local = liveLocalOfIr(c, id) orelse return false;
    if (c.varStack.items[local].inner.local.hidden) return false;
    const items = c.ir.local_writes.items;
    const infos = c.ir.local_write_infos.items;
    var i = @min(writes, items.len);
    while (i < items.len) : (i += 1) {
        if (items[i] != id) continue;
        const info: ir.LocalWrite = if (i < infos.len) infos[i] else .{ .kind = .whole };
        switch (info.kind) {
            .ex_borrow => continue,
            .whole, .part => {},
        }
        const place = info.place orelse return true;
        if (writeCovers(place, expr)) return true;
    }
    return false;
}

/// The name of the local that keeps the borrow of `p`, or the text of the place when the local is hidden.
fn keeperName(c: *cy.Chunk, p: AliasPending, node: *ast.Node) []const u8 {
    const local = c.varStack.items[p.target];
    if (local.type == .local and !local.inner.local.hidden) return local.name();
    return placeText(c, node);
}

/// Whether the live local with the IR id `id` is a borrow or a pointer, or an option of one (`cur` of
/// `cur = &cur.kids[0]`).
fn isCursorLocal(c: *cy.Chunk, id: u8) bool {
    const local = liveLocalOfIr(c, id) orelse return false;
    var t = c.varStack.items[local].decl_t;
    if (t.kind() == .option) t = t.cast(.option).child_t;
    return switch (t.kind()) {
        .borrow, .ex_borrow, .pointer => true,
        else => false,
    };
}

/// A step of a path from its root (`pathSteps`).
const PathStep = struct { code: ir.ExprCode, idx: u32 = 0, index: ?*ir.Expr = null };

/// The steps of the path `expr` from its root local, without dereferences and borrows (`h.p` and `h.*.p` are the same).
/// Null when the path does not start from a local or is too long.
fn pathSteps(expr: *ir.Expr, buf: *[32]PathStep) ?[]PathStep {
    var n: usize = 0;
    var cur = expr;
    while (true) {
        switch (cur.code) {
            .local => break,
            .deref => cur = cur.cast(.deref).expr,
            .address_of => cur = cur.cast(.address_of).expr,
            .field => {
                if (n == buf.len) return null;
                buf[n] = .{ .code = .field, .idx = cur.cast(.field).idx };
                n += 1;
                cur = cur.cast(.field).rec;
            },
            .unwrap_nz => cur = cur.cast(.unwrap_nz).option,
            .unwrap_addr => cur = cur.cast(.unwrap_addr).choice,
            .case => cur = cur.cast(.case).child,
            .call => {
                const call = cur.cast(.call);
                if (call.numArgs == 0) return null;
                if (n == buf.len) return null;
                buf[n] = .{ .code = .call, .index = if (call.numArgs == 2) call.args[1] else null };
                n += 1;
                cur = call.args[0];
            },
            else => return null,
        }
    }
    std.mem.reverse(PathStep, buf[0..n]);
    return buf[0..n];
}

/// Whether a write of the place `written` can change what the path `path` reads: `written` is the path or a part on the
/// way to it (`h.p` for `h.p.*[0]`). False only when a step tells them apart: another field (`h.n`), another constant
/// index (`hs[1]` for `hs[0]`), or a part inside the end of the path.
fn writeCovers(written: *ir.Expr, path: *ir.Expr) bool {
    var wbuf: [32]PathStep = undefined;
    var pbuf: [32]PathStep = undefined;
    const ws = pathSteps(written, &wbuf) orelse return true;
    const ps = pathSteps(path, &pbuf) orelse return true;
    for (ws, 0..) |w, i| {
        // A write inside what the path ends at leaves the path alone.
        if (i >= ps.len) return false;
        const p = ps[i];
        if (w.code != p.code) return true;
        switch (w.code) {
            .field => if (w.idx != p.idx) return false,
            .call => if (w.index != null and p.index != null and isConst(w.index.?) and isConst(p.index.?) and
                !samePath(w.index.?, p.index.?)) return false,
            else => {},
        }
    }
    return true;
}

/// Whether the path `expr` starts from the local with the IR id `id`.
fn rootIsLocal(expr: *ir.Expr, id: u8) bool {
    const root = placeLocalRoot(expr) orelse return false;
    return root.code == .local and root.cast(.local).id == id;
}

/// The name of the local that the path `expr` starts from.
fn rootName(c: *cy.Chunk, expr: *ir.Expr) []const u8 {
    const root = placeLocalRoot(expr) orelse return "?";
    if (root.code != .local) return "?";
    const id = liveLocalOfIr(c, root.cast(.local).id) orelse return "?";
    return c.varStack.items[id].name();
}

/// Whether `expr` is a path that `cloneSlicePath` can copy and that reads the same place again. The path consists of
/// fields, dereferences, unwraps, elements of slices and values of maps (`@index_addr`). The index must be a constant,
/// a string literal or a local.
/// A local in `c.ir.local_writes[writes..]` is not accepted as an index. The statement assigned it or borrowed it
/// exclusively, so it can hold another index by the time the path is read again (`t, i = &xs[i][0], 1`). `writes` is
/// null for a path that is read at once.
fn slicePath(c: *cy.Chunk, expr: *ir.Expr, writes: ?usize) bool {
    var cur = expr;
    while (true) {
        switch (cur.code) {
            .local, .global, .captured => return true,
            .field => cur = cur.cast(.field).rec,
            .deref => cur = cur.cast(.deref).expr,
            .unwrap_nz => cur = cur.cast(.unwrap_nz).option,
            .unwrap_addr => cur = cur.cast(.unwrap_addr).choice,
            .address_of => cur = cur.cast(.address_of).expr,
            .call => {
                const call = cur.cast(.call);
                if (call.numArgs != 2 or !std.mem.eql(u8, call.func.name(), "@index_addr")) return false;
                const idx = call.args[1];
                switch (idx.code) {
                    .const64, .const8, .string => {},
                    .local => {
                        // A managed key that the call takes (`_seq`) is freed by the first read. A key that the
                        // caller lends (`str`) stays in its local, unless the map runs a `hash` or `==` of the
                        // program to find it (N-226).
                        if (idx.type.isManaged() and (!idx.type.lentByCaller() or cy.sema_call.mapEntryRunsScript(call.func))) return false;
                        const id = idx.cast(.local).id;
                        if (liveLocalOfIr(c, id) == null) return false;
                        if (writes) |start| {
                            for (c.ir.local_writes.items[@min(start, c.ir.local_writes.items.len)..]) |w| {
                                if (w == id) return false;
                            }
                        }
                    },
                    else => return false,
                }
                cur = call.args[0];
            },
            else => return false,
        }
    }
}

/// Whether the elements of the span `span` that a `scope` call returned are those of a list that the `scope` argument
/// lends, which the statement marks (`xs` of `xs.span()`). A span of the elements of an inner list (`a[0].span()` of
/// `a &[][]It`) is not (N-323). Like the other `scope` calls, a list of the same elements further inside the argument
/// is not told apart (N-325).
fn spanElemsMarked(c: *cy.Chunk, span: *ir.Expr) !bool {
    const call = tempCallUnder(c, span) orelse return false;
    const arg = scopeArgOf(call) orelse return false;
    var lent: std.ArrayListUnmanaged(BorrowedPlace) = .empty;
    defer lent.deinit(c.alloc);
    try collectArgSlices(c, arg, call.type, &lent);
    const elem_t = elemType(span);
    for (lent.items) |q| {
        if (!isManagedSlice(c, q.place.type) and !isMarkedSpan(c, q.place.type)) continue;
        if (elemType(q.place) == elem_t) return true;
    }
    return false;
}

/// Whether the path `expr` reads an entry of a map (`m[key]`, `h.m['a'][0]`).
fn mapEntryPath(c: *cy.Chunk, expr: *ir.Expr) bool {
    var cur = expr;
    while (true) {
        switch (cur.code) {
            .field => cur = cur.cast(.field).rec,
            .deref => cur = cur.cast(.deref).expr,
            .unwrap_nz => cur = cur.cast(.unwrap_nz).option,
            .unwrap_addr => cur = cur.cast(.unwrap_addr).choice,
            .address_of => cur = cur.cast(.address_of).expr,
            .call => {
                const call = cur.cast(.call);
                if (call.numArgs != 2) return false;
                var rec_t = call.args[0].type;
                if (rec_t.getRefLikeChild()) |child| rec_t = child;
                const base = rec_t.getBaseType();
                if (base.isInstanceOf(c.sema.map_tmpl) or base.isInstanceOf(c.sema.hash_map_tmpl)) return true;
                cur = call.args[0];
            },
            else => return false,
        }
    }
}

/// Whether the path `slice` (`slicePath`) reads an element with a managed key that the caller lends (`m[key]` of a `str`
/// local).
fn lentKeyPath(slice: *ir.Expr) bool {
    var cur = slice;
    while (true) {
        switch (cur.code) {
            .field => cur = cur.cast(.field).rec,
            .deref => cur = cur.cast(.deref).expr,
            .unwrap_nz => cur = cur.cast(.unwrap_nz).option,
            .unwrap_addr => cur = cur.cast(.unwrap_addr).choice,
            .address_of => cur = cur.cast(.address_of).expr,
            .call => {
                const call = cur.cast(.call);
                if (call.numArgs != 2) return false;
                const idx = call.args[1];
                if (idx.code == .local and idx.type.isManaged()) return true;
                cur = call.args[0];
            },
            else => return false,
        }
    }
}

/// `cloneSlicePath` for a copy that is evaluated where it is built. The calls of the copy get cancel pads for the locals
/// that are alive here (N-247): the pads that `cloneSlicePath` copies are of the calls it copies.
fn clonePathHere(c: *cy.Chunk, expr: *ir.Expr, unsubst: bool) !*ir.Expr {
    const path = try cloneSlicePath(c, expr, unsubst);
    try sema_call.semaPlacePadsBefore(c, path, c.alias_pad_consumer);
    return path;
}

/// A copy of the path `expr` (`slicePath`). With `unsubst`, a pointer that `holdPointer` moved into a hidden local of
/// the statement is read from its original place instead of from that local.
fn cloneSlicePath(c: *cy.Chunk, expr: *ir.Expr, unsubst: bool) anyerror!*ir.Expr {
    const node = expr.node;
    switch (expr.code) {
        .call => {
            const call = expr.cast(.call);
            const args = try c.ir.allocArray(*ir.Expr, 2);
            args[0] = try cloneSlicePath(c, call.args[0], unsubst);
            const idx = call.args[1];
            args[1] = switch (idx.code) {
                .const64 => try c.ir.newExpr(.const64, idx.type, idx.node, .{ .val = idx.cast(.const64).val }),
                .const32 => try c.ir.newExpr(.const32, idx.type, idx.node, .{ .val = idx.cast(.const32).val }),
                .const16 => try c.ir.newExpr(.const16, idx.type, idx.node, .{ .val = idx.cast(.const16).val }),
                .const8 => try c.ir.newExpr(.const8, idx.type, idx.node, .{ .val = idx.cast(.const8).val }),
                .string => try c.ir.newExpr(.string, idx.type, idx.node, idx.cast(.string).*),
                .call => try cloneCopiedKey(c, idx),
                else => try c.ir.newExpr(.local, idx.type, idx.node, .{ .id = idx.cast(.local).id }),
            };
            const new = try c.ir.newExpr(.call, expr.type, node, .{ .func = call.func, .numArgs = 2, .args = args.ptr });
            // The copy is another call site: a fiber that suspends in it (an `@index_addr` of the program) can be
            // cancelled there, with the pad of the call it copies (N-247). The caller builds the pads again where the
            // copy runs (`sema_call.semaPlacePads`).
            if (c.cancel_pads.get(@intFromPtr(expr))) |pad| try c.cancel_pads.put(c.alloc, @intFromPtr(new), pad);
            return new;
        },
        .field => {
            var data = expr.cast(.field).*;
            data.rec = try cloneSlicePath(c, data.rec, unsubst);
            return c.ir.newExpr(.field, expr.type, node, data);
        },
        .deref => return c.ir.newExpr(.deref, expr.type, node, .{ .expr = try cloneSlicePath(c, expr.cast(.deref).expr, unsubst) }),
        .unwrap_nz => return c.ir.newExpr(.unwrap_nz, expr.type, node, .{ .option = try cloneSlicePath(c, expr.cast(.unwrap_nz).option, unsubst) }),
        .unwrap_addr => return c.ir.newExpr(.unwrap_addr, expr.type, node, .{
            .choice = try cloneSlicePath(c, expr.cast(.unwrap_addr).choice, unsubst),
            .tag = expr.cast(.unwrap_addr).tag,
        }),
        .address_of => return c.ir.newExpr(.address_of, expr.type, node, .{ .expr = try cloneSlicePath(c, expr.cast(.address_of).expr, unsubst) }),
        else => return clonePlace2(c, expr, unsubst),
    }
}

/// Whether the locals that the path `expr` reads are alive, including those of its indexes (`livePlace`).
fn liveSlicePath(c: *cy.Chunk, expr: *ir.Expr) bool {
    var cur = expr;
    while (cur.code == .call or cur.code == .address_of or cur.code == .field or cur.code == .deref or cur.code == .unwrap_nz or
        cur.code == .unwrap_addr)
    {
        switch (cur.code) {
            .call => {
                const idx = cur.cast(.call).args[1];
                if (idx.code == .local and !livePlace(c, idx)) return false;
                cur = cur.cast(.call).args[0];
            },
            .address_of => cur = cur.cast(.address_of).expr,
            .field => cur = cur.cast(.field).rec,
            .deref => cur = cur.cast(.deref).expr,
            .unwrap_nz => cur = cur.cast(.unwrap_nz).option,
            .unwrap_addr => cur = cur.cast(.unwrap_addr).choice,
            else => unreachable,
        }
    }
    return livePlace(c, cur);
}

/// Whether the path `expr` starts at the hidden copy of a reference that a global holds (`fstp(G)` for `G ^P`,
/// `fstp(G.?)` for `G ?^P`, `fstp(G.r)` of a field, `sema_borrow.holdRefTarget`). The copy ends with the statement, so
/// the path cannot be read again after it.
fn globalRefCopyRoot(c: *cy.Chunk, expr: *ir.Expr) bool {
    var cur = expr;
    var hidden = false;
    var n: usize = 0;
    while (n < 64) : (n += 1) {
        switch (cur.code) {
            // An index of the path, or `@borrow_mark` of the pointer that a call holds (`holdPointer`).
            .call => {
                if (cur.cast(.call).numArgs == 0) return false;
                cur = cur.cast(.call).args[0];
            },
            .address_of => cur = cur.cast(.address_of).expr,
            .field => cur = cur.cast(.field).rec,
            .deref => cur = cur.cast(.deref).expr,
            .unwrap_nz => cur = cur.cast(.unwrap_nz).option,
            .unwrap_addr => cur = cur.cast(.unwrap_addr).choice,
            .bitcast => cur = cur.cast(.bitcast).expr,
            .local => {
                if (!cur.type.isRefPointer()) return false;
                const id = liveLocalOfIr(c, cur.cast(.local).id) orelse return false;
                const local = c.varStack.items[id];
                if (!local.inner.local.hidden) return false;
                hidden = true;
                cur = local.inner.local.declIrStart.cast(.declare_local).init orelse return false;
            },
            .retain => cur = cur.cast(.retain).expr,
            .global => return hidden,
            else => return false,
        }
    }
    return false;
}

/// Checks before a write that frees an element of the managed slice `slice_` (`xs[0] = v`, `xs[0].tags = {}`) that no
/// local, call or loop borrows into the elements that the slice sees. A runtime check is needed because a copy or a
/// range of the slice (`ys := xs`, `v := xs[0..1]`) shares the buffer, while the borrow checker counts borrows by name
/// (N-61).
pub fn checkSliceWrite(c: *cy.Chunk, slice_: *ir.Expr, node: *ast.Node) !void {
    return checkSliceIndexWrite(c, slice_, null, node);
}

/// The index and the value of `v[i] = x` that `holdWrittenSlice` computed before the slice (`initPreResolved`).
pub const WrittenArgs = struct {
    index: sema.ExprResult,
    value: sema.ExprResult,
};

/// Keeps the managed slice `rec` whose element an assignment writes (`id(xs)[0] = v`, `m[key][0] = v`) in a hidden
/// local of the statement, when neither it nor a slice that holds it can be read again. `checkSliceIndexWrite` can then
/// check its elements, which copies of the slice share (N-56). A value is copied into the local. A place is reached
/// through a pointer that the local holds. The place is found after the index and the value, as the write would find
/// it (`m[k][0] = grow(&&m)`), so they are computed first and returned.
/// A place reached through a shared borrow (`lookup(h).*[0] = v` of `h &H`) is left to the borrow checker, which
/// reports the write. `m[k][0] += v` reads the place in its value, which is computed before the place is held. A list
/// behind a field of a pointer or a borrow (`pick(&&h).xs[0]`) holds that pointer. A list that cannot be found again is
/// an error.
pub fn holdWrittenSlice(c: *cy.Chunk, rec: *sema.ExprResult, left: *ast.IndexExpr, right: *ast.Node, node: *ast.Node) !?WrittenArgs {
    if (!isManagedSlice(c, rec.type)) return null;
    var slice = rec.ir;
    while (!slicePath(c, slice, null)) {
        slice = (try sliceOfPlace(c, slice)) orelse break;
    } else return null;
    // The place behind a pointer or a borrow that holds the slice (`m[key]`, `pick(&&h).xs`).
    var held: ?**ir.Expr = null;
    var cur = rec.ir;
    while (true) {
        switch (cur.code) {
            .deref => {
                held = &cur.cast(.deref).expr;
                break;
            },
            .field => {
                const field = cur.cast(.field);
                if (field.rec.type.kind() == .pointer or isBorrowType(field.rec.type)) {
                    held = &field.rec;
                    break;
                }
                cur = field.rec;
            },
            .unwrap_nz => cur = cur.cast(.unwrap_nz).option,
            else => break,
        }
    }
    if (held) |slot| {
        if (slot.*.type.kind() == .pointer or isBorrowType(slot.*.type)) {
            if (sema_borrow.placeThroughShared(c, rec.ir, .target) != .none) return null;
            // The pointer is found after the keys, the index and the value (`m[k][0] + v` of `m[k][0] += v`), so code in
            // them cannot move the place. A list has one index.
            if (left.args.len != 1) {
                return c.reportErrorFmt("Cannot change an element of `{}` with more than one index.", &.{v(placeText(c, left.left))}, node);
            }
            if (c.ir.seq_pending > 0) try cy.sema_move.seqFlush(c);
            // The keys of the place (`key()` of `m[key()][0] = v`) are computed before the index and the value.
            try sema_move.holdPlaceKeys(c, rec.ir, node);
            const index = try c.semaExprCstr(left.args.ptr[0], c.sema.i64_t);
            const index_v = try sema_local.declareHiddenLocal(c, "_index", index.type, index, left.args.ptr[0]);
            c.varStack.items[index_v.id].lifetime = .initTemp();
            var value = try c.semaExprCstr(right, elemType(rec.ir));
            value = try sema_move.semaOwn(c, value, right);
            const value_v = try sema_local.declareHiddenLocal(c, "_val", value.type, value, right);
            c.varStack.items[value_v.id].lifetime = .initTemp();
            if (isBorrowType(slot.*.type)) {
                // A map gives its value as a shared borrow (`m[key]`). The write replaces the element in the value, as
                // it did through the map, so the local holds a raw pointer.
                const ptr_t = try sema.getPtrType(c, slot.*.type.getRefLikeChild().?);
                slot.* = (try sema_expr.sema_bitcast_nocheck(c, sema.ExprResult.init2(slot.*), ptr_t, node)).ir;
            }
            try holdPointer(c, slot, .initTemp(), node);
            return .{
                .index = try sema_expr.semaLocal(c, index_v.id, left.args.ptr[0]),
                .value = try sema_expr.semaLocal(c, value_v.id, right),
            };
        }
    }
    if (c.ir.seq_pending > 0) try cy.sema_move.seqFlush(c);
    if (rec.addressable) {
        return c.reportErrorFmt("Cannot change an element of `{}`: the list cannot be found again to check the change against the borrows of its copies. Keep the list in a local first (`v := ...`), then change `v[i]`.", &.{v(placeText(c, left.left))}, node);
    }
    const owned = try sema_move.semaOwn(c, rec.*, node);
    const local = try sema_local.declareHiddenLocal(c, "_slice", owned.type, owned, node);
    c.varStack.items[local.id].lifetime = .initTemp();
    rec.* = try sema_expr.semaLocal(c, local.id, node);
    return null;
}

/// `checkSliceIndexWrite` for the element that an assignment replaces (`xs[i] = v`), which passes the marks that the
/// statement itself holds for its `scope` calls (`OwnMarks`).
pub fn checkSliceIndexAssign(c: *cy.Chunk, slice: *ir.Expr, index: ?*ir.Expr, node: *ast.Node) !void {
    if (!isManagedSlice(c, slice.type)) return;
    var own = try OwnMarks.begin(c, slice, true);
    try own.run(c, checkSliceIndexWrite, .{ slice, index, node });
}

/// `checkSliceWrite` for a write to the element `index` of the slice, when that index can be read twice. A mark can be of
/// one element (`checkArgBorrows`), and `db.put(&rows[i], i + 1)` can write another one.
pub fn checkSliceIndexWrite(c: *cy.Chunk, slice_: *ir.Expr, index: ?*ir.Expr, node: *ast.Node) !void {
    if (!isManagedSlice(c, slice_.type)) return;
    // For a slice that cannot be read again (`v[k - 1]`), the check uses the nearest slice that holds it and can be
    // read again (`v`). Marking a borrowed place marks the slices on its path too (`holdSliceBuffers`), so a copy of
    // one of them overlaps the mark of the outer one.
    markSlicesLater(c);
    var slice = slice_;
    while (!slicePath(c, slice, null)) slice = (try sliceOfPlace(c, slice)) orelse return;
    if (c.ir.seq_pending > 0) try cy.sema_move.seqFlush(c);
    var range = try sliceBufferArgs(c, slice, false, node);
    if (index != null and slice == slice_) {
        if (try cloneIndex(c, index.?)) |idx| {
            const elem_size = try sema_lit.semaConst(c, @max(elemType(slice).size(), 1), c.sema.i64_t, node);
            const offset = try c.ir.newExpr(.mul, c.sema.i64_t, node, .{ .left = idx, .right = elem_size.ir });
            range[0] = try c.ir.newExpr(.add, c.sema.i64_t, node, .{ .left = range[0], .right = offset });
            range[1] = (try sema_lit.semaConst(c, @max(elemType(slice).size(), 1), c.sema.i64_t, node)).ir;
        }
    }
    const what = try sema_lit.semaString(c, try writeText(c, elemType(slice), node), node);
    const args = try c.ir.allocArray(*ir.Expr, 3);
    args[0] = range[0];
    args[1] = range[1];
    args[2] = what.ir;
    try pushCheck(c, args, node);
}

/// Records that an element of a managed slice was replaced after the borrows into such elements that the statement wrote.
fn markSlicesLater(c: *cy.Chunk) void {
    const depth = c.semaProcs.items.len;
    for (c.alias_created.items) |*e| {
        if (e.proc == depth and e.slice) e.later = true;
    }
}

/// `checkSliceWrite` for a write to `place` when it is in the buffer of a managed slice. Code of the program can run
/// between the check and the read of the place: an argument before the place (`put(pick(&o), &&xs[n.len()])`,
/// `ArgBorrow.after_code`), or one of an outer call (`eat(pick(&o), put(&&xs[n.len()]))`, `sema_move.lateCode`).
fn checkSliceElemWrite(c: *cy.Chunk, place: *ir.Expr, after_code: ?CodeEnd, node: *ast.Node) !void {
    const elem = (try elemOfPlace(c, place)) orelse return;
    // That code can change the index, so the check is then of the whole buffer.
    const code = after_code orelse sema_move.lateCode(c, c.seq_pending.items.len);
    var index = if (elem.index) |idx| (if (steadyIndex(c, code, idx)) idx else null) else null;
    // It can also change an index on the way to the slice (`vs[k].t[0]`). The nearest slice above that index is then
    // checked.
    var slice = elem.slice;
    while (!steadyIndexes(c, code, slice)) {
        slice = (try sliceOfPlace(c, slice)) orelse {
            slice = elem.slice;
            break;
        };
        index = null;
    }
    try checkSliceIndexWrite(c, slice, index, node);
}

/// Whether the code before `after_code` cannot change the indexes in `path` (`steadyIndex`).
fn steadyIndexes(c: *cy.Chunk, after_code: ?CodeEnd, path: *ir.Expr) bool {
    if (after_code == null) return true;
    var cur = path;
    while (true) switch (cur.code) {
        .field => cur = cur.cast(.field).rec,
        .deref => cur = cur.cast(.deref).expr,
        .unwrap_nz => cur = cur.cast(.unwrap_nz).option,
        .unwrap_addr => cur = cur.cast(.unwrap_addr).choice,
        .address_of => cur = cur.cast(.address_of).expr,
        .call => {
            const call = cur.cast(.call);
            if (call.numArgs == 0) return true;
            for (call.args[1..call.numArgs]) |arg| if (!steadyIndex(c, after_code, arg)) return false;
            cur = call.args[0];
        },
        else => return true,
    };
}

/// Whether the code before `after_code` cannot change what the index `expr` reads: a local, or a length
/// (`xs.len() - 1`).
fn steadyIndex(c: *cy.Chunk, after_code: ?CodeEnd, expr: *ir.Expr) bool {
    const end = after_code orelse return true;
    return switch (expr.code) {
        inline .add, .sub, .imul => |code| steadyIndex(c, after_code, expr.cast(code).left) and
            steadyIndex(c, after_code, expr.cast(code).right),
        .local => !localChanged(c, expr.cast(.local).id, end),
        .call => blk: {
            const call = expr.cast(.call);
            // A raw pointer can point to the slice.
            for (end.borrowsOf(c)) |b| {
                const id = liveLocalOfIr(c, b.id) orelse continue;
                if (leadsAnywhere(c.varStack.items[id].decl_t)) break :blk false;
            }
            break :blk call.numArgs > 0 and steadyPath(c, after_code, call.args[0]);
        },
        else => isConst(expr),
    };
}

/// A copy of the index `expr` of a slice, made of constants, locals, lengths and arithmetic, or null for another
/// index. A local that the statement changes is not read again.
fn cloneIndex(c: *cy.Chunk, expr: *ir.Expr) !?*ir.Expr {
    if (expr.type.id() != bt.I64) return null;
    switch (expr.code) {
        .const64 => return try c.ir.newExpr(.const64, expr.type, expr.node, .{ .val = expr.cast(.const64).val }),
        .local => {
            const start = @min(c.alias_stmt_local_writes, c.ir.local_writes.items.len);
            for (c.ir.local_writes.items[start..]) |id| {
                if (id == expr.cast(.local).id) return null;
            }
            // The local holds its value here, because the place is read after the check. It can be a hidden one, for an
            // index that the statement evaluated before (`xs[i + 1].set(v)`).
            return try c.ir.newExpr(.local, expr.type, expr.node, .{ .id = expr.cast(.local).id });
        },
        inline .add, .sub, .imul => |code| {
            const left = (try cloneIndex(c, expr.cast(code).left)) orelse return null;
            const right = (try cloneIndex(c, expr.cast(code).right)) orelse return null;
            return try c.ir.newExpr(code, expr.type, expr.node, .{ .left = left, .right = right });
        },
        .call => {
            const call = expr.cast(.call);
            if (!isPlainLen(c, call)) return null;
            const args = try c.ir.allocArray(*ir.Expr, 1);
            // `isPlainLen` leaves out a place that calls the program, so the copy has no call to give a cancel pad
            // (`clonePathHere`).
            args[0] = try cloneSlicePath(c, call.args[0], false);
            return try c.ir.newExpr(.call, expr.type, expr.node, .{ .func = call.func, .numArgs = 1, .args = args.ptr });
        },
        else => return null,
    }
}

/// Whether `call` is the builtin `len()` of a place that can always be read (`xs.len()`, `self.rows.len()`).
pub fn isPlainLen(c: *cy.Chunk, call: *ir.Call) bool {
    return call.numArgs == 1 and std.mem.eql(u8, call.func.name(), "len") and !definedByProgram(c, call.func) and
        readsAlways(call.args[0]) and call.base.type.id() == bt.I64;
}

/// Marks the elements that the managed slice `slice` sees, with a hidden `_mark` local.
fn markSliceBuffer(c: *cy.Chunk, slice: *ir.Expr, ex: bool, by_local: bool, unsubst: bool, node: *ast.Node, lifetime: ?sema.Lifetime) !sema.LocalId {
    return markSliceBufferAt(c, slice, null, ex, by_local, unsubst, node, lifetime);
}

/// `markSliceBuffer` for the element `index` alone, when the index can be read again (`cloneIndex`).
fn markSliceBufferAt(c: *cy.Chunk, slice: *ir.Expr, index: ?*ir.Expr, ex: bool, by_local: bool, unsubst: bool, node: *ast.Node, lifetime: ?sema.Lifetime) !sema.LocalId {
    if (c.alias_mark_sink) |sink| {
        try sink.append(c.alloc, .{ .slice = .{ .slice = slice, .node = node } });
        return cy.NullId;
    }
    var range = try sliceBufferArgs(c, slice, unsubst, node);
    if (index) |index_| {
        if (try cloneIndex(c, index_)) |idx| {
            const elem_size = @max(elemType(slice).size(), 1);
            const size = try sema_lit.semaConst(c, elem_size, c.sema.i64_t, node);
            const offset = try c.ir.newExpr(.mul, c.sema.i64_t, node, .{ .left = idx, .right = size.ir });
            range[0] = try c.ir.newExpr(.add, c.sema.i64_t, node, .{ .left = range[0], .right = offset });
            range[1] = (try sema_lit.semaConst(c, elem_size, c.sema.i64_t, node)).ir;
        }
    }
    return markRange(c, range, ex, by_local, node, lifetime);
}

/// Marks the memory `range` (an address and a size) with a hidden `_mark` local.
fn markRange(c: *cy.Chunk, range: [2]*ir.Expr, ex: bool, by_local: bool, node: *ast.Node, lifetime: ?sema.Lifetime) !sema.LocalId {
    const ex_res = if (ex) try sema_lit.semaTrue(c, node) else try sema_lit.semaFalse(c, node);
    const local_res = if (by_local) try sema_lit.semaTrue(c, node) else try sema_lit.semaFalse(c, node);
    const what = try sema_lit.semaString(c, placeText(c, node), node);
    const entry_res = if (c.mark_map_entry) try sema_lit.semaTrue(c, node) else try sema_lit.semaFalse(c, node);
    const unchecked_res = if (c.mark_unchecked) try sema_lit.semaTrue(c, node) else try sema_lit.semaFalse(c, node);
    const args = try c.ir.allocArray(*ir.Expr, 7);
    args[5] = entry_res.ir;
    args[6] = unchecked_res.ir;
    args[0] = range[0];
    args[1] = range[1];
    args[2] = ex_res.ir;
    args[3] = local_res.ir;
    args[4] = what.ir;
    const func = c.sema.borrow_mark_fn;
    const call = try sema_call.sema_call_ir(c, func, args, node);
    const local = try sema_local.declareHiddenLocal(c, "_mark", func.sig.ret, call, node);
    if (lifetime) |l| c.varStack.items[local.id].lifetime = l;
    return local.id;
}

/// The memory of the managed slice `slice` itself, its pointer and length, when the path to it starts at an exclusive
/// borrow (`row.*` of `row &&[]str`). That memory can be an element of another slice (`go(&&xs[0], v)`), which the
/// caller checks but does not mark. Replacing the element through a copy (`v[0] = {...}`) would free the elements that a
/// mark of `slice` covers (N-56). A shared borrow of an element is marked by the caller (`markArgSlices`).
fn borrowedSlot(c: *cy.Chunk, slice: *ir.Expr, node: *ast.Node) !?[2]*ir.Expr {
    if (slice.code != .deref or !isManagedSlice(c, slice.type)) return null;
    const ptr = slice.cast(.deref).expr;
    if (ptr.code != .local or ptr.type.kind() != .ex_borrow) return null;
    const copy = try c.ir.newExpr(.local, ptr.type, node, .{ .id = ptr.cast(.local).id });
    const addr = try sema_expr.sema_bitcast_nocheck(c, sema.ExprResult.init2(copy), c.sema.i64_t, node);
    const size = try sema_lit.semaConst(c, @max(slice.type.size(), 1), c.sema.i64_t, node);
    return .{ addr.ir, size.ir };
}

/// Marks the elements of a managed slice while a loop that borrows them runs (`for xs |&x|`). A write through a copy of
/// the slice would free the element that the capture points to. Returns the mark of the buffer of `place` itself, under
/// which no element of it is replaced while the loop runs (`ir.DeclareLocal.elem_mark`), or null.
/// Whether the loop over the managed slice `place` lends its elements (`markLoopSlice`) and the path cannot be read again
/// (`for rows[k - 1] |&r|`, `for firstl(&ys) |&it|`), so that the buffer is marked through the hidden local of the
/// iterable instead (N-324).
pub fn loopSliceUnmarked(c: *cy.Chunk, place: *ir.Expr) bool {
    // A slice of plain data inside an element of a list (`for o.*[k - 1] |x|`, N-239).
    if (!isManagedSlice(c, place.type)) {
        const slice = (plainSliceUnder(c, place) catch return false) orelse return false;
        return !slicePath(c, slice, null);
    }
    if (!isManagedSlice(c, place.type) or !elemType(place).isManaged()) return false;
    return !slicePath(c, place, null);
}

pub fn markLoopSlice(c: *cy.Chunk, place: *ir.Expr, by_value: bool, node: *ast.Node) !?sema.LocalId {
    // A span marks the buffer that it points into (`for us[k + 0].span() |it|`, N-327). The iterator reads the buffer of
    // any other iterable too, which an element of an outer list owns (`for xs[0].ns |&v|`, N-334): the outer lists are
    // marked.
    if (!isManagedSlice(c, place.type) and !isMarkedSpan(c, place.type)) {
        // A slice of plain data inside an element of a list, also under a span (`for o.*[1] |&x|`,
        // `for o.*[1].span() |x|`): a borrow of the slice can release its buffer (`p.* = {}` of `p &&[]int`), which only
        // `check_free` in `core.cy` checks (N-239). A path that cannot be read again is marked through the hidden local
        // of the loop (`loopSliceUnmarked`).
        if (try plainSliceUnder(c, place)) |slice| {
            if (slicePath(c, slice, null)) _ = try markSliceBuffer(c, slice, false, false, false, node, null);
        }
        try markOuterSlices(c, place, node);
        return null;
    }
    // A value capture copies an element that is not managed, and only the elements of a managed slice share memory
    // with it (`project_case_payload_borrows.md`).
    if (by_value and !elemType(place).isManaged()) {
        try markOuterSlices(c, place, node);
        return null;
    }
    // For a slice that cannot be read again (`for rows[k - 1] |&r|`), the outer ones that can be are still marked
    // (`rows`).
    var marked: ?sema.LocalId = null;
    if (slicePath(c, place, null)) {
        const id = try markSliceBuffer(c, place, false, false, false, node, null);
        if (id != cy.NullId) marked = id;
    }
    try markOuterSlices(c, place, node);
    return marked;
}

/// Marks the managed slices whose elements hold the slice `place` (`rows` of `for rows[0] |&r|`), for a loop over
/// `place`. The marks are shared. Replacing the element through a copy (`v := rows`, `v[0] = {...}`) would free the
/// slice that the loop goes over.
/// A place behind a reference (`bs[0].items` of `bs []^B`) is not in the elements of `bs`, and the loop holds that
/// reference (`markLoop`), as a call does (`nextSliceHop`). A mark of `bs` would make freeing its buffer panic
/// (`Slice.check_drop` in `core.cy`, N-221) although the object stays alive.
fn markOuterSlices(c: *cy.Chunk, place: *ir.Expr, node: *ast.Node) !void {
    var cur = place;
    // A builtin span of a list (`xs[0].ns.span()`, `xs[0].ns[1..]`), also kept in the hidden local of the loop: the
    // lists that hold that list (N-334).
    var n: usize = 0;
    while (n < 16) : (n += 1) {
        if (cur.code == .local) {
            if (tempSrc(c, cur)) |src| {
                cur = src;
                continue;
            }
            const id = liveLocalOfIr(c, cur.cast(.local).id) orelse break;
            const local = c.varStack.items[id];
            if (!local.inner.local.hidden) break;
            cur = local.inner.local.declIrStart.cast(.declare_local).init orelse break;
            continue;
        }
        if (cur.code == .lift) {
            cur = cur.cast(.lift).child;
            continue;
        }
        if (cur.code != .call or definedByProgram(c, cur.cast(.call).func)) break;
        const call = cur.cast(.call);
        if (call.func.sig.scope_param_idx != 0 or call.numArgs == 0) break;
        var recv = call.args[0];
        if (recv.code == .address_of) {
            recv = recv.cast(.address_of).expr;
        } else if (isBorrowType(recv.type)) break;
        cur = recv;
    }
    while (try sliceOfPlace(c, cur)) |slice| {
        if (try behindRef(c, cur)) break;
        cur = slice;
        if (!slicePath(c, slice, null)) {
            // A list in what a `scope` call returned (`fh(&hs).its` of `for fh(&hs).its[0].ns.span() |v|`) holds what the
            // loop reads in an element, and it cannot be found again to mark that element (N-358), as for a local
            // (N-321).
            // An element that holds a case in place counts too (`Type.isBorrowMarked`).
            if (isManagedSlice(c, slice.type)) {
                if (tempCallUnder(c, slice)) |call| if (scopeCalleeOf(c, call) != null and !isResultOf(c, slice, call)) {
                    return c.reportErrorFmt("`{}` is in the elements of a list that cannot be found again after the statement, so it cannot be checked while a loop or a case reads it. Keep the list in a local first.", &.{v(c.nodeString(place.node))}, place.node);
                };
            }
            continue;
        }
        _ = try markSliceBuffer(c, slice, false, false, false, node, null);
    }
    // A list in what a `scope` call of the program returned (`for g0(&g).ns |&x|`, `for b.fst().ns |&x|`): the lists
    // that the call lends, for the loop (N-337). A loop over the result itself marks them already (N-172).
    if (c.alias_mark_sink == null) {
        if (tempCallUnder(c, cur)) |call| {
            if (scopeCalleeOf(c, call) != null and !isResultOf(c, cur, call)) try markCallLists(c, call, false, null, null, node, null);
        }
    }
    if (c.alias_mark_sink == null) {
        if (try borrowedSlot(c, cur, node)) |range| _ = try markRange(c, range, false, false, node, null);
    }
}

/// The hidden local of the branch expression whose value the iterable `expr` reads: through a place of it
/// (`(if ...)[0].ns`), a builtin span or slice of it (`(if ...).span()`, `(if ...)[1..]`) and the hidden locals of the
/// statement, as `markOuterSlices` follows them.
fn branchLocalUnder(c: *cy.Chunk, expr: *ir.Expr) ?*ir.Expr {
    var cur = expr;
    var n: usize = 0;
    while (n < 32) : (n += 1) {
        switch (cur.code) {
            .local => {
                if (branchLocalOf(c, cur) != null) return cur;
                if (tempSrc(c, cur)) |src| {
                    cur = src;
                    continue;
                }
                const id = liveLocalOfIr(c, cur.cast(.local).id) orelse return null;
                const local = c.varStack.items[id];
                if (!local.inner.local.hidden) return null;
                cur = local.inner.local.declIrStart.cast(.declare_local).init orelse return null;
            },
            .lift => cur = cur.cast(.lift).child,
            .field => cur = cur.cast(.field).rec,
            .deref => cur = cur.cast(.deref).expr,
            .unwrap_nz => cur = cur.cast(.unwrap_nz).option,
            .unwrap_addr => cur = cur.cast(.unwrap_addr).choice,
            .address_of => cur = cur.cast(.address_of).expr,
            .call => {
                const call = cur.cast(.call);
                if (definedByProgram(c, call.func) or call.numArgs == 0) return null;
                if (!std.mem.eql(u8, call.func.name(), "@index_addr") and call.func.sig.scope_param_idx != 0) return null;
                cur = call.args[0];
            },
            else => return null,
        }
    }
    return null;
}

/// `markOuterSlices` of the value of a branch expression `val`: the lists that hold the places of its branches, each
/// when its branch ran (`guardRange`), for the loop (N-338).
fn markBranchOuterSlices(c: *cy.Chunk, val: *ir.Expr, node: *ast.Node) !void {
    var places: std.ArrayListUnmanaged(BorrowedPlace) = .empty;
    defer places.deinit(c.alloc);
    try collectBranchPlaces(c, val, false, node, &places);
    // Found before any mark, as in `markBranchArg`.
    var jobs: std.ArrayListUnmanaged(BranchMarkJob) = .empty;
    defer jobs.deinit(c.alloc);
    const lent = lendsLists(places.items);
    for (places.items) |place| {
        // A list whose elements a `scope` call of a branch lends (`firsts(&xs).ns.span()`): the whole list, as the
        // call marks it (`markBranchArg`), and the lists that hold it.
        if (lentList(c, place)) {
            try checkBranchPath(c, place, place.place, "loop");
            try jobs.append(c.alloc, .{ .slice = place.place, .cond = place.cond });
        }
        var cur = place.place;
        while (try sliceOfPlace(c, cur)) |slice| {
            if (try behindRef(c, cur)) break;
            cur = slice;
            if (!slicePath(c, slice, null)) {
                try checkBranchIndex(c, place, slice, "loop");
                continue;
            }
            // The result of a `scope` call of the branch in the hidden local of the branch, which has ended: the lists
            // that the call lends are marked whole above.
            if (lent and isLocalPath(slice) and hiddenGoneRoot(c, slice, branchLimit(c, place))) continue;
            try checkBranchPath(c, place, slice, "loop");
            try jobs.append(c.alloc, .{ .slice = slice, .cond = place.cond });
        }
    }
    var marked: std.ArrayListUnmanaged(BranchMarked) = .empty;
    defer marked.deinit(c.alloc);
    for (jobs.items) |job| {
        const guarded = condUsable(c, job.cond);
        const cond: BranchCond = if (guarded) job.cond else .{};
        if (for (marked.items) |m| {
            if (samePath(m.slice, job.slice) and (m.cond.mask == 0 or (guarded and sameCond(m.cond, cond)))) break true;
        } else false) continue;
        try marked.append(c.alloc, .{ .slice = job.slice, .cond = cond });
        if (c.alias_mark_sink) |sink| {
            try sink.append(c.alloc, .{ .slice = .{ .slice = job.slice, .node = node, .cond = cond } });
            continue;
        }
        var range = try sliceBufferArgs(c, job.slice, false, node);
        if (guarded) range = try guardRange(c, range, job.cond, false, node);
        _ = try markRange(c, range, false, false, node, null);
    }
}

const BranchMarked = struct { slice: *ir.Expr, cond: BranchCond, index: ?*ir.Expr = null };

/// The position in the stack of the hidden local of the branch expression that gave `place`: the locals that a path of
/// the branch reads must be below it (`checkBranchPath`).
fn branchLimit(c: *cy.Chunk, place: BorrowedPlace) ?usize {
    const res = place.branch_res orelse return null;
    // Found by its declaration: the call that takes the value can have moved it (`.dead`), and its IR id taken again.
    const decl = (branchLocalOf(c, res) orelse return null).decl orelse return null;
    var i = c.varStack.items.len;
    while (i > c.proc().varStart) {
        i -= 1;
        const local = &c.varStack.items[i];
        if ((local.type == .local or local.type == .dead) and @as(*ir.Stmt, @ptrCast(local.inner.local.declIrStart)) == decl) return i;
    }
    return null;
}

/// Whether `expr` is a local itself, through `.*` and `&` (not a place inside it).
fn isLocalPath(expr: *ir.Expr) bool {
    var cur = expr;
    while (cur.code == .deref or cur.code == .address_of) {
        cur = if (cur.code == .deref) cur.cast(.deref).expr else cur.cast(.address_of).expr;
    }
    return cur.code == .local;
}

/// Whether the path `expr` starts at the result of a call of a branch (`items(&xs)` of `items(&xs)[0].ns.span()`),
/// kept in a hidden local of the branch that has ended. Its entry can be gone from the stack, so the local is known by
/// its node, the call; a capture or a local of the program is a name.
fn hiddenGoneRoot(c: *cy.Chunk, expr: *ir.Expr, limit: ?usize) bool {
    const root = placeLocalRoot(expr) orelse return false;
    if (liveLocalOfIr(c, root.cast(.local).id)) |id| {
        // Its IR id taken by a local declared after the branch expression.
        if (limit == null or id < limit.?) return false;
    }
    return root.node.type() == .callExpr;
}

/// Marks the elements of the managed slice `xs` exclusively for the whole loop `for xs |&&x|`. The parser writes this
/// loop as `x := &&xs[i]` in a loop over the indexes, so one mark replaces a mark for each `x` (`holdSliceBuffers`).
/// The mark is a local of the statement, which ends with the loop. Returns whether it marked the elements.
pub fn markExLoopSlice(c: *cy.Chunk, iterable_n: *ast.Node) !bool {
    var res = try c.semaExpr(iterable_n, .{});
    if (res.type.getRefLikeChild()) |child| {
        res = sema.ExprResult.init(try c.ir.newExpr(.deref, child, iterable_n, .{ .expr = res.ir }), child);
    }
    if (!isManagedSlice(c, res.type) or !slicePath(c, res.ir, null)) return false;
    _ = try markSliceBuffer(c, res.ir, true, false, false, iterable_n, null);
    try markOuterSlices(c, res.ir, iterable_n);
    try c.alias_loop_slices.append(c.alloc, .{
        .slice = res.ir, .var_start = @intCast(c.varStack.items.len), .proc = c.semaProcs.items.len,
    });
    return true;
}

/// A managed slice whose elements a loop marks (`markExLoopSlice`). A local that is declared in the loop (from
/// `var_start` on) does not mark them again. This holds only for a local of the same function (`proc`, the depth of
/// `Chunk.semaProcs`). A lambda in the loop is another function, whose IR ids start again and can name another local.
pub const LoopSlice = struct {
    slice: *ir.Expr,
    var_start: u32,
    proc: usize,
};

/// Whether a loop around the statement marks the slice `slice` for the local `target` (`LoopSlice`).
fn loopMarksSlice(c: *cy.Chunk, slice: *ir.Expr, target: sema.LocalId) bool {
    for (c.alias_loop_slices.items) |e| {
        if (e.proc == c.semaProcs.items.len and target >= e.var_start and samePath(e.slice, slice)) return true;
    }
    return false;
}

/// Whether the paths `a` and `b` (`slicePath`) read the same place.

fn samePath(a: *ir.Expr, b: *ir.Expr) bool {
    if (a.code != b.code) return false;
    return switch (a.code) {
        .local => a.cast(.local).id == b.cast(.local).id,
        .global => a.cast(.global).sym == b.cast(.global).sym,
        .captured => a.cast(.captured).idx == b.cast(.captured).idx,
        .const64 => a.cast(.const64).val == b.cast(.const64).val,
        .const8 => a.cast(.const8).val == b.cast(.const8).val,
        .string => std.mem.eql(u8, a.cast(.string).raw(), b.cast(.string).raw()),
        .field => a.cast(.field).idx == b.cast(.field).idx and samePath(a.cast(.field).rec, b.cast(.field).rec),
        .deref => samePath(a.cast(.deref).expr, b.cast(.deref).expr),
        .unwrap_nz => samePath(a.cast(.unwrap_nz).option, b.cast(.unwrap_nz).option),
        .unwrap_addr => a.cast(.unwrap_addr).tag == b.cast(.unwrap_addr).tag and
            samePath(a.cast(.unwrap_addr).choice, b.cast(.unwrap_addr).choice),
        .address_of => samePath(a.cast(.address_of).expr, b.cast(.address_of).expr),
        .call => {
            const ca = a.cast(.call);
            const cb = b.cast(.call);
            return ca.func == cb.func and ca.numArgs == 2 and cb.numArgs == 2 and samePath(ca.args[0], cb.args[0]) and
                samePath(ca.args[1], cb.args[1]);
        },
        else => false,
    };
}

/// `holdSliceBuffers` for a `scope` argument `init` that a call lent to a borrow argument behind which is a `lend_t`
/// (`AliasPending.lend_t`): the lists in what `init` borrows whose elements a borrow that `lend_t` holds can point into,
/// also those of a branch expression (`sts(&&bp, if (k == 0) &b else &b2)`).
fn collectLentSlices(c: *cy.Chunk, init: *ir.Expr, lend_t: *cy.Type, out: *std.ArrayListUnmanaged(BorrowedPlace)) !void {
    var targets: std.ArrayListUnmanaged(*cy.Type) = .empty;
    defer targets.deinit(c.alloc);
    // The types of the borrows that `lend_t` holds (`&str` of `Bs{p &str}`), or `lend_t` itself when they are not known.
    if (!try lentTargets(c, lend_t, &targets, 0)) {
        targets.clearRetainingCapacity();
        try targets.append(c.alloc, lend_t);
    }
    const val = copiedFrom(c, init);
    for (targets.items) |t| {
        try collectArgSlices(c, init, t, out);
        try collectBranchArgSlices(c, val, t, true, out);
    }
    if (branchLocalOf(c, val) != null) {
        try checkBranchArgLists(c, val);
        var lists: std.ArrayListUnmanaged(BorrowedPlace) = .empty;
        defer lists.deinit(c.alloc);
        try collectBranchPlaces(c, val, false, init.node, &lists);
        for (lists.items) |pl| {
            if (!pl.own_list) continue;
            const elem_t = elemType(pl.place);
            for (targets.items) |t| {
                const target_t = t.getRefLikeChild() orelse t;
                if (mayHold(c, elem_t, target_t, 0)) {
                    try out.append(c.alloc, pl);
                    break;
                }
            }
        }
    }
}

/// Adds to `out` the types of the borrows that a value of type `t` holds (`&str` of `Bs{p &str}`). False when they are
/// not known (a trait object, a deep type).
fn lentTargets(c: *cy.Chunk, t: *cy.Type, out: *std.ArrayListUnmanaged(*cy.Type), depth: usize) !bool {
    if (depth > 8) return false;
    switch (t.kind()) {
        .ref_trait, .borrow_trait, .dyn_trait => return false,
        .borrow, .ex_borrow => {
            try out.append(c.alloc, t);
            return true;
        },
        .option => return lentTargets(c, t.cast(.option).child_t, out, depth + 1),
        .vector => return lentTargets(c, t.cast(.vector).elem_t, out, depth + 1),
        .struct_t => {
            if (isMarkedSpan(c, t) or t.isInstanceOf(c.sema.span_tmpl) or t.isInstanceOf(c.sema.const_span_tmpl)) {
                try out.append(c.alloc, t);
                return true;
            }
            const fields = t.fields() orelse return false;
            for (fields) |f| {
                if (!f.type.info.borrow_only) continue;
                if (!try lentTargets(c, f.type, out, depth + 1)) return false;
            }
            return true;
        },
        else => return !t.info.borrow_only,
    }
}

/// Marks the elements of the managed slices that the place of the borrow `p` is in (`xs` and `xs[0]` of
/// `t := &xs[0][0][0]`), after a statement that keeps the borrow in a local. The marks last until no local borrows the
/// owner (`AliasHold`). A write of an element through a copy of one of the slices (`ys := xs`, `v := xs[0]`) would free
/// what the borrow points to. A slice whose path cannot be read again after the statement (an index that is not a
/// constant or a local) is not marked.
fn holdSliceBuffers(c: *cy.Chunk, p: AliasPending, created: usize, writes: usize) !void {
    var places: std.ArrayListUnmanaged(BorrowedPlace) = .empty;
    defer places.deinit(c.alloc);
    const saved_keeps = c.alias_note_keeps;
    // A `return` gives the borrow to the caller, which `Func.scope.inner` tells about.
    c.alias_note_keeps = p.target != cy.NullId or c.alias_return == .none;
    defer c.alias_note_keeps = saved_keeps;
    const saved_keep = c.alias_keep_places;
    c.alias_keep_places = true;
    defer c.alias_keep_places = saved_keep;
    c.alias_branch_places = true;
    collectSlicePlaces(c, p.init, &places) catch |err| {
        c.alias_branch_places = false;
        return err;
    };
    if (p.lend_t) |lend_t| {
        collectLentSlices(c, p.init, lend_t, &places) catch |err| {
            c.alias_branch_places = false;
            return err;
        };
    }
    c.alias_branch_places = false;
    // The places from the branches start here.
    var branch_start: usize = std.math.maxInt(usize);
    if (places.items.len == 0 or readsGoneLocal(c, p.init, 0)) {
        branch_start = places.items.len;
        // For a value read out of a hidden local of the statement (`if (c) &xs[0] else &ys[0]`), take what its branches
        // borrowed. The borrows of its condition (`if (cnt(&(if ...).ns[0]) > 0) ...`) are not kept (N-322).
        var range: [2]usize = .{ created, c.alias_created.items.len };
        if (placeLocalRoot(p.init)) |root| {
            if (branchLocal(c, root)) |branch| range = .{ branch.created[0], branch.created[1] };
        }
        for (c.alias_created.items[@min(range[0], c.alias_created.items.len)..@min(range[1], c.alias_created.items.len)]) |e| {
            if (e.proc != p.proc or !e.slice or e.arg_only or e.call_only) continue;
            const from = places.items.len;
            try collectSlicePlaces(c, e.expr, &places);
            for (places.items[from..]) |*pl| pl.cond = e.cond;
        }
    }
    // A borrow that a branch value gives of an element of a list of plain data behind a borrow that a local holds
    // (`&q.*[0]` of `q := &o.*[1]`, also in a literal or a field read of one) has no record of the branch. The list is
    // marked through the borrow that the local holds (`holdPlainElems`, N-372).
    {
        const from = places.items.len;
        try walkBranchPlain(c, p.init, .{ .places = &places }, false, 0);
        if (places.items.len > from and branch_start > from) branch_start = from;
    }
    // A list that a branch expression gave and that the place indexes (`&(if (c) &ys[0] else &ys[1])[0]`, N-320) is
    // read out of the hidden local of the expression, which ends with the statement. The lists that its branches
    // borrowed are marked in its place.
    var kept: std.ArrayListUnmanaged(BorrowedPlace) = .empty;
    defer kept.deinit(c.alloc);
    try collectPlaces(c, p.init, &kept);
    for (kept.items) |pl| {
        var cur = pl.place;
        while (try sliceOfPlace(c, cur)) |slice| {
            cur = slice;
            if (!isManagedSlice(c, slice.type) and !isMarkedSpan(c, slice.type)) continue;
            if (!elemType(slice).isManaged()) continue;
            const root = placeLocalRoot(slice) orelse continue;
            const branch = branchLocalOf(c, root) orelse continue;
            // A span that a branch gives marks the lists that its branches span (`ys[0].span()`, `hh.items()`, a local
            // span, `takeBranchLists`). One whose lists are not known is the error below (N-328).
            // Only the list that a branch value borrows itself can be marked. A list reached from it (`(if ...).rows`,
            // `(o?.rows_of(&h)).?`) would need its path on each branch.
            var base = slice;
            while (base.code == .deref or base.code == .address_of) {
                base = if (base.code == .deref) base.cast(.deref).expr else base.cast(.address_of).expr;
            }
            const lists = if (base == root) branch.lists else null;
            const range = lists orelse {
                return c.reportErrorFmt("`{}` borrows into the elements of a list that a branch expression gives, so the borrow cannot be checked while a local keeps it. Keep the value of the branch expression in a local first.", &.{v(placeText(c, pl.node))}, pl.node);
            };
            // The element of a span that a `scope` call of a branch returned (`hh.items()`): the call is kept through
            // its result (`Func.scope.inner`).
            if (c.alias_note_keeps) try noteBranchCalls(c, branch, false);
            for (c.alias_branch_lists.items[range[0]..range[1]]) |blist| {
                const list = blist.expr;
                // The key of a map entry is looked up again for the mark, also when its branch did not run
                // (`if (m.contains(key)) &m[key] else ...`, N-220).
                if (mapEntryPath(c, list) and !condUsable(c, blist.cond)) {
                    return c.reportErrorFmt("`{}` borrows into the elements of a list that a branch expression gives, so the borrow cannot be checked while a local keeps it. Keep the value of the branch expression in a local first.", &.{v(placeText(c, pl.node))}, pl.node);
                }
                // A local that the statement assigns after the branch expression (`v, o = &first(o ?else &a).ns[0], none`)
                // holds another list when the path is read again.
                if (!slicePath(c, list, writes) or rootWritten(c, list, writes)) {
                    return c.reportErrorFmt("`{}` borrows into the elements of a list in a branch that cannot be found again after the statement (a computed index or a call), so the borrow cannot be checked while a local keeps it. Compute the index or the list in a statement before this one.", &.{v(c.nodeString(list.node))}, list.node);
                }
                try places.append(c.alloc, .{ .place = list, .ex = pl.ex, .node = pl.node, .slice = true, .elems = true, .cond = blist.cond });
            }
        }
    }
    // A local of an outer block keeps the marks in its `_hold` local.
    const hold_slot = if (c.alias_mark_sink == null and !p.fiber) holdSlotOf(c, p.target) else null;
    var group: std.ArrayListUnmanaged(SlotRange) = .empty;
    defer group.deinit(c.alloc);
    var dups: std.ArrayListUnmanaged(sema.LocalId) = .empty;
    defer dups.deinit(c.alloc);
    if (c.alias_return != .plain and c.alias_mark_sink == null) {
        if (blockOf(c, p.target) < c.semaBlocks.items.len - 1) try copiedSliceMarks(c, p.target, p.init, &dups);
        try copiedSlotMarks(c, p.target, p.init, &dups);
    }
    // A local of an outer block without a `_hold` local (`laterBlockNames` saw no assignment) cannot keep marks past
    // this block. Marking in the block would end them too early, so the statement is an error.
    const unslotted = !p.fiber and hold_slot == null and c.alias_mark_sink == null and blockOf(c, p.target) < c.semaBlocks.items.len - 1;
    var would_mark = false;
    // The slices marked for the borrow. The places of two branches can be in the same list (`ys` of
    // `if (c) &&ys[0][0] else &&ys[1][0]`), and a second exclusive mark of it would conflict with the first.
    var marked: std.ArrayListUnmanaged(struct { slice: *ir.Expr, ex: bool, cond: BranchCond }) = .empty;
    defer marked.deinit(c.alloc);
    for (places.items, 0..) |place, place_idx| {
        try checkNoLaterCall(c, place, p.proc);
        if (c.alias_return == .plain) continue;
        // A reference that `holdPointer` moved into a hidden local of the statement (`hd.r` of `hd.r.fm()`) is read from
        // its place after the statement (N-350).
        var cur = try unsubstPlace(c, place.place);
        if (place.vec) {
            try holdVectorElem(c, p, place, cur, writes, hold_slot, unslotted, &group, &would_mark);
            continue;
        }
        if (!place.elems) try holdPlainElems(c, p, place, cur, writes, hold_slot, unslotted, &group, &would_mark);
        var elems = place.elems;
        // A local span of the elements themselves (`s := xs.span()`) reads them in place, and a borrow into one of them
        // is marked where it is taken (`isMarkedSpan`). Marking the elements for the span would make a write through
        // the span itself panic (`s.set(v)`, `project_case_payload_borrows.md`). A span inside an element
        // (`s := xs[0].span()`) still marks the elements: a write of that element frees what the span reads.
        if (elems and spanOfElems(c, p.init, cur)) {
            // Such a span of a list inside an element of another list (`s := o.*[1].span()` of `o &[][]str`) can lose
            // its buffer through a borrow of the same slice (`p.* = {}`), which the mark of its header catches (N-369).
            if (place_idx < branch_start and isManagedSlice(c, cur.type) and ((try sliceOfPlace(c, cur)) != null or try behindBorrowLocal(c, cur))) {
                try holdSliceHeader(c, p, place, cur, writes, hold_slot, unslotted, &group, &would_mark);
            }
            continue;
        }
        while (if (elems) cur else try sliceOfPlace(c, cur)) |slice| {
            elems = false;
            cur = slice;
            if (!slicePath(c, slice, null)) {
                // A span that is not a local (`cs[0..]`) lends the elements of a slice that no other path reaches.
                if (spanOfSpan(c, slice)) return reportTempSpan(c, place.node);
                // A list that a `scope` call returns (`&firstl(&ys)[0].ns[0]`) cannot be found again to mark its elements
                // (N-321). The places of the branches are checked where they are kept (N-319).
                if (place_idx < branch_start and isManagedSlice(c, slice.type)) {
                    return c.reportErrorFmt("`{}` borrows into the elements of a list that cannot be found again after the statement, so the borrow cannot be checked while a local keeps it. Keep the list in a local first.", &.{v(placeText(c, place.node))}, place.node);
                }
                continue;
            }
            if (!slicePath(c, slice, writes)) {
                return c.reportErrorFmt("`{}` keeps a borrow into the elements of a list at an index that the same statement changes, so the list cannot be checked after it. Change the index in another statement.", &.{v(placeText(c, place.node))}, place.node);
            }
            if (!liveSlicePath(c, slice)) {
                // A span that the statement made (`cs[0..]` in a hidden local) ends with it.
                if (spanOfSpan(c, slice)) return reportTempSpan(c, place.node);
                // So does the result of a call that an argument took (`pick(&firstl(&ys)[0])`, N-321). A loop marks its
                // iterable itself. So does the copy of a reference that a global holds (`fstp(G)` for `G ^P`, N-241).
                // So does a field of a literal that the statement made (`&W{s: cs.span()}.s[0][0]`, N-233).
                // A list in what a reference of a global holds, which a `scope` call is lent (`cnt(gp)` for `gp ^P`), needs
                // no mark when the function cannot return a borrow into its elements. That is known once the bodies are
                // checked (`checkScopeKeeps`, N-352).
                if (place_idx < branch_start and place.elems and place.lent_to != null and slice == place.place and
                    isManagedSlice(c, slice.type) and globalRefCopyRoot(c, slice) and scopeCalleeOf(c, place.lent_to.?) != null)
                {
                    const chain = try appendChain(c, place.lent_to.?);
                    try c.compiler.scope_keeps.append(c.alloc, .{ .chunk = c, .node = place.node, .chain = chain, .exact_span = false, .unfound = true });
                    continue;
                }
                if (place_idx < branch_start and (slice.node.type() == .callExpr or tempCallUnder(c, slice) != null or globalRefCopyRoot(c, slice) or literalTempRoot(c, slice)) and
                    (isManagedSlice(c, slice.type) or (isMarkedSpan(c, slice.type) and !try spanElemsMarked(c, slice))))
                {
                    return c.reportErrorFmt("`{}` borrows into the elements of a list that cannot be found again after the statement, so the borrow cannot be checked while a local keeps it. Keep the list in a local first.", &.{v(placeText(c, place.node))}, place.node);
                }
                continue;
            }
            // The local that the path starts from holds another value after the statement (`v, p = &first(p).ns[0], &c`),
            // so the mark would read another list (`rootWritten`).
            if (rootWritten(c, slice, writes)) {
                if (rootIsLocal(slice, p.target_ir)) {
                    const advice = if (isCursorLocal(c, p.target_ir)) "Keep the cursor as a reference (`^T`) or an index." else "Take the borrow into another local first.";
                    return c.reportErrorFmt("`{}` is set to a borrow into the elements of a list that it reaches itself, so the list cannot be checked after the statement. {}", &.{v(rootName(c, slice)), v(advice)}, place.node);
                }
                return c.reportErrorFmt("`{}` keeps a borrow into the elements of a list that `{}` reaches, which the same statement changes, so the list cannot be checked after it. Change `{}` in another statement.", &.{v(keeperName(c, p, place.node)), v(rootName(c, slice)), v(rootName(c, slice))}, place.node);
            }
            // The mark reads the path of a branch again whichever branch ran (N-220). A map entry with a `str` key is
            // often looked up in the branch that checked it (`if (m.contains(key)) &m[key][0] else ...`), so such a
            // path is not marked rather than panic with 'The map does not have this key.' (N-226).
            // A mark that reads the path only when its branch ran (`BranchCond`) looks the key up there.
            const guarded = c.alias_mark_sink == null and condUsable(c, place.cond);
            if (place_idx >= branch_start and lentKeyPath(slice) and !guarded) continue;
            if (loopMarksSlice(c, slice, p.target)) continue;
            // A shared mark does not stand for an exclusive one, which is made too (and panics as before). The mark of
            // another branch does not stand for it either.
            if (for (marked.items) |m| {
                if ((m.ex or !place.ex) and samePath(m.slice, slice) and (m.cond.mask == 0 or (guarded and sameCond(m.cond, place.cond)))) break true;
            } else false) continue;
            try marked.append(c.alloc, .{ .slice = slice, .ex = place.ex, .cond = if (guarded) place.cond else .{} });
            if (unslotted) {
                would_mark = true;
                continue;
            }
            if (c.alias_mark_sink != null) {
                _ = try markSliceBuffer(c, slice, place.ex, true, true, place.node, null);
                continue;
            }
            var range = try sliceBufferArgs(c, slice, true, place.node);
            if (guarded) range = try guardRange(c, range, place.cond, hold_slot != null, place.node);
            if (hold_slot != null) {
                try group.append(c.alloc, .{ .range = range, .ex = place.ex, .node = place.node });
                continue;
            }
            const first: sema.LocalId = @intCast(c.varStack.items.len);
            _ = try markRange(c, range, place.ex, true, place.node, null);
            try c.alias_holds.append(c.alloc, .{ .owner = p.owner, .first = first, .end = @intCast(c.varStack.items.len) });
            try c.alias_slice_marks.append(c.alloc, .{ .holder = p.target, .first = first, .end = @intCast(c.varStack.items.len) });
        }
        if (c.alias_mark_sink == null and slicePath(c, cur, null) and liveSlicePath(c, cur)) {
            if (try borrowedSlot(c, cur, place.node)) |range| {
                if (hold_slot != null) {
                    try group.append(c.alloc, .{ .range = range, .ex = false, .node = place.node });
                } else if (unslotted) {
                    would_mark = true;
                } else {
                    const first: sema.LocalId = @intCast(c.varStack.items.len);
                    _ = try markRange(c, range, false, true, place.node, null);
                    try c.alias_holds.append(c.alloc, .{ .owner = p.owner, .first = first, .end = @intCast(c.varStack.items.len) });
                    try c.alias_slice_marks.append(c.alloc, .{ .holder = p.target, .first = first, .end = @intCast(c.varStack.items.len) });
                }
            }
        }
    }
    if (c.alias_return != .plain) try holdScopeResult(c, p, hold_slot, unslotted, &group, &would_mark);
    // The marks of a fiber are refused after this (`checkFiberHolds`), also those that it would copy.
    if (p.fiber) return;
    if (hold_slot) |slot| {
        try pushHoldGroup(c, slot, p.owner, p.target, group.items, dups.items, p.init.node);
    } else if (blockOf(c, p.target) == c.semaBlocks.items.len - 1 and dups.items.len > 0) {
        // A local of this block that copies the borrow of a `_hold` local keeps copies of its marks in its own.
        const slot = try declareMarkSlot(c, p.init.node);
        try pushHoldGroup(c, slot, p.owner, p.target, &.{}, dups.items, p.init.node);
    } else if (dups.items.len > 0 or group.items.len > 0 or would_mark) {
        // `holdSlotOf` gives no `_hold` local to a local of an outer block that the statements after it seemed not to
        // assign in a block (`laterBlockNames`).
        return c.reportErrorFmt("`{}` would keep a borrow into the elements of a list after this block ends, but the list is checked only while the block runs. Declare a new local in this block for the borrow.", &.{v(c.varStack.items[p.target].name())}, p.init.node);
    }
}

/// The slice of plain data whose buffer holds `place` (`o.*[1]` of `o.*[1][0]`), when that slice is itself in the
/// elements of a managed slice. A write of the slice through a borrow (`p.* = {}` of `p &&[]int`) releases the buffer,
/// and the marks of the outer list do not cover it (N-239).
fn plainSliceOfPlace(c: *cy.Chunk, place: *ir.Expr) !?*ir.Expr {
    var cur = place;
    var n: usize = 0;
    while (n < 64) : (n += 1) {
        switch (cur.code) {
            .field => cur = cur.cast(.field).rec,
            .unwrap_nz => cur = cur.cast(.unwrap_nz).option,
            .unwrap_addr => cur = cur.cast(.unwrap_addr).choice,
            .address_of => cur = cur.cast(.address_of).expr,
            .deref => {
                const inner = cur.cast(.deref).expr;
                if (inner.code != .call) {
                    cur = inner;
                    continue;
                }
                const slice = (try sliceOfElem(c, inner.cast(.call))) orelse return null;
                // An element of a vector in the buffer (`o.*[1][0][1]` of `[][][2]int`) is in that buffer too.
                if (slice.type.kind() == .vector or slice.type.kind() == .partial_vector) {
                    cur = slice;
                    continue;
                }
                if (!try plainListSlice(c, slice)) return null;
                return slice;
            },
            else => return null,
        }
    }
    return null;
}

/// Whether `slice` is a slice of plain data whose buffer a borrow of it elsewhere can release (`plainSliceOfPlace`): one
/// in the elements of a managed slice (`o.*[1]`), or one behind a borrow that a local of the function holds
/// (`q.*` of `q := &o.*[1]`), which could point there. A parameter is left out: the caller that lends it and a borrow
/// of the same slice in one call is checked (`docs/decisions/project_alias_exclusivity.md`, N-218).
fn plainListSlice(c: *cy.Chunk, slice: *ir.Expr) !bool {
    if (!slice.type.isInstanceOf(c.sema.slice_tmpl) or isManagedSlice(c, slice.type)) return false;
    if ((try sliceOfPlace(c, slice)) != null) return true;
    return behindBorrowLocal(c, slice);
}

/// Whether the slice `slice` is read through a borrow that a local of the function holds (`q.*`, `q.*.xs` of
/// `q := &o.*[1]`, a loop capture `row.*`), which could point into the elements of a list. A parameter is left out: the
/// caller that lends it and a borrow of the same slice in one call is checked (N-218).
fn behindBorrowLocal(c: *cy.Chunk, slice: *ir.Expr) !bool {
    var cur = slice;
    const inner = while (true) {
        switch (cur.code) {
            .field => {
                // A field read through the borrow itself (`q.xs`).
                const rec = cur.cast(.field).rec;
                if (isBorrowType(rec.type)) break rec;
                cur = rec;
            },
            .unwrap_nz => cur = cur.cast(.unwrap_nz).option,
            .unwrap_addr => cur = cur.cast(.unwrap_addr).choice,
            .deref => {
                const inner = cur.cast(.deref).expr;
                // An element of a vector on the way (`q.v[0]` of `v [2][]int`) is in the same memory as the vector.
                if (vectorIndexRec(inner)) |vec| {
                    // Through a borrow of the vector (`w[1]` of `w := &v`), the borrow is what a local holds.
                    if (isBorrowType(vec.type)) break vec;
                    cur = vec;
                    continue;
                }
                break inner;
            },
            else => return false,
        }
    };
    return borrowFromLocal(c, inner);
}

/// The vector whose element the `@index_addr` call `expr` reads (`q.v` of `q.v[0]`), or the borrow of the vector that it
/// reads through (`w` of `w[1]`, `w := &v`, N-372), or null.
fn vectorIndexRec(expr: *ir.Expr) ?*ir.Expr {
    if (expr.code != .call) return null;
    const call = expr.cast(.call);
    if (call.numArgs != 2 or !std.mem.eql(u8, call.func.name(), "@index_addr")) return null;
    const rec = call.args[0];
    const vec = if (rec.code == .address_of) rec.cast(.address_of).expr else if (isBorrowType(rec.type)) rec else return null;
    const vec_t = if (isBorrowType(vec.type)) vec.type.getRefLikeChild() orelse return null else vec.type;
    if (vec_t.kind() != .vector and vec_t.kind() != .partial_vector) return null;
    return vec;
}

/// Whether the borrow `b` is held by a local of the function that is not a parameter, directly (`q`), in a field of it
/// (`b.q`), in an option of it (`q.?`) or behind another such borrow. A parameter is left out: the caller that lends it
/// and a borrow of the same slice in one call is checked (N-218).
fn borrowFromLocal(c: *cy.Chunk, b: *ir.Expr) !bool {
    var cur = b;
    var n: usize = 0;
    while (n < 16) : (n += 1) {
        switch (cur.code) {
            .field => cur = cur.cast(.field).rec,
            .unwrap_nz => cur = cur.cast(.unwrap_nz).option,
            .unwrap_addr => cur = cur.cast(.unwrap_addr).choice,
            .deref => cur = cur.cast(.deref).expr,
            .address_of => cur = cur.cast(.address_of).expr,
            // An element of a vector of borrows that a local holds (`v[1]` of `v := [2]&[]int{...}`, N-370), or what a
            // `scope` function of the program returns out of what it is lent (`qq(&b)` of `b := Q{q: &o.*[1]}`).
            .call => {
                if (vectorIndexRec(cur)) |vec| {
                    cur = vec;
                } else if (programScopeCall(c, cur)) {
                    cur = scopeArgOf(cur) orelse return false;
                } else return false;
            },
            .call_trait => {
                if (!programScopeCall(c, cur)) return false;
                cur = scopeArgOf(cur) orelse return false;
            },
            .local => {
                // A pointer that a statement held in a hidden local points where its initializer does, and a copy that
                // it holds (`q.?` of an option local) is what the initializer reads.
                if (hiddenInit(c, cur)) |init| {
                    if (init.code == .address_of) return (try sliceOfPlace(c, init.cast(.address_of).expr)) != null;
                    cur = init;
                    continue;
                }
                const id = liveLocalOfIr(c, cur.cast(.local).id) orelse return false;
                return !keptParam(c, id);
            },
            else => return false,
        }
    }
    return false;
}

/// Adds to `out` the slice behind the borrow `arg_` that a `scope` call is lent when the borrow is a local of the function
/// (`q.*` of `q.*.span()`, `q.span()`, `first(q)`), which `collectSlicePlaces` does not see as a place: the call can
/// return into the buffer of the slice, which a borrow of the same slice elsewhere can release (N-239, N-369).
fn collectBorrowLocalSlice(c: *cy.Chunk, arg_: *ir.Expr, call: *ir.Expr, out: *std.ArrayListUnmanaged(BorrowedPlace)) !void {
    const arg = copiedFrom(c, arg_);
    const target = if (arg.code == .address_of) arg.cast(.address_of).expr else blk: {
        if (!isBorrowType(arg.type) or (arg.code != .local and arg.code != .field and arg.code != .unwrap_nz and arg.code != .deref)) return;
        const child = arg.type.getRefLikeChild() orelse return;
        break :blk try c.ir.newExpr(.deref, child, arg.node, .{ .expr = arg });
    };
    const child = target.type;
    if (!child.isInstanceOf(c.sema.slice_tmpl)) return;
    if ((try sliceOfPlace(c, target)) != null or !try behindBorrowLocal(c, target)) return;
    try out.append(c.alloc, .{ .place = target, .ex = false, .node = call.node, .slice = true, .elems = isManagedSlice(c, child), .lent_to = call });
}

/// The slice of plain data that the borrow `b` points to (`q.*` of `q := &o.*[1]`, `v[1].*`), when its buffer can be
/// released through a borrow (`plainListSlice`), or null.
fn plainSliceBehind(c: *cy.Chunk, b: *ir.Expr) !?*ir.Expr {
    if (!isBorrowType(b.type)) return null;
    const child = b.type.getRefLikeChild() orelse return null;
    if (!child.isInstanceOf(c.sema.slice_tmpl)) return null;
    const slice = try c.ir.newExpr(.deref, child, b.node, .{ .expr = b });
    return if (try plainListSlice(c, slice)) slice else null;
}

/// The slice of plain data under a span or a view that `place` is (`o.*[1]` of `o.*[1].span()`, `o.*[1][0..]`, also kept
/// in a hidden local of a loop), when its buffer can be released through a borrow (`plainListSlice`, N-239).
fn plainSliceUnder(c: *cy.Chunk, place: *ir.Expr) !?*ir.Expr {
    var cur = place;
    var n: usize = 0;
    while (n < 16) : (n += 1) {
        if (cur.code == .local) {
            if (tempSrc(c, cur)) |src| {
                cur = src;
                continue;
            }
            // A branch expression (`for (if (k == 0) o.*[1].span() else o.*[0].span()) |x|`) can give an inner list of
            // either branch: the hidden local that holds its value is marked.
            if (branchLocal(c, cur) != null) return if (plainSpanLike(c, cur)) cur else null;
            const id = liveLocalOfIr(c, cur.cast(.local).id) orelse return null;
            const local = c.varStack.items[id];
            if (!local.inner.local.hidden) return plainSliceBehind(c, cur);
            cur = local.inner.local.declIrStart.cast(.declare_local).init orelse return null;
            continue;
        }
        if (cur.code == .lift) {
            cur = cur.cast(.lift).child;
            continue;
        }
        if (cur.code == .deref) {
            // The target of the hidden local of a loop (`_iterable.*`), which reads the slice or the span again.
            const inner = cur.cast(.deref).expr;
            if (inner.code == .local) if (hiddenInit(c, inner)) |init| if (init.code == .address_of) {
                if (plainSpanLike(c, cur)) {
                    return if ((try plainSliceUnder(c, init.cast(.address_of).expr)) != null) cur else null;
                }
                return null;
            };
            // The slice behind a borrow that a branch or a `scope` function of the program gives
            // (`(if (k == 0) &o.*[1] else &o.*[0]).*`, `same(&o.*[1]).*`).
            if (branchLocal(c, inner) != null or programScopeCall(c, inner)) return if (plainSpanLike(c, cur)) cur else null;
        }
        if (cur.type.isInstanceOf(c.sema.slice_tmpl)) return if (try plainListSlice(c, cur)) cur else null;
        // What a `scope` function of the program returns can be in an inner list of what it is lent (`first(&o.*[1])`,
        // `pick(o, 1)`), which the loop marks through its hidden local.
        if (programScopeCall(c, cur)) {
            // A borrow of such a slice (`row(o, 1)` of `for row(o, 1).span() |x|`) is read again through the loop.
            const slice_ok = isBorrowType(cur.type) and (cur.type.getRefLikeChild() orelse cur.type).isInstanceOf(c.sema.slice_tmpl) and
                !elemType(try c.ir.newExpr(.deref, cur.type.getRefLikeChild().?, cur.node, .{ .expr = cur })).isManaged();
            return if (plainSpanLike(c, cur) or slice_ok) cur else null;
        }
        // A borrow of a slice that the receiver is (`v[1]` of `for v[1].span() |x|`, `v := [2]&[]int{...}`, N-372): the
        // slice behind it.
        if (isBorrowType(cur.type)) return plainSliceBehind(c, cur);
        if (cur.code != .call) return null;
        const call = cur.cast(.call);
        if (call.func.sig.scope_param_idx != 0 or call.numArgs == 0) return null;
        var recv = call.args[0];
        if (recv.code == .address_of) {
            recv = recv.cast(.address_of).expr;
        } else if (!isBorrowType(recv.type) and !plainSpanLike(c, recv)) return null;
        cur = recv;
    }
    return null;
}

/// `holdSliceBuffers` for a local that keeps what a `scope` function of the program returns when what it is lent holds
/// lists inside the elements of a list (`r := first(o)` of `fn first(scope o &[][]int) -> scope &int`,
/// `s := pick(o, 1)` of a `scope [&]int`), also through literals, branches, builtin views and other such calls
/// (`&pick(o, 1)[0]`, `id(first(o))`). The result can point into such an inner list, whose buffer a borrow of it
/// elsewhere can release, and no path to it is known: the value that the local holds is marked (N-239, N-369). A value
/// whose borrows the mark cannot read (a struct, an option) is an error.
fn holdScopeResult(c: *cy.Chunk, p: AliasPending, hold_slot: ?sema.LocalId, unslotted: bool,
    group: *std.ArrayListUnmanaged(SlotRange), would_mark: *bool) !void {
    if (p.target == cy.NullId or c.alias_mark_sink != null) return;
    const t = c.varStack.items[p.target].decl_t;
    // Only a borrow of what such an inner list holds can point into its buffer (`&int` for `[][]int`, not `&[]It` for
    // `[]It` of `It{ns []int}`), which `scopeResultCalls` checks for each call it finds.
    var found: ScopeResults = .{};
    defer found.deinit(c.alloc);
    try scopeResultCalls(c, p.init, t, false, 0, &found);
    if (found.calls.items.len == 0) return;
    const call = found.calls.items[0];
    const node = p.init.node;
    const local = try c.ir.newExpr(.local, t, node, .{ .id = p.target_ir });
    // The borrows and spans in the value, read out of the local (`r`, `w.p`, the payload of `?&int` only when it holds
    // one, `caseFactor`).
    var ranges: std.ArrayListUnmanaged([2]*ir.Expr) = .empty;
    defer ranges.deinit(c.alloc);
    // A borrow that the types tell cannot point into such a list is left out. The keeps of the calls are then still
    // checked by their chains, which see lists that the types do not (in a vector field, a map, behind `&Dyn[T]`), so
    // the value marks every borrow instead.
    var dropped = false;
    const lent_t = found.lentType();
    var ok = try valueRanges(c, local, lent_t, node, &ranges, 0, false, &dropped);
    if (ok and dropped and (found.unjudged or lent_t == null or !typesSeeLists(c, lent_t.?.t, 0))) {
        ranges.clearRetainingCapacity();
        ok = try valueRanges(c, local, null, node, &ranges, 0, false, &dropped);
    }
    if (!ok) {
        const name = if (call.code == .call) call.cast(.call).func.name() else "the method";
        if (holdsDynBorrow(t, 0)) {
            return c.reportErrorFmt("`{}` holds a borrow of a trait object that can point into a list inside an element of a list that `{}` is lent. What such a borrow points to cannot be marked. Keep a borrow of the type itself.", &.{ v(c.varStack.items[p.target].name()), v(name) }, node);
        }
        return c.reportErrorFmt("`{}` keeps what `{}` returns, which can point into a list inside an element of a list that it is lent, in a value whose borrows cannot be marked. Keep the borrow in a local of its own, or in a field or an option of one.", &.{ v(c.varStack.items[p.target].name()), v(name) }, node);
    }
    if (ranges.items.len == 0) return;
    if (unslotted) {
        would_mark.* = true;
        return;
    }
    // The chain of a call that the value comes from needs no mark of its own for the lists inside what it returns
    // (N-343): the marks read what the local holds. Only the keeps of this statement, so not those of the same call
    // in another instance of a template.
    const init_node = copiedFrom(c, p.init).node;
    for (c.compiler.scope_keeps.items[@min(c.alias_stmt_keeps, c.compiler.scope_keeps.items.len)..]) |*k| {
        if (k.chunk != c or k.arg) continue;
        if (k.node == init_node or k.node == node or std.mem.indexOfScalar(*ast.Node, found.passed.items, k.node) != null) k.value_marked = true;
    }
    for (ranges.items) |range| {
        if (hold_slot != null) {
            try group.append(c.alloc, .{ .range = range, .ex = false, .node = node });
            continue;
        }
        const first: sema.LocalId = @intCast(c.varStack.items.len);
        _ = try markRange(c, range, false, true, node, null);
        try c.alias_holds.append(c.alloc, .{ .owner = p.owner, .first = first, .end = @intCast(c.varStack.items.len) });
        try c.alias_slice_marks.append(c.alloc, .{ .holder = p.target, .first = first, .end = @intCast(c.varStack.items.len) });
    }
}

/// Adds to `out` the ranges that the borrows and spans in the value at `place` point to, for those that can point into a
/// list inside an element of a list in `lent_t` (`pointsIntoInner`). A borrow in a payload is read only for its case.
/// False when such a borrow is where a mark cannot read it (the elements of a vector).
fn valueRanges(c: *cy.Chunk, place: *ir.Expr, lent_t: ?Lent, node: *ast.Node, out: *std.ArrayListUnmanaged([2]*ir.Expr),
    depth: usize, in_case: bool, dropped: *bool) !bool {
    const t = place.type;
    if (depth > 8) return skipPart(c, t, lent_t, dropped);
    if (t.kind() == .borrow or t.kind() == .ex_borrow) {
        const child = t.getRefLikeChild() orelse return true;
        if (child.size() == 0) return true;
        if (lent_t != null and !pointeeInInner(c, lent_t.?.t, child, 0, lent_t.?.in_elems)) {
            dropped.* = true;
            return true;
        }
        const rec = if (in_case) try uncheckedPath(c, try clonePathHere(c, place, false)) else place;
        var addr = (try sema_expr.sema_bitcast_nocheck(c, sema.ExprResult.init2(rec), c.sema.i64_t, node)).ir;
        var size = (try sema_lit.semaConst(c, child.size(), c.sema.i64_t, node)).ir;
        if (in_case) if (try caseFactor(c, place, false, node)) |factor| {
            addr = try c.ir.newExpr(.mul, c.sema.i64_t, node, .{ .left = addr, .right = factor });
            size = try c.ir.newExpr(.mul, c.sema.i64_t, node, .{ .left = size, .right = (try caseFactor(c, place, false, node)).? });
        };
        try out.append(c.alloc, .{ addr, size });
        return true;
    }
    if (t.isInstanceOf(c.sema.span_tmpl) or t.isInstanceOf(c.sema.const_span_tmpl)) {
        if (lent_t != null and !pointeeInInner(c, lent_t.?.t, t.sym().instance.?.params[0].asPtr(*cy.Type), 0, lent_t.?.in_elems)) {
            dropped.* = true;
            return true;
        }
        try out.append(c.alloc, try sliceBufferArgs(c, place, false, node));
        return true;
    }
    if (!t.info.borrow_only) return true;
    switch (t.kind()) {
        .struct_t => {
            if (builtinStruct(c, t)) return true;
            for (t.fields() orelse return true, 0..) |f, i| {
                if (!f.type.info.borrow_only) continue;
                const field = try c.ir.newExpr(.field, f.type, node, .{ .rec = place, .idx = @intCast(i) });
                if (!try valueRanges(c, field, lent_t, node, out, depth + 1, in_case, dropped)) return false;
            }
            return true;
        },
        .option => {
            const option = t.cast(.option);
            if (option.zero_union) return skipPart(c, t, lent_t, dropped);
            return valueRanges(c, try payloadPlace(c, place, option.child_t, 1, node), lent_t, node, out, depth + 1, true, dropped);
        },
        .choice, .result => {
            for (t.cases().?) |case| {
                if (!case.payload_t.info.borrow_only) continue;
                const payload = try payloadPlace(c, place, case.payload_t, @intCast(case.val), node);
                if (!try valueRanges(c, payload, lent_t, node, out, depth + 1, true, dropped)) return false;
            }
            return true;
        },
        else => return skipPart(c, t, lent_t, dropped),
    }
}

/// Whether a value of type `t` holds a borrow of a trait object in place (`&Dyn[Sh]`, `W{d &Dyn[Sh]}`).
fn holdsDynBorrow(t: *cy.Type, depth: usize) bool {
    if (depth > 8) return false;
    switch (t.kind()) {
        .borrow_trait => return true,
        .struct_t => {
            for (t.fields() orelse return false) |f| {
                if (f.type.info.borrow_only and holdsDynBorrow(f.type, depth + 1)) return true;
            }
            return false;
        },
        .option => return holdsDynBorrow(t.cast(.option).child_t, depth + 1),
        .choice, .result => {
            for (t.cases().?) |case| {
                if (holdsDynBorrow(case.payload_t, depth + 1)) return true;
            }
            return false;
        },
        else => return false,
    }
}

/// For a part of a value that `valueRanges` cannot read: whether it can go without a mark, since it cannot point into
/// a list inside an element of `lent_t`. A part that holds a borrow is noted in `dropped`.
/// A borrow of a trait object cannot be marked, since what it points to is not known, so it goes without a mark only
/// when no element of such a list implements the trait (`dynInInner`).
fn skipPart(c: *cy.Chunk, t: *cy.Type, lent_t: ?Lent, dropped: *bool) bool {
    const lent = lent_t orelse return false;
    if (pointsIntoInner(c, t, lent, 0)) return false;
    if (t.info.borrow_only) dropped.* = true;
    return true;
}

/// What `scopeResultCalls` finds in a value: the calls whose results can point into a list inside an element of a list
/// that they are lent, with the type of what each is lent (null past the depth, where every borrow of the value is
/// marked), and every call that it passed on the way, whose keeps the marks of the value cover (`ScopeKeep.value_marked`).
const ScopeResults = struct {
    calls: std.ArrayListUnmanaged(*ir.Expr) = .empty,
    lent: std.ArrayListUnmanaged(?Lent) = .empty,
    passed: std.ArrayListUnmanaged(*ast.Node) = .empty,
    /// A call that it passed is lent a value whose inner lists the types do not all tell (`typesSeeLists`), so a
    /// borrow that the types leave out can still point into one.
    unjudged: bool = false,

    fn deinit(self: *ScopeResults, alloc: std.mem.Allocator) void {
        self.calls.deinit(alloc);
        self.lent.deinit(alloc);
        self.passed.deinit(alloc);
    }

    fn add(self: *ScopeResults, c: *cy.Chunk, call: *ir.Expr, lent_t: ?Lent) !void {
        try self.calls.append(c.alloc, call);
        try self.lent.append(c.alloc, lent_t);
    }

    /// The one type that every call is lent, or null when they differ (the marks then take every borrow).
    fn lentType(self: *const ScopeResults) ?Lent {
        const first = self.lent.items[0] orelse return null;
        for (self.lent.items[1..]) |l| {
            const other = l orelse return null;
            if (other.t != first.t or other.in_elems != first.in_elems) return null;
        }
        return first;
    }
};

/// Adds to `out` the calls of `scope` functions of the program, and of methods of a trait with a `scope` parameter, in
/// the value `expr` whose results can point into a list inside an element of a list that they are lent, for a local
/// of the type `t` (`holdScopeResult`). Each call that the value can come from is checked (`W{a: f(&n), b: first(o)}`,
/// both branches of `if`), and so are the calls in the arguments of one that it adds (`f(g(o))`). A part of a value
/// that holds no borrow is a copy (`W{i: xs0(o).*}`), unless `place` tells that a borrow of it is taken
/// (`&first(o).*`). Past the depth the value is taken as such a result.
fn scopeResultCalls(c: *cy.Chunk, expr: *ir.Expr, t: *cy.Type, place: bool, depth: usize, out: *ScopeResults) !void {
    const e = copiedFrom(c, expr);
    if (!place and !e.type.info.borrow_only) return;
    if (depth > 12) return out.add(c, e, null);
    switch (e.code) {
        .call => {
            const call = e.cast(.call);
            const idx = call.func.sig.scope_param_idx;
            if (programScopeCall(c, e)) {
                try out.passed.append(c.alloc, e.node);
                if (idx >= call.numArgs) {
                    out.unjudged = true;
                    return;
                }
                if (try lentType(c, call.args[idx])) |lent| {
                    if (!typesSeeLists(c, lent.t, 0)) out.unjudged = true;
                    if (holdsInnerList(c, lent.t, 0, lent.in_elems) and pointsIntoInner(c, t, lent, 0)) try out.add(c, e, lent);
                } else out.unjudged = true;
                return scopeResultCalls(c, call.args[idx], t, false, depth + 1, out);
            }
            // A builtin view of the result (`pick(o, 1)[1..]`, `row(o).span()`, `&pick(o, 1)[0]`).
            if (idx != cy.NullU8 and idx < call.numArgs) return scopeResultCalls(c, call.args[idx], t, false, depth + 1, out);
            // An element of a span (`@index_addr` of `Span` gives a pointer).
            if (call.numArgs == 2 and std.mem.eql(u8, call.func.name(), "@index_addr")) return scopeResultCalls(c, call.args[0], t, false, depth + 1, out);
        },
        .call_trait => {
            // A `scope` parameter besides the receiver (`d.first(o)`); a borrow that the receiver gives cannot be kept.
            const call = e.cast(.call_trait);
            try out.passed.append(c.alloc, e.node);
            if (call.scope_idx == cy.NullU8 or call.scope_idx >= call.nargs) {
                out.unjudged = true;
                return;
            }
            const arg = call.args[call.scope_idx];
            if (try lentType(c, arg)) |lent| {
                if (!typesSeeLists(c, lent.t, 0)) out.unjudged = true;
                if (holdsInnerList(c, lent.t, 0, lent.in_elems) and pointsIntoInner(c, t, lent, 0)) try out.add(c, e, lent);
            } else out.unjudged = true;
            return scopeResultCalls(c, arg, t, false, depth + 1, out);
        },
        .init => {
            const init = e.cast(.init);
            for (init.args[0..init.nargs]) |arg| try scopeResultCalls(c, arg, t, false, depth + 1, out);
        },
        .init_case => return scopeResultCalls(c, e.cast(.init_case).child, t, false, depth + 1, out),
        .case => return scopeResultCalls(c, e.cast(.case).child, t, false, depth + 1, out),
        .lift => return scopeResultCalls(c, e.cast(.lift).child, t, false, depth + 1, out),
        // A borrow made a trait object (`var d &Dyn[Sh] = onesq(o)`).
        .trait => return scopeResultCalls(c, e.cast(.trait).ref, t, false, depth + 1, out),
        .address_of => return scopeResultCalls(c, e.cast(.address_of).expr, t, true, depth + 1, out),
        // A place read through a borrow (`&first(o).*`, `first(o).*.p`): the borrow value.
        .deref => return scopeResultCalls(c, e.cast(.deref).expr, t, place, depth + 1, out),
        .field => return scopeResultCalls(c, e.cast(.field).rec, t, place, depth + 1, out),
        .unwrap_nz => return scopeResultCalls(c, e.cast(.unwrap_nz).option, t, place, depth + 1, out),
        .unwrap_addr => return scopeResultCalls(c, e.cast(.unwrap_addr).choice, t, true, depth + 1, out),
        .local => {
            if (tempSrc(c, e)) |src| return scopeResultCalls(c, src, t, place, depth + 1, out);
            // The values that the branches of a branch expression give (`if (k == 0) first(o) else W{p: first(o)}`).
            if (branchLocal(c, e)) |bl| {
                const vals = c.alias_branch_values.items;
                for (vals[@min(bl.values[0], vals.len)..@min(bl.values[1], vals.len)]) |bv| {
                    try scopeResultCalls(c, bv, t, place, depth + 1, out);
                }
            }
        },
        else => {},
    }
}

/// Whether the path `place` reads a field through a borrow (`e.h` of `e &E`).
fn fieldOfBorrow(place: *ir.Expr) bool {
    var cur = place;
    var n: usize = 0;
    while (n < 64) : (n += 1) {
        switch (cur.code) {
            .field => {
                const rec = cur.cast(.field).rec;
                if (isBorrowType(rec.type)) return true;
                cur = rec;
            },
            .unwrap_nz => cur = cur.cast(.unwrap_nz).option,
            .unwrap_addr => cur = cur.cast(.unwrap_addr).choice,
            .address_of => cur = cur.cast(.address_of).expr,
            .deref => return true,
            else => return false,
        }
    }
    return true;
}

/// Whether `expr` reads a parameter of the function (`p`, `self`) that still holds what the caller lent, not a local
/// that holds a borrow of something else (`keptParam`).
fn isParamLocal(c: *cy.Chunk, expr: *ir.Expr) bool {
    if (expr.code != .local) return false;
    if (hiddenInit(c, expr) != null) return false;
    const id = liveLocalOfIr(c, expr.cast(.local).id) orelse return false;
    return keptParam(c, id);
}

/// Whether the local `id` is a parameter that the body never rebinds (`p = &hs.*[0]`, `&&p`), so that it points to what
/// the caller lent, which the caller checks. The whole body is looked at once, so a later assignment in a loop counts. A
/// parameter that holds borrows in its value (`b B`, `v [2]&[]int`) must not have a part changed either (`b.q = &x`,
/// `&&b.q`, `b.point(o)` of `&&B`).
fn keptParam(c: *cy.Chunk, id: sema.LocalId) bool {
    const local = &c.varStack.items[id].inner.local;
    if (!local.isParam) return false;
    switch (local.rebound) {
        .no => return true,
        .yes => return false,
        .unknown => {},
    }
    const name = c.varStack.items[id].name();
    const decl_t = c.varStack.items[id].decl_t;
    const node = c.proc().node;
    // The target of a `&&B` whose `B` holds borrows can be rebound by any code that gets the borrow (`setq(b, &x)`,
    // `bb := b; bb.q = &x`): it is never taken as what the caller lent.
    if (holdsExBorrowOfBorrows(decl_t, 0)) {
        local.rebound = .yes;
        return false;
    }
    const rebound = cy.sema_move.replacesVar(name, node) or
        (!isBorrowType(decl_t) and decl_t.info.borrow_only and cy.sema_move.changesValue(.{ .name = name, .t = decl_t }, node));
    local.rebound = if (rebound) .yes else .no;
    return !rebound;
}

/// Whether a value of type `t` holds an exclusive borrow of a value that holds borrows (`&&B`, `W{b &&B}`, `?&&B`): code
/// that gets it can rebind the borrows behind it (`keptParam`).
fn holdsExBorrowOfBorrows(t: *cy.Type, depth: usize) bool {
    if (depth > 8) return t.info.borrow_only;
    if (!t.info.borrow_only) return false;
    switch (t.kind()) {
        .ex_borrow => return (t.getRefLikeChild() orelse return true).info.borrow_only,
        .borrow => return false,
        .struct_t => {
            for (t.fields() orelse return false) |f| {
                if (holdsExBorrowOfBorrows(f.type, depth + 1)) return true;
            }
            return false;
        },
        .option => return holdsExBorrowOfBorrows(t.cast(.option).child_t, depth + 1),
        .vector => return holdsExBorrowOfBorrows(t.cast(.vector).elem_t, depth + 1),
        .partial_vector => return holdsExBorrowOfBorrows(t.cast(.partial_vector).elem_t, depth + 1),
        .choice, .result => {
            for (t.cases() orelse return true) |case| {
                if (holdsExBorrowOfBorrows(case.payload_t, depth + 1)) return true;
            }
            return false;
        },
        else => return true,
    }
}

/// What a `scope` call is lent (`lentType`): a value of type `t`, which with `in_elems` can be in the elements of a list.
/// Then a list in it is an inner list (`holdsInnerList`).
const Lent = struct {
    t: *cy.Type,
    in_elems: bool = false,
};

/// What the value `lent` that a `scope` call is lent reaches: the place of a borrow, the target of a borrow value, the
/// elements of a span, or the value itself.
fn lentType(c: *cy.Chunk, lent: *ir.Expr) !?Lent {
    var arg = copiedFrom(c, lent);
    // An option of a borrow (`of(&hs.*[0])` for `scope h ?&H`).
    while (arg.code == .lift) arg = copiedFrom(c, arg.cast(.lift).child);
    if (arg.code == .address_of) {
        const place = arg.cast(.address_of).expr;
        // A place in an element of a list (`&hs.*[0]`, `&hs.*[0].h`) is lent with the lists in that element, which are
        // inner lists: the whole list is taken as lent.
        if (try elemListOf(c, place)) |list| {
            if (list.type.isInstanceOf(c.sema.slice_tmpl)) return .{ .t = list.type };
            // An element of a span (`&s[0]`, `&hs.*.span()[0]`) is one of a list.
            return .{ .t = elemType(list), .in_elems = true };
        }
        // A place behind a borrow (`&e.h` of `e := &es.*[0]`) can be in the elements of a list.
        return .{ .t = place.type, .in_elems = behindBorrow(place) or fieldOfBorrow(place) };
    }
    // The target of a borrow value (`vf(h)` of `h := &hs.*[0]`) can be an element of a list, and so can the elements of
    // a span (`vs(hs.*.span())`). A parameter itself (`shape(p)` of `p &P`, `self`) is left out: the caller that lends
    // it and a way to its list is checked, at compile time or with a mark.
    if (isBorrowType(arg.type)) return .{ .t = arg.type.getRefLikeChild() orelse return null, .in_elems = !isParamLocal(c, arg) };
    if (arg.type.isInstanceOf(c.sema.span_tmpl) or arg.type.isInstanceOf(c.sema.const_span_tmpl)) {
        return .{ .t = arg.type.sym().instance.?.params[0].asPtr(*cy.Type), .in_elems = true };
    }
    if (arg.type.kind() == .option) {
        const child = arg.type.cast(.option).child_t;
        if (isBorrowType(child)) return .{ .t = child.getRefLikeChild() orelse return null, .in_elems = !isParamLocal(c, arg) };
    }
    return .{ .t = arg.type };
}

/// Whether the types tell every list inside an element of a list in a value of type `t` (`holdsInnerList`,
/// `pointeeInInner`): no part of it is behind a borrow, a reference or a trait object, or in a map.
fn typesSeeLists(c: *cy.Chunk, t: *cy.Type, depth: usize) bool {
    if (depth > 8) return false;
    if (t.isInstanceOf(c.sema.slice_tmpl)) return typesSeeLists(c, t.sym().instance.?.params[0].asPtr(*cy.Type), depth + 1);
    switch (t.kind()) {
        .int, .float, .bool, .enum_t, .void => return true,
        .struct_t => {
            if (t.id() == bt.Str) return true;
            if (t.isInstanceOf(c.sema.map_tmpl) or t.isInstanceOf(c.sema.hash_map_tmpl)) return false;
            for (t.fields() orelse return false) |f| {
                if (!typesSeeLists(c, f.type, depth + 1)) return false;
            }
            return true;
        },
        .vector => return typesSeeLists(c, t.cast(.vector).elem_t, depth + 1),
        .partial_vector => return typesSeeLists(c, t.cast(.partial_vector).elem_t, depth + 1),
        .option => return typesSeeLists(c, t.cast(.option).child_t, depth + 1),
        .choice, .result => {
            for (t.cases().?) |case| {
                if (!typesSeeLists(c, case.payload_t, depth + 1)) return false;
            }
            return true;
        },
        else => return false,
    }
}

/// The list whose element the place `place` is, or is in (`hs.*` of `hs.*[0].h`), or null.
fn elemListOf(c: *cy.Chunk, place: *ir.Expr) !?*ir.Expr {
    var cur = place;
    var n: usize = 0;
    while (n < 64) : (n += 1) {
        switch (cur.code) {
            .field => cur = cur.cast(.field).rec,
            .unwrap_nz => cur = cur.cast(.unwrap_nz).option,
            .unwrap_addr => cur = cur.cast(.unwrap_addr).choice,
            .address_of => cur = cur.cast(.address_of).expr,
            .deref => {
                const inner = cur.cast(.deref).expr;
                if (inner.code != .call) return null;
                const slice = (try sliceOfElem(c, inner.cast(.call))) orelse return null;
                if (slice.type.kind() == .vector or slice.type.kind() == .partial_vector) {
                    cur = slice;
                    continue;
                }
                const t = slice.type;
                if (!t.isInstanceOf(c.sema.slice_tmpl) and !t.isInstanceOf(c.sema.span_tmpl) and !t.isInstanceOf(c.sema.const_span_tmpl)) return null;
                return slice;
            },
            else => return null,
        }
    }
    return null;
}

/// Whether a borrow or a span in the type `t` of a local can point into the buffer of a list inside an element of a
/// list in `lent_t`: what it points to is an element of such an inner list or in one (`pointeeInInner`). A borrow of a
/// trait object can point anywhere, since what it points to is not known, and a mark cannot read it (`skipPart`).
fn pointsIntoInner(c: *cy.Chunk, t: *cy.Type, lent_t: Lent, depth: usize) bool {
    if (depth > 8) return false;
    if (t.kind() == .borrow_trait) return dynInInner(c, lent_t.t, t.cast(.borrow_trait).generic, 0, lent_t.in_elems);
    if (t.kind() == .borrow or t.kind() == .ex_borrow) {
        const child = t.getRefLikeChild() orelse return false;
        return pointeeInInner(c, lent_t.t, child, 0, lent_t.in_elems);
    }
    if (t.isInstanceOf(c.sema.span_tmpl) or t.isInstanceOf(c.sema.const_span_tmpl)) {
        return pointeeInInner(c, lent_t.t, t.sym().instance.?.params[0].asPtr(*cy.Type), 0, lent_t.in_elems);
    }
    switch (t.kind()) {
        .struct_t => {
            if (builtinStruct(c, t)) return false;
            for (t.fields() orelse return false) |f| {
                if (pointsIntoInner(c, f.type, lent_t, depth + 1)) return true;
            }
            return false;
        },
        .option => return pointsIntoInner(c, t.cast(.option).child_t, lent_t, depth + 1),
        .choice, .result => {
            for (t.cases().?) |case| {
                if (pointsIntoInner(c, case.payload_t, lent_t, depth + 1)) return true;
            }
            return false;
        },
        .vector => return pointsIntoInner(c, t.cast(.vector).elem_t, lent_t, depth + 1),
        .partial_vector => return pointsIntoInner(c, t.cast(.partial_vector).elem_t, lent_t, depth + 1),
        else => return false,
    }
}

/// Whether a value of the type `p` can be an element of a list inside an element of a list in `t`, or in one.
fn pointeeInInner(c: *cy.Chunk, t: *cy.Type, p: *cy.Type, depth: usize, in_elems: bool) bool {
    if (depth > 8) return false;
    if (t.isInstanceOf(c.sema.slice_tmpl)) {
        const elem = t.sym().instance.?.params[0].asPtr(*cy.Type);
        if (in_elems and (elem.id() == p.id() or mayHold(c, elem, p, 0))) return true;
        return pointeeInInner(c, elem, p, depth + 1, true);
    }
    switch (t.kind()) {
        .struct_t => {
            if (builtinStruct(c, t)) return false;
            for (t.fields() orelse return false) |f| {
                if (pointeeInInner(c, f.type, p, depth + 1, in_elems)) return true;
            }
            return false;
        },
        .vector => return pointeeInInner(c, t.cast(.vector).elem_t, p, depth + 1, in_elems),
        .partial_vector => return pointeeInInner(c, t.cast(.partial_vector).elem_t, p, depth + 1, in_elems),
        .option => return pointeeInInner(c, t.cast(.option).child_t, p, depth + 1, in_elems),
        .borrow, .ex_borrow => return pointeeInInner(c, t.getRefLikeChild() orelse return true, p, depth + 1, true),
        .choice, .result => {
            for (t.cases().?) |case| {
                if (pointeeInInner(c, case.payload_t, p, depth + 1, in_elems)) return true;
            }
            return false;
        },
        else => return false,
    }
}

/// `pointeeInInner` for a borrow of a trait object: whether an element of a list inside the elements of a list in `t`
/// implements `trait`, or holds a value that does (`&o.*[1][0]` as `&Dyn[Sh]` for `o &[][]Sq`).
fn dynInInner(c: *cy.Chunk, t: *cy.Type, trait: *cy.types.GenericTrait, depth: usize, in_elems: bool) bool {
    if (depth > 8) return true;
    if (t.isInstanceOf(c.sema.slice_tmpl)) {
        const elem = t.sym().instance.?.params[0].asPtr(*cy.Type);
        if (in_elems and holdsImpl(c, elem, trait, 0)) return true;
        return dynInInner(c, elem, trait, depth + 1, true);
    }
    switch (t.kind()) {
        .struct_t => {
            if (builtinStruct(c, t)) return false;
            for (t.fields() orelse return false) |f| {
                if (dynInInner(c, f.type, trait, depth + 1, in_elems)) return true;
            }
            return false;
        },
        .vector => return dynInInner(c, t.cast(.vector).elem_t, trait, depth + 1, in_elems),
        .partial_vector => return dynInInner(c, t.cast(.partial_vector).elem_t, trait, depth + 1, in_elems),
        .option => return dynInInner(c, t.cast(.option).child_t, trait, depth + 1, in_elems),
        .borrow, .ex_borrow => return dynInInner(c, t.getRefLikeChild() orelse return true, trait, depth + 1, true),
        .choice, .result => {
            for (t.cases().?) |case| {
                if (dynInInner(c, case.payload_t, trait, depth + 1, in_elems)) return true;
            }
            return false;
        },
        else => return false,
    }
}

/// Whether a value of type `t` implements `trait` or holds in place a value that does.
fn holdsImpl(c: *cy.Chunk, t: *cy.Type, trait: *cy.types.GenericTrait, depth: usize) bool {
    if (depth > 8) return true;
    if (t.implementsTrait(trait)) return true;
    switch (t.kind()) {
        .struct_t => {
            if (builtinStruct(c, t)) return false;
            for (t.fields() orelse return false) |f| {
                if (holdsImpl(c, f.type, trait, depth + 1)) return true;
            }
            return false;
        },
        .vector => return holdsImpl(c, t.cast(.vector).elem_t, trait, depth + 1),
        .partial_vector => return holdsImpl(c, t.cast(.partial_vector).elem_t, trait, depth + 1),
        .option => return holdsImpl(c, t.cast(.option).child_t, trait, depth + 1),
        .choice, .result => {
            for (t.cases().?) |case| {
                if (holdsImpl(c, case.payload_t, trait, depth + 1)) return true;
            }
            return false;
        },
        else => return false,
    }
}

/// Whether the type `t` holds in place a list inside the elements of a list (`[][]int`, `[][]str`, `[]R` of
/// `R{xs []int}`), when `in_elems` tells that `t` is in the elements of one.
fn holdsInnerList(c: *cy.Chunk, t: *cy.Type, depth: usize, in_elems: bool) bool {
    if (depth > 8) return false;
    if (t.isInstanceOf(c.sema.slice_tmpl)) {
        if (in_elems) return true;
        return holdsInnerList(c, t.sym().instance.?.params[0].asPtr(*cy.Type), depth + 1, true);
    }
    switch (t.kind()) {
        .struct_t => {
            if (builtinStruct(c, t)) return false;
            for (t.fields() orelse return false) |f| {
                if (holdsInnerList(c, f.type, depth + 1, in_elems)) return true;
            }
            return false;
        },
        .vector => return holdsInnerList(c, t.cast(.vector).elem_t, depth + 1, in_elems),
        .partial_vector => return holdsInnerList(c, t.cast(.partial_vector).elem_t, depth + 1, in_elems),
        .option => return holdsInnerList(c, t.cast(.option).child_t, depth + 1, in_elems),
        // The target of a borrow in the value can be an element of a list (`WH{h: &hs.*[0]}`, N-370).
        .borrow, .ex_borrow => return holdsInnerList(c, t.getRefLikeChild() orelse return false, depth + 1, true),
        .choice, .result => {
            for (t.cases().?) |case| {
                if (holdsInnerList(c, case.payload_t, depth + 1, in_elems)) return true;
            }
            return false;
        },
        else => return false,
    }
}

/// Whether `expr` is a slice or a span whose elements own no memory, as `plainSliceUnder` marks them.
fn plainSpanLike(c: *cy.Chunk, expr: *ir.Expr) bool {
    const t = expr.type;
    if (!t.isInstanceOf(c.sema.slice_tmpl) and !t.isInstanceOf(c.sema.span_tmpl) and !t.isInstanceOf(c.sema.const_span_tmpl)) return false;
    return !elemType(expr).isManaged();
}

/// Whether `expr` is a call of a `scope` function of the program, or of a method of a trait that returns a borrow.
fn programScopeCall(c: *cy.Chunk, expr: *ir.Expr) bool {
    // A method of a trait that returns a borrow returns into its receiver or its `scope` parameter.
    if (expr.code == .call_trait) return expr.type.info.borrow_only;
    if (expr.code != .call) return false;
    const call = expr.cast(.call);
    return definedByProgram(c, call.func) and call.func.sig.scope_param_idx != cy.NullU8;
}

/// `holdSliceBuffers` for a place in the buffer of a slice of plain data inside an element of a list
/// (`plainSliceOfPlace`): marks the elements of that slice as long as the local keeps the borrow. Only the release of
/// the buffer checks the mark (`check_free` in `core.cy`), since a write of plain data is not checked (N-239).
fn holdPlainElems(c: *cy.Chunk, p: AliasPending, place: BorrowedPlace, cur: *ir.Expr, writes: usize,
    hold_slot: ?sema.LocalId, unslotted: bool, group: *std.ArrayListUnmanaged(SlotRange), would_mark: *bool) !void {
    // A place in its elements, or the slice itself lent to a call that can return into them (`s := o.*[1].span()`,
    // `first(&o.*[1])`).
    const slice = (try plainSliceOfPlace(c, cur)) orelse
        (if (place.lent_to != null and try plainListSlice(c, cur)) cur else null) orelse return;
    const readable = slicePath(c, slice, null) and liveSlicePath(c, slice) and slicePath(c, slice, writes) and !rootWritten(c, slice, writes);
    // A path that cannot be read again (`&o.*[k + 1][0]`, a branch, an index that the statement changes) is marked
    // through the borrow that the local holds, which points into the buffer: the release checks the marks in it.
    const target = if (readable or c.alias_mark_sink != null) null else keptTarget(c, p, place.place);
    if (!readable and target == null) {
        if (p.fiber) return reportFiberBorrow(c, place.node);
        return c.reportErrorFmt("`{}` borrows into the elements of a list inside an element of another list, and the inner list cannot be found again after the statement, so the borrow cannot be checked while a local keeps it. Compute the index or the list in a statement before this one.", &.{v(placeText(c, place.node))}, place.node);
    }
    const guarded = c.alias_mark_sink == null and condUsable(c, place.cond);
    if (unslotted) {
        would_mark.* = true;
        return;
    }
    if (c.alias_mark_sink != null) {
        _ = try markSliceBuffer(c, slice, place.ex, true, true, place.node, null);
        return;
    }
    var range = if (target) |t| try rangeArgs(c, t, place.node) else try sliceBufferArgs(c, slice, true, place.node);
    if (guarded) range = try guardRange(c, range, place.cond, hold_slot != null, place.node);
    if (hold_slot != null) {
        try group.append(c.alloc, .{ .range = range, .ex = place.ex, .node = place.node });
        return;
    }
    const first: sema.LocalId = @intCast(c.varStack.items.len);
    _ = try markRange(c, range, place.ex, true, place.node, null);
    try c.alias_holds.append(c.alloc, .{ .owner = p.owner, .first = first, .end = @intCast(c.varStack.items.len) });
    try c.alias_slice_marks.append(c.alloc, .{ .holder = p.target, .first = first, .end = @intCast(c.varStack.items.len) });
}

/// `holdSliceBuffers` for a local span of the elements of a managed slice inside an element of another list
/// (`s := o.*[1].span()`). Marking the elements would make a write through the span panic (`spanOfElems`), so the mark
/// covers the count in the header of the buffer, which only a release or a move of the buffer checks (`check_free` in
/// `core.cy`, N-369).
fn holdSliceHeader(c: *cy.Chunk, p: AliasPending, place: BorrowedPlace, slice: *ir.Expr, writes: usize,
    hold_slot: ?sema.LocalId, unslotted: bool, group: *std.ArrayListUnmanaged(SlotRange), would_mark: *bool) !void {
    if (c.alias_mark_sink != null) return;
    const readable = slicePath(c, slice, null) and liveSlicePath(c, slice) and slicePath(c, slice, writes) and !rootWritten(c, slice, writes);
    // A path that cannot be read again (`hh.elems()[0].tags.span()`) cannot tell where the header is. The span that the
    // local holds marks its elements instead, so a write through the span itself panics too.
    const span_local: ?*ir.Expr = if (readable or p.target == cy.NullId) null else blk: {
        const t = c.varStack.items[p.target].decl_t;
        if (!t.isInstanceOf(c.sema.span_tmpl) and !t.isInstanceOf(c.sema.const_span_tmpl)) break :blk null;
        break :blk try c.ir.newExpr(.local, t, place.node, .{ .id = p.target_ir });
    };
    if (!readable and span_local == null) {
        return c.reportErrorFmt("`{}` borrows into the elements of a list inside an element of another list, and the inner list cannot be found again after the statement, so the borrow cannot be checked while a local keeps it. Compute the index or the list in a statement before this one.", &.{v(placeText(c, place.node))}, place.node);
    }
    if (unslotted) {
        would_mark.* = true;
        return;
    }
    if (span_local) |s| {
        var range = try sliceBufferArgs(c, s, false, place.node);
        if (condUsable(c, place.cond)) range = try guardRange(c, range, place.cond, hold_slot != null, place.node);
        if (hold_slot != null) {
            try group.append(c.alloc, .{ .range = range, .ex = false, .node = place.node });
            return;
        }
        const first: sema.LocalId = @intCast(c.varStack.items.len);
        _ = try markRange(c, range, false, true, place.node, null);
        try c.alias_holds.append(c.alloc, .{ .owner = p.owner, .first = first, .end = @intCast(c.varStack.items.len) });
        try c.alias_slice_marks.append(c.alloc, .{ .holder = p.target, .first = first, .end = @intCast(c.varStack.items.len) });
        return;
    }
    const fields = slice.type.fields().?;
    const buf_idx: u8 = for (fields, 0..) |f, i| {
        if (std.mem.eql(u8, f.sym.head.name(), "buf")) break @intCast(i);
    } else return error.Unexpected;
    const rec = try clonePathHere(c, slice, true);
    const buf = try c.ir.newExpr(.field, fields[buf_idx].type, place.node, .{ .rec = rec, .idx = buf_idx });
    const buf_addr = (try sema_expr.sema_bitcast_nocheck(c, sema.ExprResult.init2(buf), c.sema.i64_t, place.node)).ir;
    const eight = try sema_lit.semaConst(c, 8, c.sema.i64_t, place.node);
    const addr = try c.ir.newExpr(.add, c.sema.i64_t, place.node, .{ .left = buf_addr, .right = eight.ir });
    const size = try sema_lit.semaConst(c, 8, c.sema.i64_t, place.node);
    var range: [2]*ir.Expr = .{ addr, size.ir };
    if (condUsable(c, place.cond)) range = try guardRange(c, range, place.cond, hold_slot != null, place.node);
    if (hold_slot != null) {
        try group.append(c.alloc, .{ .range = range, .ex = false, .node = place.node });
        return;
    }
    const first: sema.LocalId = @intCast(c.varStack.items.len);
    _ = try markRange(c, range, false, true, place.node, null);
    try c.alias_holds.append(c.alloc, .{ .owner = p.owner, .first = first, .end = @intCast(c.varStack.items.len) });
    try c.alias_slice_marks.append(c.alloc, .{ .holder = p.target, .first = first, .end = @intCast(c.varStack.items.len) });
}

/// The target of the borrow that the local of `p` holds (`r.*` of `r := &o.*[k][0]`), when the local is that borrow of
/// `place` or of a place in it, which the mark of `holdPlainElems` can read instead of the path. Null for a local that
/// holds the borrow inside another value (`W{p: &o.*[k][0]}`).
fn keptTarget(c: *cy.Chunk, p: AliasPending, place: *ir.Expr) ?*ir.Expr {
    if (p.target == cy.NullId) return null;
    const t = c.varStack.items[p.target].decl_t;
    if (t.kind() != .borrow and t.kind() != .ex_borrow) return null;
    const child = t.getRefLikeChild() orelse return null;
    if (child.size() == 0 or (child.id() != place.type.id() and !mayHold(c, place.type, child, 0))) return null;
    const ref = c.ir.newExpr(.local, t, place.node, .{ .id = p.target_ir }) catch return null;
    return c.ir.newExpr(.deref, child, place.node, .{ .expr = ref }) catch return null;
}

/// What to mark for the value `arg` that a `scope` call is lent (`&w`, `&arr`, `a` of `a &[2]C`, `self`), when the value
/// holds a vector whose elements hold a case: the value itself, whose path the mark reads again. The call can return a
/// borrow into a payload of such an element (`&self.arr[0].!s`), which a span of the vector could reorder (N-367).
fn vectorOwnerTarget(c: *cy.Chunk, arg_: *ir.Expr) !?*ir.Expr {
    var arg = copiedFrom(c, arg_);
    if (arg.code == .trait) arg = arg.cast(.trait).ref;
    const place = if (arg.code == .address_of) arg.cast(.address_of).expr else if (isBorrowType(arg.type) and (arg.code == .local or arg.code == .field or arg.code == .deref))
        try c.ir.newExpr(.deref, arg.type.getRefLikeChild() orelse return null, arg.node, .{ .expr = arg })
    else if (arg.type.kind() == .vector or arg.type.kind() == .partial_vector or arg.type.kind() == .struct_t)
        arg
    else
        return null;
    return vectorOwnerOfPlace(c, place);
}

/// `vectorOwnerTarget` for the place of the value.
fn vectorOwnerOfPlace(c: *cy.Chunk, place: *ir.Expr) ?*ir.Expr {
    if (!holdsCaseVector(c, place.type, 0)) return null;
    return vectorMarkAt(c, place, place);
}

/// Adds to `out` what to mark for the value `arg` that a `scope` call is lent: the value itself when it holds a vector
/// of case elements in place (`vectorOwnerTarget`), and the targets of the borrows that its fields hold when they do
/// (`q.a.*` of `a &[2]C`), which the call can return into too (N-367).
fn collectVectorOwners(c: *cy.Chunk, arg_: *ir.Expr, node: *ast.Node, out: *std.ArrayListUnmanaged(BorrowedPlace)) !void {
    var arg = copiedFrom(c, arg_);
    if (arg.code == .trait) arg = arg.cast(.trait).ref;
    if (arg.code == .init) {
        // A literal given by value: the borrows in it (`f(Q{a: &arr})`).
        const init = arg.cast(.init);
        for (init.args[0..init.nargs]) |part| {
            if (part.type.info.borrow_only) try collectVectorOwners(c, part, node, out);
        }
        return;
    }
    if (try vectorOwnerTarget(c, arg)) |owner| {
        try out.append(c.alloc, .{ .place = owner, .ex = false, .node = node, .slice = true, .vec = true, .elems = true });
    }
    const place = if (arg.code == .address_of) arg.cast(.address_of).expr else if (isBorrowType(arg.type) and (arg.code == .local or arg.code == .field or arg.code == .deref))
        try c.ir.newExpr(.deref, arg.type.getRefLikeChild() orelse return, arg.node, .{ .expr = arg })
    else if (arg.type.kind() == .struct_t)
        arg
    else
        return;
    try collectBorrowedVectors(c, place, node, out, 0);
}

/// `collectVectorOwners` for the borrows in the fields of the struct at `place`.
fn collectBorrowedVectors(c: *cy.Chunk, place: *ir.Expr, node: *ast.Node, out: *std.ArrayListUnmanaged(BorrowedPlace), depth: usize) !void {
    if (depth > 8 or place.type.kind() != .struct_t or builtinStruct(c, place.type)) return;
    const fields = place.type.fields() orelse return;
    for (fields, 0..) |f, i| {
        if (!f.type.info.borrow_only) continue;
        const field = try c.ir.newExpr(.field, f.type, node, .{ .rec = place, .idx = @intCast(i) });
        if (isBorrowType(f.type)) {
            const target = try c.ir.newExpr(.deref, f.type.getRefLikeChild() orelse continue, node, .{ .expr = field });
            if (vectorOwnerOfPlace(c, target)) |owner| {
                try out.append(c.alloc, .{ .place = owner, .ex = false, .node = node, .slice = true, .vec = true, .elems = true });
            }
            try collectBorrowedVectors(c, target, node, out, depth + 1);
        } else try collectBorrowedVectors(c, field, node, out, depth + 1);
    }
}

/// Whether a value of type `t` holds, in place, a vector whose elements hold a case that the program can borrow into
/// (`caseInPlace`).
fn holdsCaseVector(c: *cy.Chunk, t: *cy.Type, depth: usize) bool {
    if (depth > 16) return false;
    switch (t.kind()) {
        .vector, .partial_vector => {
            const elem_t = if (t.kind() == .vector) t.cast(.vector).elem_t else t.cast(.partial_vector).elem_t;
            return caseInPlace(c, elem_t, 0) or holdsCaseVector(c, elem_t, depth + 1);
        },
        .struct_t => {
            if (builtinStruct(c, t)) return false;
            const fields = t.fields() orelse return false;
            for (fields) |f| {
                if (holdsCaseVector(c, f.type, depth + 1)) return true;
            }
            return false;
        },
        else => return false,
    }
}

/// Whether a value of type `t` holds in place an option, a choice or a result whose payload the program can borrow
/// (`Type.holdsUnsafeCase`), not counting the private fields of builtin types (the `?^RawBuffer` of a list), which no
/// borrow of the program reaches.
fn caseInPlace(c: *cy.Chunk, t: *cy.Type, depth: usize) bool {
    if (depth > 16) return true;
    switch (t.kind()) {
        .choice, .c_union, .option, .result => return t.holdsUnsafeCase(0),
        .struct_t => {
            if (builtinStruct(c, t)) return false;
            const fields = t.fields() orelse return false;
            for (fields) |f| {
                if (caseInPlace(c, f.type, depth + 1)) return true;
            }
            return false;
        },
        .vector => return caseInPlace(c, t.cast(.vector).elem_t, depth + 1),
        .partial_vector => return caseInPlace(c, t.cast(.partial_vector).elem_t, depth + 1),
        else => return false,
    }
}

/// Whether the struct type `t` is a builtin whose option field is private (`-buf` of `str` and `Slice`). Another builtin
/// with public fields holds what the program puts there (`Pair[C, int]`).
fn builtinStruct(c: *cy.Chunk, t: *cy.Type) bool {
    return t.id() == bt.Str or t.isInstanceOf(c.sema.slice_tmpl);
}

/// `holdSliceBuffers` for a place in a case element of a vector (`BorrowedPlace.vec`): marks that element, or the vector
/// for a computed index (`vectorElemPlace`), as long as the local keeps the borrow (N-366).
fn holdVectorElem(c: *cy.Chunk, p: AliasPending, place: BorrowedPlace, cur: *ir.Expr, writes: usize,
    hold_slot: ?sema.LocalId, unslotted: bool, group: *std.ArrayListUnmanaged(SlotRange), would_mark: *bool) !void {
    // A value that a `scope` call is lent is marked whole (`vectorOwnerTarget`).
    const target = (if (place.elems) vectorOwnerOfPlace(c, cur) else vectorElemPlace(c, cur)) orelse return;
    if (!slicePath(c, target, null) or !liveSlicePath(c, target)) {
        return c.reportErrorFmt("`{}` borrows into a case element of a vector that cannot be found again after the statement, so the borrow cannot be checked while a local keeps it. Keep the vector in a local first.", &.{v(placeText(c, place.node))}, place.node);
    }
    if (rootWritten(c, target, writes)) {
        return c.reportErrorFmt("`{}` keeps a borrow into a case element of a vector that `{}` reaches, which the same statement changes, so the vector cannot be checked after it. Change `{}` in another statement.", &.{v(keeperName(c, p, place.node)), v(rootName(c, target)), v(rootName(c, target))}, place.node);
    }
    // The path of a branch that did not run is read too, which its constant indexes keep in the vector.
    const guarded = c.alias_mark_sink == null and condUsable(c, place.cond);
    if (unslotted) {
        would_mark.* = true;
        return;
    }
    if (c.alias_mark_sink != null) {
        _ = try mark(c, target, place.ex, place.node, null);
        return;
    }
    var range = try rangeArgs(c, target, place.node);
    if (guarded) range = try guardRange(c, range, place.cond, hold_slot != null, place.node);
    if (hold_slot != null) {
        try group.append(c.alloc, .{ .range = range, .ex = place.ex, .node = place.node });
        return;
    }
    const first: sema.LocalId = @intCast(c.varStack.items.len);
    _ = try markRange(c, range, place.ex, true, place.node, null);
    try c.alias_holds.append(c.alloc, .{ .owner = p.owner, .first = first, .end = @intCast(c.varStack.items.len) });
    try c.alias_slice_marks.append(c.alloc, .{ .holder = p.target, .first = first, .end = @intCast(c.varStack.items.len) });
}

/// Adds to `out` the places in the elements of a managed slice that the value `expr` borrows. The value is followed as
/// in `collectPlaces`, but the other places behind a reference are left out.
fn collectSlicePlaces(c: *cy.Chunk, expr: *ir.Expr, out: *std.ArrayListUnmanaged(BorrowedPlace)) !void {
    switch (expr.code) {
        .address_of => {
            const place = expr.cast(.address_of).expr;
            // For an element of the span that a `scope` call returned (`&items(&rs)[0]`), add what the call borrows.
            if (tempCallUnder(c, place)) |call| {
                if (c.alias_note_keeps) try noteScopeKeep(c, call, false);
                try collectSlicePlaces(c, call, out);
            }
            const ex = expr.type.kind() == .ex_borrow;
            if ((try sliceOfPlace(c, place)) == null) {
                // An element of a slice of plain data behind a borrow local (`&q.*[0]` of `q := &o.*[1]`, N-239).
                if (vectorElemPlace(c, place) == null) {
                    if ((try plainSliceOfPlace(c, place)) == null) return;
                    return out.append(c.alloc, .{ .place = place, .ex = ex, .node = expr.node, .slice = true });
                }
                return out.append(c.alloc, .{ .place = place, .ex = ex, .node = expr.node, .slice = true, .vec = true });
            }
            try out.append(c.alloc, .{ .place = place, .ex = ex, .node = expr.node, .slice = true });
        },
        .init => {
            const init = expr.cast(.init);
            for (init.args[0..init.nargs]) |arg| try collectSlicePlaces(c, arg, out);
        },
        .init_case => try collectSlicePlaces(c, expr.cast(.init_case).child, out),
        .lift => try collectSlicePlaces(c, expr.cast(.lift).child, out),
        // A borrow upcast to a trait object (`var d &Dyn[Sh] = &q.*[0]`) points where the borrow does (N-372).
        .trait => try collectSlicePlaces(c, expr.cast(.trait).ref, out),
        // A borrow read out of what a `scope` call returned (`pick(&rs)!`, `mk(&rs).p`).
        .field, .deref, .unwrap_nz, .case, .local => if (expr.type.info.borrow_only) {
            if (tempCallUnder(c, expr)) |call| try collectSlicePlaces(c, call, out);
        },
        .call_trait => {
            if (c.alias_note_keeps and expr.type.info.borrow_only) try noteScopeKeep(c, expr, isMarkedSpan(c, expr.type));
            // A `scope` parameter of the method other than the receiver (`d.it(&e)` of `fn it(scope e &E)`, N-339).
            const call = expr.cast(.call_trait);
            if (call.scope_idx != cy.NullU8 and call.scope_idx < call.nargs) {
                try collectSlicePlaces(c, call.args[call.scope_idx], out);
                try collectArgSlices(c, call.args[call.scope_idx], expr.type, out);
                try collectBorrowLocalSlice(c, call.args[call.scope_idx], expr, out);
                // A vector of case elements in the value lent (N-367), as for a `.call`.
                if (expr.type.info.borrow_only and !isMarkedSpan(c, expr.type)) try collectVectorOwners(c, call.args[call.scope_idx], expr.node, out);
                if (c.alias_branch_places) {
                    try checkBranchArgLists(c, call.args[call.scope_idx]);
                    try collectBranchPlaces(c, copiedFrom(c, call.args[call.scope_idx]), false, expr.node, out);
                    try collectBranchArgSlices(c, copiedFrom(c, call.args[call.scope_idx]), expr.type, c.alias_keep_places, out);
                }
            }
        },
        .call => {
            // The receiver of a `scope` call (`xs[0].first()`), and a conversion to an option.
            const call = expr.cast(.call);
            const idx = call.func.sig.scope_param_idx;
            if (idx != cy.NullU8 and idx < call.numArgs) {
                // A span that a local keeps as it is marks the buffer it points into when a later statement borrows
                // through it. Its list needs only its owner marked (`ScopeKeep.exact_span`).
                if (c.alias_note_keeps and expr.type.info.borrow_only) try noteScopeKeep(c, expr, isMarkedSpan(c, expr.type));
                // The outermost call is kept for the lists lent to an inner one too (`first(id(gp))`): its chain holds
                // every call on the way (`appendChain`). A builtin has none, and the list is then refused (N-352).
                const lent_start = out.items.len;
                try collectSlicePlaces(c, call.args[idx], out);
                try collectArgSlices(c, call.args[idx], expr.type, out);
                try collectBorrowLocalSlice(c, call.args[idx], expr, out);
                // A vector of case elements in the value lent to a function of the program (`w.first()` of
                // `&self.arr[0].!s`, N-367). A builtin (`arr[..]`) checks the marks itself, and so does a span of such
                // elements that the function returns (`isMarkedSpan`): a borrow through it is marked where it is taken.
                if (expr.type.info.borrow_only and scopeCalleeOf(c, expr) != null and !isMarkedSpan(c, expr.type)) {
                    try collectVectorOwners(c, call.args[idx], expr.node, out);
                }
                for (out.items[lent_start..]) |*lent| lent.lent_to = expr;
                // A branch expression as the argument (`first(if (k == 0) &a else &b)`, N-336), for a local that keeps
                // the result: the marks read the paths of the branch that ran (`holdSliceBuffers`).
                if (c.alias_branch_places) {
                    try checkBranchArgLists(c, call.args[idx]);
                    try collectBranchPlaces(c, copiedFrom(c, call.args[idx]), false, expr.node, out);
                    try collectBranchArgSlices(c, copiedFrom(c, call.args[idx]), expr.type, c.alias_keep_places, out);
                }
            }
            if (call.numArgs == 1 and call.args[0].code == .init and call.args[0].type.kind() == .option) {
                try collectSlicePlaces(c, call.args[0], out);
            }
        },
        else => {},
    }
}

/// The function that a `scope` call runs: a named function, or a method of a trait, whose implementations are known only
/// once every body is checked.
pub const ScopeCallee = union(enum) {
    func: *cy.Func,
    trait: TraitMethod,
};

pub const TraitMethod = struct { trait: *cy.types.GenericTrait, idx: u32 };

/// `from` returns what a call of `to` returns, or a borrow into its memory (`Func.scope.inner`).
pub const ScopeEdge = struct {
    from: *cy.Func,
    /// The call whose result `from` returns or borrows into, and the `scope` calls whose results its argument is, as a
    /// range of `Compiler.scope_chain` (`it0(id(self.e0()))`).
    chain: [2]u32,
    /// `from` borrows into the memory of the result (`&g(&self)[0].kids.span()`), not only returns it.
    through: bool,
    /// The level of what `from` returns when the result of the chain is in an element of a list (`Func.scope.elem`):
    /// the lists inside the result on the way are then unmarked (`&self.e0().items[0]`, N-330).
    elem_level: InnerLevel = .none,
    /// The outermost call is lent a borrow that `from` reads out of an option or a case (`dd(h.od.?)`), or such an
    /// option (`d3(h.op)`): what it returns is behind that borrow (`Func.scope.case_ref`, N-365).
    arg_case: bool = false,
    /// The outermost call is lent the option that is the `scope` parameter of `from` itself (`d3(p)`).
    arg_param: bool = false,
    /// The outermost call is lent a borrow that `from` reads out of the payload of its own option parameter (`dd(p.?)`).
    arg_param_payload: bool = false,
};

/// A `scope` call of a chain (`ScopeEdge.chain`). `direct`: its argument is the result of the next call itself, not a
/// place further inside it.
pub const ChainItem = struct {
    callee: ScopeCallee,
    direct: bool,
    /// The chain goes on past the calls that `appendChain` follows: nothing is known of the rest.
    truncated: bool = false,
    /// The call is lent an option or a case whose payload it does not follow (`casePlaceArg`).
    case_place_arg: bool = false,
};

/// A local or a loop keeps what a chain of `scope` calls returns, or a borrow into its memory (`Compiler.scope_keeps`).
pub const ScopeKeep = struct {
    chunk: *cy.Chunk,
    node: *ast.Node,
    chain: [2]u32,
    /// The kept value is the span that the call returns, as it is: a borrow through it in a later statement marks its
    /// buffer, so only the owner of that buffer has to be marked (`Func.scope.inner_deep`).
    exact_span: bool,
    /// A call takes the value as an argument (`show(t.g())`), which marks the same lists as a local (N-353).
    arg: bool = false,
    /// The `scope` call in a branch whose value a local keeps (`hod(&h) ?else &e`). Only what it returns out of an option
    /// or a case is checked here (N-365); the branch marks what its argument lends (`collectBranchArgSlices2`).
    branch_call: ?*ast.Node = null,
    /// The call is lent a list that cannot be found again after the statement (`cnt(gp)` for `gp ^P`). The local is
    /// rejected if the call can return a borrow into its elements (N-352).
    unfound: bool = false,
    /// The local marks what the value points to (`holdScopeResult`), which covers a list inside an element that no call
    /// of the chain marks (`idi(&g.g0().ns[0])`, N-343).
    value_marked: bool = false,
};

/// Records in `Compiler.scope_chain` the `scope` call `call` and those whose results its argument is or borrows into
/// (`it0(id(h.e0()))`, `h.e0().sub()`). A builtin between them (`h.e0s()[0]`) passes a place further inside.
fn appendChain(c: *cy.Chunk, call: *ir.Expr) ![2]u32 {
    const chain = &c.compiler.scope_chain;
    const start: u32 = @intCast(chain.items.len);
    var cur = call;
    var direct = true;
    var n: usize = 0;
    while (true) : (n += 1) {
        if (n == 256) {
            if (chain.items.len > start) chain.items[chain.items.len - 1].truncated = true;
            break;
        }
        if (scopeCalleeOf(c, cur)) |callee| {
            if (chain.items.len > start) chain.items[chain.items.len - 1].direct = direct;
            try chain.append(c.alloc, .{ .callee = callee, .direct = true, .case_place_arg = casePlaceArg(c, cur) });
            direct = true;
        } else if (chain.items.len > start) {
            direct = false;
        }
        const arg = scopeArgOf(cur) orelse break;
        const in = scopeCallIn(c, arg) orelse break;
        if (!in.direct) direct = false;
        cur = in.call;
    }
    return .{ start, @intCast(chain.items.len) };
}

const ChainState = struct {
    elem: bool,
    inner: bool,
    deep: bool,
    /// `Func.scope.case_ref` and `Func.scope.case_inner` of the chain: a call lent a place behind a borrow that the
    /// inner call read out of an option or a case, which returns into a list there, returns into an unmarked list.
    case_ref: bool = false,
    case_inner: bool = false,
};

/// What the outermost call of `chain` can return (`Func.scope.inner` and the others), folded from the innermost call
/// out. A call lent what another returned into an element of a list is lent lists inside that element, which no call
/// marks (N-330). Its result is in the memory of the other result, so an inner one makes it deep.
fn chainState(compiler: *cy.Compiler, chain: [2]u32) ChainState {
    const items = compiler.scope_chain.items[chain[0]..chain[1]];
    if (items.len == 0) return .{ .elem = false, .inner = false, .deep = false };
    if (items[items.len - 1].truncated) return .{ .elem = true, .inner = true, .deep = true, .case_ref = true, .case_inner = true };
    const last = items[items.len - 1].callee;
    var s: ChainState = .{
        .elem = calleeFlag(compiler, last, .elem),
        .inner = calleeFlag(compiler, last, .inner),
        .deep = calleeFlag(compiler, last, .deep),
        .case_ref = calleeFlag(compiler, last, .case_ref) or (items[items.len - 1].case_place_arg and calleeFlag(compiler, last, .case_param_ref)),
        .case_inner = calleeFlag(compiler, last, .case_inner) or (items[items.len - 1].case_place_arg and calleeFlag(compiler, last, .case_param)),
    };
    var i = items.len - 1;
    while (i > 0) {
        i -= 1;
        const it = items[i];
        const elem = calleeFlag(compiler, it.callee, .elem);
        const inner = calleeFlag(compiler, it.callee, .inner);
        const deep = calleeFlag(compiler, it.callee, .deep);
        const prev = s;
        const case_ref = calleeFlag(compiler, it.callee, .case_ref) or (it.case_place_arg and calleeFlag(compiler, it.callee, .case_param_ref));
        const case_inner = calleeFlag(compiler, it.callee, .case_inner) or (it.case_place_arg and calleeFlag(compiler, it.callee, .case_param));
        s = .{
            .elem = elem or prev.elem,
            .inner = inner or prev.inner or (prev.elem and (elem or !it.direct)),
            .deep = deep or prev.inner or (prev.elem and (inner or !it.direct)),
            .case_ref = case_ref or prev.case_ref,
            .case_inner = case_inner or prev.case_inner or (prev.case_ref and (elem or inner or !it.direct)),
        };
    }
    return s;
}

fn scopeCalleeOf(c: *cy.Chunk, call: *ir.Expr) ?ScopeCallee {
    if (call.code == .call) {
        const func = call.cast(.call).func;
        // A builtin (`span()`) returns a part of its argument itself, which the argument shows. So does one that a
        // builtin module declares in Cyber (`noteScopeReturn`).
        if (func.type != .userFunc) return null;
        if (func.decl) |decl| {
            if (c.compiler.chunks.items[decl.src()].is_builtin) return null;
        }
        return .{ .func = func };
    }
    const data = call.cast(.call_trait);
    var t = data.trait.type;
    if (t.getRefLikeChild()) |child| {
        if (t.kind() != .ref_trait and t.kind() != .borrow_trait and t.kind() != .dyn_trait) t = child;
    }
    const generic = switch (t.kind()) {
        .ref_trait => t.cast(.ref_trait).generic,
        .borrow_trait => t.cast(.borrow_trait).generic,
        .dyn_trait => t.cast(.dyn_trait).generic,
        else => return null,
    };
    return .{ .trait = .{ .trait = generic, .idx = data.vtable_idx } };
}

/// Records the `scope` calls whose results the iterable of a loop or the control of a `switch` `expr` keeps to the end
/// of the statement (`for h.fst() |&v|`, `for h.fst().ns |&v|`, `switch h.fst(): case .a |it|`, N-332). The loop marks
/// the lists that the call lends, not a list inside their elements (`Func.scope.inner`), also for a span that it goes
/// over by value.
fn noteIterKeeps(c: *cy.Chunk, expr_: *ir.Expr, depth: usize) anyerror!void {
    if (depth > 32) return;
    const expr = substOrig(c, expr_);
    switch (expr.code) {
        .lift => try noteIterKeeps(c, expr.cast(.lift).child, depth + 1),
        .init_case => try noteIterKeeps(c, expr.cast(.init_case).child, depth + 1),
        .field => try noteIterKeeps(c, expr.cast(.field).rec, depth + 1),
        .deref => try noteIterKeeps(c, expr.cast(.deref).expr, depth + 1),
        .address_of => try noteIterKeeps(c, expr.cast(.address_of).expr, depth + 1),
        .unwrap_nz => try noteIterKeeps(c, expr.cast(.unwrap_nz).option, depth + 1),
        .unwrap_addr => try noteIterKeeps(c, expr.cast(.unwrap_addr).choice, depth + 1),
        .case => try noteIterKeeps(c, expr.cast(.case).child, depth + 1),
        .init => {
            const init = expr.cast(.init);
            for (init.args[0..init.nargs]) |arg| {
                if (arg.type.info.borrow_only or isBorrowType(arg.type)) try noteIterKeeps(c, arg, depth + 1);
            }
        },
        .local => {
            if (tempSrc(c, expr)) |src| return noteIterKeeps(c, src, depth + 1);
            // The value of a branch expression (`switch (if (k == 0) d.ch() else Ch.b(1))`) keeps its calls.
            if (branchLocalOf(c, expr)) |branch| return noteBranchCalls(c, branch, false);
            // A literal kept in a hidden local of the statement to be addressed (`W{p: h.fst()}.p.ns`).
            const id = liveLocalOfIr(c, expr.cast(.local).id) orelse return;
            const local = c.varStack.items[id];
            if (!local.inner.local.hidden) return;
            const init = local.inner.local.declIrStart.cast(.declare_local).init orelse return;
            if (init.code == .init or init.code == .init_case or init.code == .lift) try noteIterKeeps(c, init, depth + 1);
        },
        .call, .call_trait => {
            if (scopeCalleeOf(c, expr) != null) {
                if (expr.type.info.borrow_only or isBorrowType(expr.type)) try noteScopeKeep(c, expr, false);
            }
            // The receiver of a builtin (`h.fst().span()`, `h.fst()[0]`), or the argument of a `scope` call.
            if (scopeArgOf(expr)) |arg| {
                if (arg.type.info.borrow_only or isBorrowType(arg.type)) try noteIterKeeps(c, arg, depth + 1);
            }
        },
        else => {},
    }
}

/// Records a `scope` call whose result a local or a loop keeps (`Compiler.scope_keeps`), with the calls whose results
/// its argument is (`it0(h.e0())`, `appendChain`).
fn noteScopeKeep(c: *cy.Chunk, call: *ir.Expr, exact_span: bool) !void {
    if (scopeCalleeOf(c, call) == null) return;
    const chain = try appendChain(c, call);
    try c.compiler.scope_keeps.append(c.alloc, .{ .chunk = c, .node = call.node, .chain = chain, .exact_span = exact_span });
}

/// Whether the `scope` argument of `call` is an option or a case with a borrow that can lead to a list, lent from
/// anything but a literal made in the statement (`?P2(P2{a: &c, b: &c})`), whose borrows the call follows. The payload
/// of a place (`h.op`) or a local (`op`, which can hold a copy of `h.op`) is not followed (`collectHeldSlices`).
fn casePlaceArg(c: *cy.Chunk, call: *ir.Expr) bool {
    const arg = scopeArgOf(call) orelse return false;
    var cur = copiedFrom(c, arg);
    var t = cur.type;
    if (cur.code == .address_of) {
        cur = cur.cast(.address_of).expr;
        t = cur.type;
    } else if (isBorrowType(t)) {
        t = t.getRefLikeChild() orelse return true;
    }
    if (!unfollowedCaseType(c, t)) return false;
    cur = substOrig(c, cur);
    if (cur.code == .local) {
        // The branches of a branch expression are followed each when a local keeps what the call returns
        // (`collectBranchArgSlices2`), but not for a loop or an argument: only `none` and literals are.
        if (branchLocalOf(c, cur)) |branch| {
            const borrows = c.alias_branch_borrows.items;
            for (borrows[@min(branch.borrows[0], borrows.len)..@min(branch.borrows[1], borrows.len)]) |b| {
                var e = copiedFrom(c, b.expr);
                var et = e.type;
                // A borrow of an option place (`&h.od` for `scope o &?&D`) lends what the place holds.
                if (e.code == .address_of) {
                    e = e.cast(.address_of).expr;
                    et = e.type;
                } else if (isBorrowType(et)) {
                    et = et.getRefLikeChild() orelse return true;
                }
                if (isNoneLit(e) or literalPayload(c, e) != null or e.code == .init) continue;
                if (unfollowedCaseType(c, et)) return true;
            }
            return false;
        }
        cur = hiddenInit(c, cur) orelse return true;
    }
    return literalPayload(c, cur) == null and cur.code != .init;
}

fn calleeName(callee: ScopeCallee) []const u8 {
    return switch (callee) {
        .func => |f| f.name(),
        .trait => |tr| tr.trait.members()[tr.idx].func.name(),
    };
}

/// `Func.scope.inner`, or with `deep` `Func.scope.inner_deep`, of what a call of `callee` runs: of any implementation
/// for a method of a trait. The implementations are those that the types declare with `with`, since
/// `GenericTrait.zimpls` holds only the types that a check asked about (N-331).
fn calleeInner(compiler: *cy.Compiler, callee: ScopeCallee, deep: bool) bool {
    return calleeFlag(compiler, callee, if (deep) .deep else .inner);
}

const ScopeFlag = enum { inner, deep, elem, case_ref, case_inner, case_param, case_param_ref };

fn funcFlag(f: *cy.Func, flag: ScopeFlag) bool {
    return switch (flag) {
        .inner => f.scope.inner,
        .deep => f.scope.inner_deep,
        .elem => f.scope.elem,
        .case_ref => f.scope.case_ref,
        .case_inner => f.scope.case_inner,
        .case_param => f.scope.case_param,
        .case_param_ref => f.scope.case_param_ref,
    };
}

fn calleeFlag(compiler: *cy.Compiler, callee: ScopeCallee, flag: ScopeFlag) bool {
    switch (callee) {
        .func => |f| return funcFlag(f, flag),
        .trait => |tr| {
            for (compiler.sema.types.items) |t| {
                for (t.impls()) |impl| {
                    if (impl.trait != tr.trait or tr.idx >= impl.funcs.len) continue;
                    if (funcFlag(impl.funcs[tr.idx], flag)) return true;
                }
            }
            return false;
        },
    }
}

fn setLevel(f: *cy.Func, l: InnerLevel) bool {
    var changed = false;
    if (l != .none and !f.scope.inner) {
        f.scope.inner = true;
        changed = true;
    }
    if (l == .deep and !f.scope.inner_deep) {
        f.scope.inner_deep = true;
        changed = true;
    }
    return changed;
}

/// Rejects a local or a loop that keeps what a `scope` call returns when the function can return a borrow into a list
/// that the call does not mark (`Func.scope.inner`). The call marks only the outer lists that it lends, so a change of
/// an inner list through a copy would free what the local points into (N-325).
pub fn checkScopeKeeps(compiler: *cy.Compiler) !void {
    var changed = true;
    while (changed) {
        changed = false;
        for (compiler.scope_edges.items) |e| {
            const s = chainState(compiler, e.chain);
            // A borrow into the memory of an element of an unmarked list: the owner of what `from` returns is that list.
            var level: InnerLevel = if (e.through and s.inner) .deep else if (s.deep) .deep else if (s.inner) .slot else .none;
            if (s.elem) {
                if (!e.from.scope.elem) {
                    e.from.scope.elem = true;
                    changed = true;
                }
                level = maxLevel(level, e.elem_level);
            }
            if (setLevel(e.from, level)) changed = true;
            if (s.case_ref and !e.from.scope.case_ref) {
                e.from.scope.case_ref = true;
                changed = true;
            }
            // A borrow into the memory of what such a call returned (`&g(&self)[0].kids.span()`) is behind it.
            if ((s.case_inner or (e.through and s.case_ref)) and !e.from.scope.case_inner) {
                e.from.scope.case_inner = true;
                changed = true;
            }
            // The call is lent a borrow out of an option (`dd(h.od.?)`): what it returns is behind that borrow, and a
            // list that it returns into (`&p.its[0]`) is behind it too. Out of the option parameter of `from` itself
            // (`dd(p.?)`), the caller follows it only for a literal (`Func.scope.case_param`).
            const first = compiler.scope_chain.items[e.chain[0]].callee;
            const into = s.elem or s.inner or s.deep or e.through or calleeFlag(compiler, first, .case_param);
            if (e.arg_case) {
                if (setFlag(e.from, "case_ref")) changed = true;
                if (into and setFlag(e.from, "case_inner")) changed = true;
            }
            if (e.arg_param_payload) {
                if (setFlag(e.from, "case_param_ref")) changed = true;
                if (into and setFlag(e.from, "case_param")) changed = true;
            }
            // The call is lent the option parameter of `from` itself (`d3(p)`).
            if (e.arg_param) {
                if (calleeFlag(compiler, first, .case_param) and setFlag(e.from, "case_param")) changed = true;
                if (calleeFlag(compiler, first, .case_param_ref)) {
                    if (setFlag(e.from, "case_param_ref")) changed = true;
                    // A borrow into what the call returned out of the payload (`&g(p).items[0]`).
                    if ((into or e.through) and setFlag(e.from, "case_param")) changed = true;
                }
            }
        }
    }
    for (compiler.scope_keeps.items) |k| {
        const s = chainState(compiler, k.chain);
        if (k.unfound) {
            if (!s.elem and !s.inner and !s.deep and !s.case_ref and !s.case_inner) continue;
            const c = k.chunk;
            return c.reportErrorFmt("`{}` borrows into the elements of a list that cannot be found again after the statement, so the borrow cannot be checked while a local keeps it. Keep the list in a local first.", &.{v(placeText(c, k.node))}, k.node);
        }
        if (k.branch_call) |call_node| {
            if (!s.case_ref and !s.case_inner) continue;
            const c = k.chunk;
            return c.reportErrorFmt("`{}` in a branch of `{}` can return a borrow that its argument holds in an option or a case, which the checks cannot follow, so what the call returns from it cannot be checked. Keep the value of the branch expression in a local first.", &.{ v(c.nodeString(call_node)), v(c.nodeString(k.node)) }, k.node);
        }
        if (s.case_inner) {
            const c = k.chunk;
            if (k.arg) return c.reportErrorFmt("`{}` can borrow into a list behind a borrow that an option or a case holds in what it is lent, which the call does not mark, so the borrow cannot be checked while the call that takes it runs. Keep that borrow in a local first.", &.{v(c.nodeString(k.node))}, k.node);
            return c.reportErrorFmt("`{}` can borrow into a list behind a borrow that an option or a case holds in what it is lent, which the call does not mark, so the borrow cannot be checked while a local or a loop keeps it. Keep that borrow in a local first.", &.{v(c.nodeString(k.node))}, k.node);
        }
        if (!(if (k.exact_span) s.deep else s.inner)) continue;
        if (k.value_marked) continue;
        const c = k.chunk;
        const items = compiler.scope_chain.items[k.chain[0]..k.chain[1]];
        const first = items[0].callee;
        // The outermost call alone, or a call inside it that returns into an element of a list.
        if (!calleeInner(compiler, first, k.exact_span)) {
            var j = items.len;
            while (j > 1) {
                j -= 1;
                if (!calleeFlag(compiler, items[j].callee, .elem)) continue;
                if (k.arg) return c.reportErrorFmt("`{}` is lent a list inside an element that `{}` returns, which no call marks, so the borrow cannot be checked while the call that takes it runs. Keep what `{}` returns in a local first.", &.{ v(c.nodeString(k.node)), v(calleeName(items[j].callee)), v(calleeName(items[j].callee)) }, k.node);
                return c.reportErrorFmt("`{}` is lent a list inside an element that `{}` returns, which no call marks, so the borrow cannot be checked while a local or a loop keeps it. Keep what `{}` returns in a local first.", &.{ v(c.nodeString(k.node)), v(calleeName(items[j].callee)), v(calleeName(items[j].callee)) }, k.node);
            }
        }
        if (k.arg) return c.reportErrorFmt("`{}` can borrow into a list inside an element of a list or a vector that `{}` is lent, which the call does not mark, so the borrow cannot be checked while the call that takes it runs. Keep that inner list in a local first.", &.{ v(c.nodeString(k.node)), v(calleeName(first)) }, k.node);
        return c.reportErrorFmt("`{}` can borrow into a list inside an element of a list or a vector that `{}` is lent, which the call does not mark, so the borrow cannot be checked while a local or a loop keeps it. Keep that inner list in a local first.", &.{ v(c.nodeString(k.node)), v(calleeName(first)) }, k.node);
    }
}

/// Sets the flag `name` of `Func.scope` and tells whether it was not set.
fn setFlag(f: *cy.Func, comptime name: []const u8) bool {
    if (@field(f.scope, name)) return false;
    @field(f.scope, name) = true;
    return true;
}

fn maxLevel(a: InnerLevel, b: InnerLevel) InnerLevel {
    return if (@intFromEnum(a) >= @intFromEnum(b)) a else b;
}

/// What the value that a `scope` function returns can borrow into (`noteScopeReturn`).
const ReturnAcc = struct {
    inner: bool = false,
    deep: bool = false,
    /// `Func.scope.elem`.
    elem: bool = false,
    /// `Func.scope.case_ref`, `Func.scope.case_inner` and `Func.scope.case_param`.
    case_ref: bool = false,
    case_inner: bool = false,
    case_param: bool = false,
    case_param_ref: bool = false,
    /// A part whose way to the parameter is not followed, judged by the type of the parameter.
    unknown: bool = false,

    fn caseWalk(self: *ReturnAcc, w: CaseWalk) void {
        if (w.param) self.case_param = true;
        if (w.param_payload and !w.param) self.case_param_ref = true;
        if (!w.case) return;
        self.case_ref = true;
        if (w.list_above) self.case_inner = true;
    }

    fn level(self: *ReturnAcc, l: InnerLevel) void {
        switch (l) {
            .none => {},
            .slot => self.inner = true,
            .deep => {
                self.inner = true;
                self.deep = true;
            },
        }
    }
};

/// Records whether the `scope` function `func` can return, with the value `expr`, a borrow into a list that a call of
/// it does not mark (`Func.scope.inner`, `Func.scope.inner_deep`). A part of the value whose way to the `scope`
/// parameter `param` is not followed here (a local, a branch expression) is judged by the type of the parameter.
pub fn noteScopeReturn(c: *cy.Chunk, func: *cy.Func, param: sema.LocalId, expr: *ir.Expr) !void {
    if (func.scope.inner_deep and func.scope.elem and func.scope.case_inner and func.scope.case_param_ref) return;
    // A builtin (`span()`, `first()`) returns a part of its argument itself, which the argument at the call shows. An
    // instance of a builtin template is checked in the chunk that made it.
    if (func.decl) |decl| {
        if (c.compiler.chunks.items[decl.src()].is_builtin) return;
    }
    var acc: ReturnAcc = .{};
    try returnInner(c, func, param, expr, &acc, 0);
    if (acc.unknown) {
        const target_t = expr.type.getRefLikeChild() orelse expr.type;
        if (typeInner(c, c.varStack.items[param].decl_t, target_t, false, 0)) acc.level(.deep);
        acc.elem = true;
        if (typeCaseBorrow(c, c.varStack.items[param].decl_t, 0)) {
            acc.case_ref = true;
            acc.case_inner = true;
            acc.case_param = true;
            acc.case_param_ref = true;
        }
    }
    if (acc.inner) func.scope.inner = true;
    if (acc.deep) func.scope.inner_deep = true;
    if (acc.elem) func.scope.elem = true;
    if (acc.case_ref) func.scope.case_ref = true;
    if (acc.case_inner) func.scope.case_inner = true;
    if (acc.case_param) func.scope.case_param = true;
    if (acc.case_param_ref) func.scope.case_param_ref = true;
}

/// What `caseBorrowPath` found on the way from a place to its root.
const CaseWalk = struct {
    /// The path reads a borrow out of an option or a case payload (`self.q.?` of `q ?&Q`).
    case: bool = false,
    /// It then goes into a list behind that borrow (`self.q.?.rows[0]`).
    list_above: bool = false,
    /// It goes into a list behind a borrow in the payload of the parameter itself (`p.?.b.its[0]`).
    param: bool = false,
    /// It reads a borrow out of the payload of the parameter itself (`p.?`, `p.?.b`).
    param_payload: bool = false,
};

/// Whether the place `place` is read through a borrow in an option or a case payload, which a call does not follow
/// (`collectHeldSlices`), and whether it then goes into a list. The payload of the parameter itself (`p.?` of
/// `scope p ?P2`) is what the caller lends, whose borrows it follows.
fn caseBorrowPath(c: *cy.Chunk, param: sema.LocalId, place: *ir.Expr) CaseWalk {
    var res: CaseWalk = .{};
    var list_seen = isManagedSlice(c, place.type) or isMarkedSpan(c, place.type);
    var cur = place;
    var n: usize = 0;
    while (n < 64) : (n += 1) {
        cur = substOrig(c, cur);
        switch (cur.code) {
            .field => cur = cur.cast(.field).rec,
            .deref => cur = cur.cast(.deref).expr,
            .address_of => cur = cur.cast(.address_of).expr,
            .unwrap_nz, .case => {
                const next = if (cur.code == .unwrap_nz) cur.cast(.unwrap_nz).option else cur.cast(.case).child;
                if (unfollowedPayload(cur.type)) {
                    if (!isParamRead(c, param, next)) {
                        res.case = true;
                        if (list_seen) res.list_above = true;
                    } else {
                        res.param_payload = true;
                        if (list_seen) res.param = true;
                    }
                }
                cur = next;
            },
            .unwrap_addr => {
                const next = cur.cast(.unwrap_addr).choice;
                if (cur.type.getRefLikeChild()) |payload_t| {
                    if (unfollowedPayload(payload_t)) {
                        if (!isParamRead(c, param, next)) {
                            res.case = true;
                            if (list_seen) res.list_above = true;
                        } else {
                            res.param_payload = true;
                            if (list_seen) res.param = true;
                        }
                    }
                }
                cur = next;
            },
            .call => {
                const call = cur.cast(.call);
                if (call.numArgs == 0 or !builtinIndex(c, call.func)) break;
                list_seen = true;
                cur = call.args[0];
            },
            else => break,
        }
    }
    return res;
}

const ArgCaseParts = struct {
    case: bool = false,
    param_payload: bool = false,
};

/// What the parts of the literal `expr` that a `scope` call is lent read out of an option or a case payload
/// (`caseBorrowPath`), as for an argument that is such a read itself.
fn literalCaseParts(c: *cy.Chunk, param: sema.LocalId, expr_: *ir.Expr, out: *ArgCaseParts, depth: usize) void {
    if (depth > 16) {
        out.case = true;
        return;
    }
    const expr = copiedFrom(c, expr_);
    if (literalPayload(c, expr)) |payload| return literalCaseParts(c, param, payload, out, depth + 1);
    switch (expr.code) {
        .lift => return literalCaseParts(c, param, expr.cast(.lift).child, out, depth + 1),
        .init_case => return literalCaseParts(c, param, expr.cast(.init_case).child, out, depth + 1),
        .init => {
            const init = expr.cast(.init);
            for (init.args[0..init.nargs]) |part| {
                if (part.type.info.borrow_only or isBorrowType(part.type)) literalCaseParts(c, param, part, out, depth + 1);
            }
        },
        else => {
            const place = if (expr.code == .address_of) expr.cast(.address_of).expr else expr;
            const place_t = if (expr.code != .address_of and isBorrowType(place.type)) place.type.getRefLikeChild() orelse place.type else place.type;
            const w = caseBorrowPath(c, param, place);
            if (isParamRead(c, param, place) and unfollowedCaseType(c, place_t)) {
                out.param_payload = true;
            } else if (w.case or unfollowedCaseType(c, place_t)) {
                out.case = true;
            } else if (w.param_payload) {
                out.param_payload = true;
            }
        },
    }
}

/// Whether `expr` is the parameter `param` itself, what it borrows (`p.*`), or its address (`p.?` of an option).
fn isParamRead(c: *cy.Chunk, param: sema.LocalId, expr: *ir.Expr) bool {
    var cur = substOrig(c, expr);
    var n: usize = 0;
    while (n < 8) : (n += 1) {
        switch (cur.code) {
            .deref => cur = substOrig(c, cur.cast(.deref).expr),
            .address_of => cur = substOrig(c, cur.cast(.address_of).expr),
            else => break,
        }
    }
    return isLocalRead(c, cur, param);
}

/// Whether a payload of type `t` is a borrow, or holds borrows without owning memory, which `collectHeldSlices` does
/// not follow.
fn unfollowedPayload(t: *cy.Type) bool {
    return isBorrowType(t) or t.info.borrow_only;
}

/// Whether an option or a case payload of type `t` is such a borrow that can lead to a list (`?&Q` with
/// `Q{rows [][]int}`).
fn unfollowedCaseType(c: *cy.Chunk, t: *cy.Type) bool {
    switch (t.kind()) {
        .option => {
            const child = t.cast(.option).child_t;
            return unfollowedPayload(child) and borrowReachesList(c, child, 0);
        },
        .choice, .result => {
            for (t.cases().?) |case| {
                if (unfollowedPayload(case.payload_t) and borrowReachesList(c, case.payload_t, 0)) return true;
            }
            return false;
        },
        else => return false,
    }
}

/// Whether what a value of type `t` lends to a call holds a borrow in an option or a case that can lead to a list.
fn typeCaseBorrow(c: *cy.Chunk, t: *cy.Type, depth: usize) bool {
    if (depth > 8) return true;
    if (unfollowedCaseType(c, t)) return true;
    switch (t.kind()) {
        // What a trait object holds is not known.
        .ref_trait, .borrow_trait, .dyn_trait => return true,
        .vector => return typeCaseBorrow(c, t.cast(.vector).elem_t, depth + 1),
        .partial_vector => return typeCaseBorrow(c, t.cast(.partial_vector).elem_t, depth + 1),
        .borrow, .ex_borrow, .pointer => return typeCaseBorrow(c, t.getRefLikeChild() orelse return false, depth + 1),
        .struct_t => {
            if (t.id() == bt.Str or t.isInstanceOf(c.sema.slice_tmpl)) return false;
            const fields = t.fields() orelse return false;
            for (fields) |f| {
                if (typeCaseBorrow(c, f.type, depth + 1)) return true;
            }
            return false;
        },
        .choice, .result => {
            for (t.cases().?) |case| {
                if (typeCaseBorrow(c, case.payload_t, depth + 1)) return true;
            }
            return false;
        },
        .option => return typeCaseBorrow(c, t.cast(.option).child_t, depth + 1),
        else => return false,
    }
}

/// An assignment to the local `id`. When it is the `scope` parameter, a read of it in a `return` is no longer the
/// argument (`t = &t.kids[0]`), also for a `return` before the assignment in a loop. The function is then judged by the
/// type of the parameter (`Func.scope.inner`).
pub fn noteScopeParamWrite(c: *cy.Chunk, id: sema.LocalId) void {
    const param = scopeParam(c) orelse return;
    // `self` of a default method views the receiver (`Proc.default_self`).
    if (param != id and id != c.proc().default_self) return;
    const func = c.proc().func.?;
    if (func.scope.inner_deep and func.scope.elem and func.scope.case_inner and func.scope.case_param_ref) return;
    if (func.decl) |decl| {
        if (c.compiler.chunks.items[decl.src()].is_builtin) return;
    }
    func.scope.elem = true;
    const ret_t = func.sig.ret;
    const target_t = ret_t.getRefLikeChild() orelse ret_t;
    if (typeInner(c, c.varStack.items[param].decl_t, target_t, false, 0)) {
        func.scope.inner = true;
        func.scope.inner_deep = true;
    }
    if (typeCaseBorrow(c, c.varStack.items[param].decl_t, 0)) {
        func.scope.case_ref = true;
        func.scope.case_inner = true;
        func.scope.case_param = true;
        func.scope.case_param_ref = true;
    }
}

fn isLocalRead(c: *cy.Chunk, expr: *ir.Expr, id: sema.LocalId) bool {
    if (expr.code != .local) return false;
    const l = c.varStack.items[id];
    if (l.type == .local and l.inner.local.id == expr.cast(.local).id) return true;
    // `self` of a default method of a trait views the receiver (`sema.Proc.default_self`).
    const self_id = c.proc().default_self;
    if (self_id == cy.NullId or self_id >= c.varStack.items.len) return false;
    const s = c.varStack.items[self_id];
    return s.type == .local and s.inner.local.id == expr.cast(.local).id;
}

fn returnInner(c: *cy.Chunk, func: *cy.Func, param: sema.LocalId, expr_: *ir.Expr, acc: *ReturnAcc, depth: usize) anyerror!void {
    if (depth > 16) {
        acc.unknown = true;
        return;
    }
    const expr = substOrig(c, expr_);
    switch (expr.code) {
        .lift => return returnInner(c, func, param, expr.cast(.lift).child, acc, depth + 1),
        .init_case => return returnInner(c, func, param, expr.cast(.init_case).child, acc, depth + 1),
        // A trait object of the borrow (`&self.es[0]` for `-> scope &Dyn[Show]`).
        .trait => return returnInner(c, func, param, expr.cast(.trait).ref, acc, depth + 1),
        .init => {
            const init = expr.cast(.init);
            for (init.args[0..init.nargs]) |arg| {
                if (arg.type.info.borrow_only) try returnInner(c, func, param, arg, acc, depth + 1);
            }
        },
        .address_of => {
            const place = expr.cast(.address_of).expr;
            acc.caseWalk(caseBorrowPath(c, param, place));
            acc.level(try innerChain(c, place, false, false));
            if ((try sliceOfPlace(c, place)) != null or try inVector(c, place)) acc.elem = true;
            if (tempCallUnder(c, place)) |call| {
                return callInner(c, func, param, call, true, try innerChain(c, place, false, true), acc, depth);
            }
            placeRootInner(c, param, place, acc);
        },
        .call, .call_trait => {
            if (isOptionInit(c, expr)) return returnInner(c, func, param, expr.cast(.call).args[0], acc, depth + 1);
            if (scopeArgOf(expr) == null) {
                acc.unknown = true;
                return;
            }
            return callInner(c, func, param, expr, false, .none, acc, depth);
        },
        .field, .deref, .unwrap_nz, .unwrap_addr, .case => {
            if (tempCallUnder(c, expr)) |call| return callInner(c, func, param, call, false, .none, acc, depth);
            // A borrow read out of an option or a case payload (`self.q.?`), or such an option itself (`return h.od`).
            acc.caseWalk(caseBorrowPath(c, param, expr));
            if (unfollowedCaseType(c, expr.type)) {
                if (isParamRead(c, param, expr)) acc.case_param_ref = true else acc.case_ref = true;
            }
            placeRootInner(c, param, expr, acc);
        },
        .local => {
            if (isLocalRead(c, expr, param)) {
                // The option parameter itself (`return o`): the caller follows its payload only for a literal.
                if (unfollowedCaseType(c, expr.type)) acc.case_param_ref = true;
                return;
            }
            if (tempSrc(c, expr)) |src| return returnInner(c, func, param, src, acc, depth + 1);
            acc.unknown = true;
        },
        else => acc.unknown = true,
    }
}

/// For a borrow read out of a place (`self.p` of a field that holds a borrow): the caller follows the borrows in the
/// parts of the `scope` argument, so a place of the parameter itself is fine.
fn placeRootInner(c: *cy.Chunk, param: sema.LocalId, place: *ir.Expr, acc: *ReturnAcc) void {
    var cur = place;
    var n: usize = 0;
    while (n < 32) : (n += 1) {
        cur = substOrig(c, cur);
        switch (cur.code) {
            .field => cur = cur.cast(.field).rec,
            .deref => cur = cur.cast(.deref).expr,
            .address_of => cur = cur.cast(.address_of).expr,
            .unwrap_nz => cur = cur.cast(.unwrap_nz).option,
            .unwrap_addr => cur = cur.cast(.unwrap_addr).choice,
            .case => cur = cur.cast(.case).child,
            .local => {
                if (!isLocalRead(c, cur, param)) acc.unknown = true;
                return;
            },
            // An element of a builtin container (`a[0]`): the container. The chain of lists is checked by the caller.
            .call => {
                const call = cur.cast(.call);
                if (call.numArgs == 0 or !builtinIndex(c, call.func)) {
                    acc.unknown = true;
                    return;
                }
                cur = call.args[0];
            },
            else => {
                acc.unknown = true;
                return;
            },
        }
    }
    acc.unknown = true;
}

/// The `scope` call `call` whose result the value that a `scope` function returns is, or borrows into
/// (`&g(&self).ns[0]`). What the call itself can return is known once every body is checked (`ScopeEdge`). Here:
/// whether it is lent a list inside an element of a list of the parameter (`g(&self.es[0])`, `self.rows[0].span()`).
fn callInner(c: *cy.Chunk, func: *cy.Func, param: sema.LocalId, call: *ir.Expr, through: bool, elem_level: InnerLevel, acc: *ReturnAcc, depth: usize) anyerror!void {
    const callee = scopeCalleeOf(c, call);
    if (callee != null) {
        const chain = try appendChain(c, call);
        var edge: ScopeEdge = .{ .from = func, .chain = chain, .through = through, .elem_level = elem_level };
        if (scopeArgOf(call)) |a| {
            // The argument read out of an option or a case (`dd(h.od.?)`, `d3(h.op)`), or the option parameter itself
            // (`d3(p)`), which the caller of `func` lends.
            const av = copiedFrom(c, a);
            const place = if (av.code == .address_of) av.cast(.address_of).expr else av;
            const place_t = if (av.code != .address_of and isBorrowType(place.type)) place.type.getRefLikeChild() orelse place.type else place.type;
            const lit = literalPayload(c, place) != null or place.code == .init;
            if (isParamRead(c, param, place) and unfollowedCaseType(c, place_t)) {
                edge.arg_param = true;
                c.compiler.scope_chain.items[chain[0]].case_place_arg = false;
            } else if (lit) {
                // A literal made in the call holds what its parts read (`?P2(P2{a: h.od.?, ..})`).
                var parts: ArgCaseParts = .{};
                literalCaseParts(c, param, place, &parts, 0);
                edge.arg_case = parts.case;
                edge.arg_param_payload = parts.param_payload;
            } else {
                const w = caseBorrowPath(c, param, place);
                if (w.case or unfollowedCaseType(c, place_t)) {
                    edge.arg_case = true;
                } else if (w.param_payload) {
                    edge.arg_param_payload = true;
                }
            }
        }
        try c.compiler.scope_edges.append(c.alloc, edge);
    }
    const arg = scopeArgOf(call) orelse {
        acc.unknown = true;
        return;
    };
    if (scopeCallIn(c, arg)) |in| {
        if (callee == null) {
            // A builtin span or element of a list that another `scope` call returned (`mid(self).span()`): the list
            // is in the memory of that result, which no call of this function marks. It is in an element when `mid`
            // returns into one, and its owner is what `mid` could not mark (`through`). A list further inside that
            // result (`mid(self).bs[0].items.span()`) is in an element of the result.
            acc.elem = true;
            var level: InnerLevel = .slot;
            if (!in.direct) {
                const place = argPlace(c, arg);
                acc.level(if (place) |pl| try innerChain(c, pl, true, false) else .deep);
                level = if (place) |pl| try innerChain(c, pl, true, true) else .deep;
            }
            return callInner(c, func, param, in.call, true, level, acc, depth + 1);
        }
        // The lists that the call is lent are in what the other call returned (`it0(self.e0())`): its chain holds it.
    }
    var lent: std.ArrayListUnmanaged(BorrowedPlace) = .empty;
    defer lent.deinit(c.alloc);
    try collectArgSlices2(c, arg, call.type, &lent, false);
    // A builtin span or element of a list of the argument (`self.es.span()`).
    if (callee == null) {
        for (lent.items) |q| {
            if (isManagedSlice(c, q.place.type) or isMarkedSpan(c, q.place.type) or try inVector(c, q.place)) acc.elem = true;
        }
    }
    for (lent.items) |q| {
        switch (try innerChain(c, q.place, true, false)) {
            .none => {},
            // A builtin span of the list itself (`self.rows[0].span()`) points into its buffer, whose owner is marked.
            // A function of the program can return a part further inside.
            .slot => acc.level(if (callee != null or through) .deep else .slot),
            .deep => acc.level(.deep),
        }
    }
    // The argument is itself what another `scope` call returned (`g(h(&self))`), or a borrow read out of a place.
    if (arg.type.info.borrow_only or isBorrowType(arg.type)) return returnInner(c, func, param, arg, acc, depth + 1);
}

/// The place that the `scope` argument `arg` borrows (`mid(self).bs[0].items` of `&mid(self).bs[0].items`).
fn argPlace(c: *cy.Chunk, arg: *ir.Expr) ?*ir.Expr {
    const cur = copiedFrom(c, arg);
    if (cur.code == .address_of) return cur.cast(.address_of).expr;
    return null;
}

const CallIn = struct {
    call: *ir.Expr,
    /// The argument is the result itself, not a place further inside it.
    direct: bool,
};

/// The `scope` call whose result the argument `arg` is or borrows into (`mid(self)` of `mid(self).span()`).
fn scopeCallIn(c: *cy.Chunk, arg: *ir.Expr) ?CallIn {
    var cur = copiedFrom(c, arg);
    var n: usize = 0;
    while (n < 32) : (n += 1) {
        switch (cur.code) {
            .address_of => cur = cur.cast(.address_of).expr,
            .deref => cur = cur.cast(.deref).expr,
            .lift => cur = cur.cast(.lift).child,
            // The result kept in a hidden local of the statement (`d.sel(e.its())`).
            .local => cur = tempSrc(c, cur) orelse break,
            else => break,
        }
    }
    if ((cur.code == .call or cur.code == .call_trait) and cur.type.info.borrow_only and scopeArgOf(cur) != null and
        !(cur.code == .call and builtinIndex(c, cur.cast(.call).func))) return .{ .call = cur, .direct = true };
    const call = tempCallUnder(c, arg) orelse return null;
    return .{ .call = call, .direct = false };
}

const InnerLevel = enum { none, slot, deep };

/// `.slot`: the first list on the way to `place` whose elements own memory (with `elems`, `place` itself, a list whose
/// elements are borrowed: `a[0]` of `a[0].span()`) is in an element of another list or of a vector, where a call
/// that marks only the outer lists of its argument leaves it unmarked. `.deep`: so is a list further out, the owner of
/// the buffer of the first (`es[0].items[0].ns`, `a[0].b[0]` of `a[0].b[0].span()`). With `root_elem`, `place` is in
/// what a `scope` call returned into an element of a list, so every list on the way is unmarked (N-330). A span that
/// the call returns is not: its elements are those of a list that the call lends (`&self.all()[0]` of
/// `self.es.span()`), and what the call itself returns is judged by its own summary, which counts the level of the
/// elements of a span. A borrow of a list (`&self.es[0].items` as `&[]It`) is counted by its place, so it stays
/// unmarked.
fn innerChain(c: *cy.Chunk, place: *ir.Expr, elems: bool, root_elem: bool) !InnerLevel {
    var res: InnerLevel = .none;
    var first = true;
    if (elems) {
        if (!isManagedSlice(c, place.type) and !isMarkedSpan(c, place.type)) return .none;
        const in_root = root_elem and !spanCallResult(c, place);
        if (elemType(place).isManaged() and (in_root or (try sliceOfPlace(c, place)) != null or try inVector(c, place))) res = .slot;
        first = false;
    }
    var cur = place;
    var n: usize = 0;
    while (try sliceOfPlace(c, cur)) |slice| {
        if (n > 32) return .deep;
        n += 1;
        cur = slice;
        if (!elemType(slice).isManaged()) continue;
        const unmarked = (root_elem and !spanCallResult(c, slice)) or (try sliceOfPlace(c, slice)) != null or try inVector(c, slice);
        if (first) {
            first = false;
            if (unmarked) res = .slot;
            continue;
        }
        if (unmarked) return .deep;
    }
    return res;
}

/// Whether `expr` is the value of the call `call` itself, also through a hidden local or a dereference.
fn isResultOf(c: *cy.Chunk, expr: *ir.Expr, call: *ir.Expr) bool {
    var cur = expr;
    var n: usize = 0;
    while (n < 16) : (n += 1) {
        cur = substOrig(c, cur);
        if (cur == call) return true;
        switch (cur.code) {
            .deref => cur = cur.cast(.deref).expr,
            .address_of => cur = cur.cast(.address_of).expr,
            .local => cur = tempSrc(c, cur) orelse return false,
            else => return false,
        }
    }
    return false;
}

/// Whether `expr` is a span that a `scope` call of the program returned, also kept in a hidden local of the statement
/// (`self.all()` of `&self.all()[0]`). A builtin call on such a result (`self.e0().items.span()`) is not.
fn spanCallResult(c: *cy.Chunk, expr: *ir.Expr) bool {
    if (!isMarkedSpan(c, expr.type)) return false;
    var cur = expr;
    var n: usize = 0;
    while (n < 16) : (n += 1) {
        cur = substOrig(c, cur);
        switch (cur.code) {
            .call, .call_trait => return scopeCalleeOf(c, cur) != null,
            .deref => cur = cur.cast(.deref).expr,
            .address_of => cur = cur.cast(.address_of).expr,
            .local => cur = tempSrc(c, cur) orelse return false,
            else => return false,
        }
    }
    return false;
}

/// Whether the list `list` is in an element of a vector before any list (`vs[0]` of `e.vs[0]`). A call does not mark
/// such a list: it collects only the lists in the fields of its `scope` argument (`collectHeldSlices`, N-326).
fn inVector(c: *cy.Chunk, list: *ir.Expr) !bool {
    var cur = list;
    var n: usize = 0;
    while (n < 64) : (n += 1) {
        switch (cur.code) {
            .field => cur = cur.cast(.field).rec,
            .unwrap_nz => cur = cur.cast(.unwrap_nz).option,
            .unwrap_addr => cur = cur.cast(.unwrap_addr).choice,
            .address_of => cur = cur.cast(.address_of).expr,
            .deref => {
                const inner = cur.cast(.deref).expr;
                if (inner.code != .call) {
                    cur = inner;
                    continue;
                }
                const call = inner.cast(.call);
                // A value of a map (`self.m['a']`): a call does not know how many entries to mark (N-240).
                if (call.numArgs > 0 and builtinIndex(c, call.func)) {
                    const rec_t = call.args[0].type.getRefLikeChild() orelse call.args[0].type;
                    if (rec_t.isInstanceOf(c.sema.map_tmpl) or rec_t.isInstanceOf(c.sema.hash_map_tmpl)) return true;
                }
                const container = (try sliceOfElem(c, call)) orelse return false;
                switch (container.type.kind()) {
                    .vector, .partial_vector => return true,
                    else => return false,
                }
            },
            else => return false,
        }
    }
    return false;
}

/// Whether an element of type `t` has a payload that a write of the element can free: an option or a choice.
fn payloadElem(t: *cy.Type) bool {
    return switch (t.kind()) {
        .option, .choice => true,
        else => false,
    };
}

/// Whether a value of type `t` can hold a list or a span of `elem_t` (`N` of `type N: kids []N` for `N`).
fn holdsListOf(c: *cy.Chunk, t: *cy.Type, elem_t: *cy.Type, depth: usize) bool {
    if (t.id() == bt.Str) return false;
    switch (t.kind()) {
        .ref_trait, .borrow_trait, .dyn_trait => return true,
        else => {},
    }
    if (depth > 8) return true;
    if (t.getRefLikeChild()) |child| {
        if (isBorrowType(t) or t.isRefPointer()) return holdsListOf(c, child, elem_t, depth + 1);
    }
    if (t.isInstanceOf(c.sema.slice_tmpl) or t.isInstanceOf(c.sema.span_tmpl) or t.isInstanceOf(c.sema.const_span_tmpl)) {
        const inner = t.sym().instance.?.params[0].asPtr(*cy.Type);
        if (inner.id() == elem_t.id()) return true;
        return holdsListOf(c, inner, elem_t, depth + 1);
    }
    switch (t.kind()) {
        .option => return holdsListOf(c, t.cast(.option).child_t, elem_t, depth + 1),
        .vector => return holdsListOf(c, t.cast(.vector).elem_t, elem_t, depth + 1),
        .partial_vector => return holdsListOf(c, t.cast(.partial_vector).elem_t, elem_t, depth + 1),
        .struct_t => {
            if (t.fields()) |fields| {
                for (fields) |f| {
                    if (!f.type.isManaged() and !f.type.info.borrow_only) continue;
                    if (holdsListOf(c, f.type, elem_t, depth + 1)) return true;
                }
            } else if (t.isManaged()) return true;
            if (t.sym().instance) |inst| {
                for (inst.params, inst.param_types) |param, kind_t| {
                    if (kind_t.id() != bt.Type) continue;
                    if (holdsListOf(c, param.asPtr(*cy.Type), elem_t, depth + 1)) return true;
                }
            }
            return false;
        },
        .choice => {
            for (t.cast(.choice).cases()) |case| {
                if (holdsListOf(c, case.payload_t, elem_t, depth + 1)) return true;
            }
            return false;
        },
        else => return t.isManaged(),
    }
}

/// Whether a value of type `t` can hold, inside an element of a list, a list whose elements own memory and can hold a
/// `target_t` (`[][]It`, `[]E` with `E{items []It}`, a recursive `Tree{kids []Tree}`).
fn typeInner(c: *cy.Chunk, t: *cy.Type, target_t: *cy.Type, in_elem: bool, depth: usize) bool {
    // The bytes of a `str` are no list of managed elements (N-333).
    if (t.id() == bt.Str) return false;
    // A trait object can be any type that implements it (N-331).
    switch (t.kind()) {
        .ref_trait, .borrow_trait, .dyn_trait => return true,
        else => {},
    }
    if (depth > 8) return true;
    if (t.getRefLikeChild()) |child| {
        if (isBorrowType(t) or t.isRefPointer()) return typeInner(c, child, target_t, in_elem, depth + 1);
    }
    if (t.isInstanceOf(c.sema.slice_tmpl) or t.isInstanceOf(c.sema.span_tmpl) or t.isInstanceOf(c.sema.const_span_tmpl)) {
        const elem_t = t.sym().instance.?.params[0].asPtr(*cy.Type);
        if (in_elem and elem_t.isManaged() and mayHold(c, elem_t, target_t, 0)) return true;
        return typeInner(c, elem_t, target_t, true, depth + 1);
    }
    switch (t.kind()) {
        .int, .float, .raw, .enum_t, .void, .never, .func_ptr, .func, .func_sym, .pointer => return false,
        .option => return typeInner(c, t.cast(.option).child_t, target_t, in_elem, depth + 1),
        // A call does not mark a list in a vector either (N-326).
        .vector => return typeInner(c, t.cast(.vector).elem_t, target_t, true, depth + 1),
        .partial_vector => return typeInner(c, t.cast(.partial_vector).elem_t, target_t, true, depth + 1),
        .struct_t => {
            if (t.fields()) |fields| {
                for (fields) |f| {
                    if (!f.type.isManaged() and !f.type.info.borrow_only) continue;
                    if (typeInner(c, f.type, target_t, in_elem, depth + 1)) return true;
                }
            } else if (t.isManaged()) return true;
            // A container that keeps its elements behind a raw pointer (`Map[K, V]`, `Array[T]`): its type arguments
            // are in its elements.
            if (t.sym().instance) |inst| {
                for (inst.params, inst.param_types) |param, kind_t| {
                    if (kind_t.id() != bt.Type) continue;
                    if (typeInner(c, param.asPtr(*cy.Type), target_t, true, depth + 1)) return true;
                }
            }
            return false;
        },
        .choice, .result => {
            for (t.cases().?) |case| {
                if (case.payload_t.isManaged() and typeInner(c, case.payload_t, target_t, in_elem, depth + 1)) return true;
            }
            return false;
        },
        else => return t.isManaged(),
    }
}

/// Adds to `out` the managed slices that a `scope` argument lends (`xs` of `pick(&xs)`, `w.rows` of `w.first()`, `rows`
/// of `pickw(W{p: &rows})`) and from whose elements the result of type `ret_t` can borrow (N-172).
fn collectArgSlices(c: *cy.Chunk, arg_: *ir.Expr, ret_t: *cy.Type, out: *std.ArrayListUnmanaged(BorrowedPlace)) !void {
    return collectArgSlices2(c, arg_, ret_t, out, true);
}

/// `collectArgSlices`. Without `check_path`, a path that cannot be read again is added too.
fn collectArgSlices2(c: *cy.Chunk, arg_: *ir.Expr, ret_t: *cy.Type, out: *std.ArrayListUnmanaged(BorrowedPlace), check_path: bool) !void {
    var arg = copiedFrom(c, arg_);
    // A reference lent as a borrow of its target.
    if (arg.code == .bitcast and arg.cast(.bitcast).expr.type.isRefPointer()) arg = arg.cast(.bitcast).expr;
    // A borrow lent as a trait object (`viad(&b)` for `scope d &Dyn[Fst]`, N-339).
    if (arg.code == .trait) arg = arg.cast(.trait).ref;
    const node = arg.node;
    if (arg.code == .init) {
        // For a literal given by value, follow the borrows in it.
        const init = arg.cast(.init);
        for (init.args[0..init.nargs]) |part| {
            if (part.type.info.borrow_only) try collectArgSlices2(c, part, ret_t, out, check_path);
        }
        return;
    }
    if (arg.code == .address_of) {
        arg = arg.cast(.address_of).expr;
    }
    if (arg.type.isRefPointer() or isBorrowType(arg.type)) {
        const child_t = arg.type.getRefLikeChild() orelse return;
        arg = try c.ir.newExpr(.deref, child_t, arg.node, .{ .expr = arg });
    }
    // A path that cannot be read again after the statement is not marked, like the one of `&xs[f()][0]`.
    if (check_path and !slicePath(c, arg, null)) return;
    const target_t = ret_t.getRefLikeChild() orelse ret_t;
    try collectHeldSlices(c, arg, node, target_t, out, 0, false);
}

/// Adds to `out` the managed slices in the memory of `place`: `place` itself, or the fields of a struct. A borrow in a
/// field is followed too. Only slices whose elements can hold a `target_t` are added (`mayHold`).
/// With `in_case`, `place` is in the payload of an option or a choice, which the mark reads without checking the case
/// (`uncheckedPath`). A borrow there is not followed: for another case its pointer would be any bytes.
fn collectHeldSlices(c: *cy.Chunk, place: *ir.Expr, node: *ast.Node, target_t: *cy.Type, out: *std.ArrayListUnmanaged(BorrowedPlace), depth: usize, in_case: bool) !void {
    // A span argument lends the elements of a slice too (`pick(cs)` for `scope cs [&]C`, N-230).
    if (isManagedSlice(c, place.type) or isMarkedSpan(c, place.type)) {
        const elem_t = place.type.sym().instance.?.params[0].asPtr(*cy.Type);
        if (!mayHold(c, elem_t, target_t, 0)) return;
        return out.append(c.alloc, .{ .place = place, .ex = false, .node = node, .slice = true, .elems = true });
    }
    // A value cannot hold itself, and a borrow that it holds behind an option stops here (`?&T` is not managed), so the
    // depth is that of the declarations. Past it a slice is not marked (N-174 had 4, which missed 6 nested structs).
    if (depth > 16) return;
    if (isBorrowType(place.type)) {
        if (in_case) return;
        const child_t = place.type.getRefLikeChild() orelse return;
        return collectHeldSlices(c, try c.ir.newExpr(.deref, child_t, node, .{ .expr = place }), node, target_t, out, depth + 1, in_case);
    }
    switch (place.type.kind()) {
        .struct_t => {},
        // The payload of an option or a choice (`rows ?[][]int`, N-174). The mark reads it only for its case
        // (`caseFactor`).
        .option => {
            const option = place.type.cast(.option);
            if (option.zero_union or !option.child_t.isManaged()) return;
            return collectHeldSlices(c, try payloadPlace(c, place, option.child_t, 1, node), node, target_t, out, depth + 1, true);
        },
        .choice, .result => {
            for (place.type.cases().?) |case| {
                if (!case.payload_t.isManaged()) continue;
                try collectHeldSlices(c, try payloadPlace(c, place, case.payload_t, @intCast(case.val), node), node, target_t, out, depth + 1, true);
            }
            return;
        },
        else => return,
    }
    const fields = place.type.fields() orelse return;
    for (fields, 0..) |f, i| {
        if (!f.type.isManaged() and !f.type.info.borrow_only) continue;
        const field = try c.ir.newExpr(.field, f.type, node, .{ .rec = place, .idx = @intCast(i) });
        try collectHeldSlices(c, field, node, target_t, out, depth + 1, in_case);
    }
}

/// Whether a borrow in a value of type `t` can lead to a list.
fn borrowReachesList(c: *cy.Chunk, t: *cy.Type, depth: usize) bool {
    if (depth > 8) return true;
    if (t.isInstanceOf(c.sema.slice_tmpl) or isMarkedSpan(c, t)) return true;
    if (!t.info.borrow_only and !t.isManaged()) return false;
    switch (t.kind()) {
        .borrow, .ex_borrow, .pointer => return borrowReachesList(c, t.getRefLikeChild() orelse return true, depth + 1),
        .option => return borrowReachesList(c, t.cast(.option).child_t, depth + 1),
        .int, .float, .bool, .enum_t, .raw, .void, .never, .func_ptr, .func, .func_sym => return false,
        .struct_t => {
            if (t.id() == bt.Str) return false;
            const fields = t.fields() orelse return true;
            for (fields) |f| {
                if (borrowReachesList(c, f.type, depth + 1)) return true;
            }
            return false;
        },
        .choice, .result => {
            for (t.cases().?) |case| {
                if (borrowReachesList(c, case.payload_t, depth + 1)) return true;
            }
            return false;
        },
        else => return true,
    }
}

/// The payload of the case `tag` of the option or choice at `place`, as `.?` reads it (`unwrap_addr`).
fn payloadPlace(c: *cy.Chunk, place: *ir.Expr, payload_t: *cy.Type, tag: u8, node: *ast.Node) !*ir.Expr {
    const addr = try c.ir.newExpr(.address_of, try sema.getPtrType(c, place.type), node, .{ .expr = place });
    const ptr = try c.ir.newExpr(.unwrap_addr, try sema.getPtrType(c, payload_t), node, .{ .choice = addr, .tag = tag });
    return c.ir.newExpr(.deref, payload_t, node, .{ .expr = ptr });
}

/// Whether a borrow of a `target_t` can point into the memory of a value of type `t`, or behind it. Also true when the
/// types do not tell, which is the case for a target that holds borrows itself (a struct, a span) and for a deep type.
fn mayHold(c: *cy.Chunk, t: *cy.Type, target_t: *cy.Type, depth: usize) bool {
    if (t == target_t or depth > 6 or target_t.info.borrow_only) return true;
    if (!t.isManaged() and target_t.isManaged()) return false;
    // A borrow into a list points into its elements.
    if (t.isInstanceOf(c.sema.slice_tmpl)) return mayHold(c, t.sym().instance.?.params[0].asPtr(*cy.Type), target_t, depth + 1);
    switch (t.kind()) {
        .struct_t => {
            // A borrow into a `str` points to its bytes. A span of them holds a borrow and is handled above.
            if (t.id() == bt.Str) return target_t == c.sema.r8_t;
            const fields = t.fields() orelse return true;
            for (fields) |f| {
                if (mayHold(c, f.type, target_t, depth + 1)) return true;
            }
            return false;
        },
        .int, .float, .bool, .enum_t => return false,
        else => return true,
    }
}

/// The `scope` parameter of the function being analyzed.
fn scopeParam(c: *cy.Chunk) ?sema.LocalId {
    if (c.semaProcs.items.len == 0) return null;
    const proc = c.proc();
    const func = proc.func orelse return null;
    if (!func.isResolved()) return null;
    const idx = func.sig.scope_param_idx;
    if (idx == cy.NullU8) return null;
    return @intCast(proc.varStart + idx);
}

/// Checks that a `scope` function returns a borrow of a place behind a reference only through the reference that its
/// `scope` parameter is or points to (`&hr.xs[0]` of `scope hr &^H`, `&self.xs[0]` of `h.first()` for `h ^H`). The
/// caller marks the target of that reference (`ScopeReceiver.target`) while it keeps the borrow, and nothing behind the
/// target (N-12).
pub fn checkReturnHops(c: *cy.Chunk, expr: sema.ExprResult, pending_start: usize, param: sema.LocalId, node: *ast.Node) !void {
    const ref = valueDeep(c, expr) orelse sema_borrow.pendingDeep(c, pending_start) orelse
        deepCreated(c, expr.ir, param) orelse return;
    const param_name = c.varStack.items[param].name();
    var buf: [256]u8 = undefined;
    var w = std.Io.Writer.fixed(&buf);
    refText(c, &w, ref) catch {};
    const param_t = c.varStack.items[param].decl_t;
    if (!isBorrowType(param_t) and !isRef(param_t)) {
        return c.reportErrorFmt("Cannot return a borrow through `{}`. It can point to a place in `{}`, which is passed by value and ends with the call, or to a place behind another reference. Take a borrow as the `scope` parameter (`scope {} &T`), or return a value.", &.{v(w.buffered()), v(param_name), v(param_name)}, node);
    }
    return c.reportErrorFmt("Cannot return a borrow of a place behind `{}`. A `scope` function can only return borrows of places in `{}` or behind the reference that `{}` is or points to, because the caller checks only those. Return the reference (`^T`) instead.", &.{v(w.buffered()), v(param_name), v(param_name)}, node);
}

/// In a `scope` function, the first reference other than the `scope` parameter that the borrows of the value `expr`
/// go through (`deepRef`). The value can also be read from or through a local that holds such a borrow
/// (`Local.borrow_deep`), as in `pp.*` of `pp := &r` and `a[0]` of `a := [2]&str{&hr.next.?.xs[0], ...}`. The result is
/// then that local.
///
/// The borrow checker carries the result to the locals that keep the value (`sema_borrow.bindBorrowLocal`) and to the
/// parts of a value that a statement builds (`BorrowOwner.deep`), so that `checkReturnHops` sees it whichever way the
/// value flows.
pub fn valueDeep(c: *cy.Chunk, expr: sema.ExprResult) ?*ir.Expr {
    if (!expr.type.info.borrow_only) return null;
    const param = scopeParam(c) orelse return null;
    if (deepRef(c, expr.ir, param, true, 0)) |ref| return ref;
    const root = expr.recParentLocal() orelse return null;
    // A place in the memory of a `scope` parameter that is passed by value ends with the call (N-172).
    if (root == param and !isDeepLocal(c, param)) {
        if (sema_borrow.pointsIntoElems(c, expr.ir)) |container| return container;
        if (sema_borrow.pointsIntoFrame(c, expr)) return expr.ir;
    }
    if (root >= c.varStack.items.len or !isDeepLocal(c, root)) return null;
    return localIr(c, expr.ir, root) orelse expr.ir;
}

/// Rejects a local of a `scope` function that is declared before a loop and first gets a borrow behind another
/// reference (`Local.borrow_deep`) in the loop. In the next iteration, an earlier statement of the loop could copy that
/// borrow out of the local (`q = t; t = x`), which the single pass of the checker does not see. In the loop,
/// `borrow_deep` of such a local is only ever set and not cleared (`sema_assign` keeps it where blocks join), so
/// rejecting the first change is enough.
pub fn checkLoopDeep(c: *cy.Chunk, id: sema.LocalId, was_deep: bool, node: *ast.Node) !void {
    if (was_deep or !c.varStack.items[id].borrow_deep) return;
    if (scopeParam(c) == null) return;
    const loop = c.loopBlock(c.proc().block_start) orelse return;
    if (id >= c.semaBlocks.items[loop].varStart) return;
    const name = c.varStack.items[id].name();
    return c.reportErrorFmt("`{}` would carry a borrow of a place behind a reference other than the `scope` parameter into the next iteration of this loop, where a `scope` function cannot follow it. Declare `{}` in the loop, or keep a reference (`^T`) instead.", &.{v(name), v(name)}, node);
}

/// The read of the local `id` inside the path `expr` (`pp` of `pp.*`).
fn localIr(c: *cy.Chunk, expr: *ir.Expr, id: sema.LocalId) ?*ir.Expr {
    var cur = expr;
    var depth: usize = 0;
    while (depth < 32) : (depth += 1) {
        cur = substOrig(c, cur);
        switch (cur.code) {
            .local => {
                const l = c.varStack.items[id];
                return if (l.type == .local and l.inner.local.id == cur.cast(.local).id) cur else null;
            },
            .field => cur = cur.cast(.field).rec,
            .deref => cur = cur.cast(.deref).expr,
            .address_of => cur = cur.cast(.address_of).expr,
            .unwrap_nz => cur = cur.cast(.unwrap_nz).option,
            .unwrap_addr => cur = cur.cast(.unwrap_addr).choice,
            .bitcast => cur = cur.cast(.bitcast).expr,
            .lift => cur = cur.cast(.lift).child,
            .call => {
                const call = cur.cast(.call);
                if (call.numArgs == 0) return null;
                const idx = call.func.sig.scope_param_idx;
                cur = call.args[if (idx == cy.NullU8 or idx >= call.numArgs) 0 else idx];
            },
            else => return null,
        }
    }
    return null;
}

/// `deepRef` for a value that an `if` or `switch` expression or a `?else` default gives. Such a value is read out of a
/// local of the statement (`_temp`), so the borrows of places behind a reference that the statement wrote are looked at
/// (`Chunk.alias_created`), like in `keptPlaces`. A statement that only reads a local (`return r`) wrote none.
fn deepCreated(c: *cy.Chunk, expr: *ir.Expr, param: sema.LocalId) ?*ir.Expr {
    const src = substOrig(c, expr);
    if (src.code != .local) return null;
    const proc = c.semaProcs.items.len;
    // Only the borrows of this statement. Those of the statements around it (the head of an `if`) are not returned
    // here.
    for (c.alias_created.items[@min(c.alias_stmt_created, c.alias_created.items.len)..]) |e| {
        if (e.proc != proc or e.slice or e.arg_only or e.call_only) continue;
        if (deepRef(c, e.expr, param, true, 0)) |ref| return ref;
    }
    return null;
}

/// The source of the reference `ref` for a message. The node of a field is its name only (`h` of `w.h`).
fn refText(c: *cy.Chunk, w: *std.Io.Writer, ref: *ir.Expr) !void {
    if (ref.code == .field) {
        const rec = ref.cast(.field).rec;
        if (rec.node != ref.node) {
            try refText(c, w, rec);
            try w.writeByte('.');
        }
    }
    try w.writeAll(placeText(c, ref.node));
}

/// Whether `ptr` is the `scope` parameter `param` (`scope h ^H`) or its target (`hr.*` of `scope hr &^H`).
fn isParamRef(c: *cy.Chunk, ptr: *ir.Expr, param: sema.LocalId) bool {
    var cur = substOrig(c, ptr);
    if (cur.code == .deref) cur = substOrig(c, cur.cast(.deref).expr);
    if (cur.code != .local) return false;
    const id = liveLocalOfIr(c, cur.cast(.local).id) orelse return false;
    if (id == param) return true;
    // A borrow of another type than the parameter's points at a reference in what the parameter lends
    // (`p := &self.d` of `scope self &B`), which the caller does not check.
    const param_t = c.varStack.items[param].decl_t;
    const param_ref_t = if (isRef(param_t)) param_t else param_t.getRefLikeChild() orelse return false;
    if (ptr.type.id() != param_ref_t.id()) return false;
    // A borrow local that marks nothing (`hr2 := hr`) points where the `scope` parameter does, because the borrow
    // checker ties it to the parameter. A local that borrows a place behind a reference (`n := &hr.next.?`) has a mark.
    if (c.varStack.items[id].decl_t.kind() != .borrow and c.varStack.items[id].decl_t.kind() != .ex_borrow) return false;
    for (c.alias_holders.items) |h| {
        if (h.holder == id) return false;
    }
    return true;
}

/// `place`, read from where `holdPointer` took the reference that its path starts from, when that was moved into a
/// hidden local of the statement (`Chunk.alias_ptr_subst`) from a local of the program (`hd.r`). A reference that a
/// global holds can be replaced by a call after the statement, so its copy stays (`globalRefCopyRoot`, N-241).
fn unsubstPlace(c: *cy.Chunk, place: *ir.Expr) !*ir.Expr {
    const root = placeLocalRoot(place) orelse return place;
    if (root.code != .local or substOrig(c, root) == root) return place;
    const orig = clonePlace2(c, place, true) catch |err| switch (err) {
        error.Unexpected => return place,
        else => return err,
    };
    // A variable that a lambda captured (`p.fm()` in `fn(): r := p.fm()`, N-351), also a part of it (`hd.r.fm()`).
    if (capturedRoot(substOrig(c, root))) return orig;
    const orig_root = placeLocalRoot(orig) orelse return place;
    if (orig_root.code != .local) return place;
    const id = liveLocalOfIr(c, orig_root.cast(.local).id) orelse return place;
    if (c.varStack.items[id].inner.local.hidden) return place;
    return orig;
}

/// Whether the path `expr` starts from a variable that a lambda captured.
fn capturedRoot(expr: *ir.Expr) bool {
    var cur = expr;
    var n: usize = 0;
    while (n < 64) : (n += 1) {
        cur = switch (cur.code) {
            .captured => return true,
            .field => cur.cast(.field).rec,
            .deref => cur.cast(.deref).expr,
            .unwrap_nz => cur.cast(.unwrap_nz).option,
            .unwrap_addr => cur.cast(.unwrap_addr).choice,
            .address_of => cur.cast(.address_of).expr,
            .retain => cur.cast(.retain).expr,
            .call => blk: {
                const call = cur.cast(.call);
                if (call.numArgs != 2 or !std.mem.eql(u8, call.func.name(), "@index_addr")) return false;
                break :blk call.args[0];
            },
            else => return false,
        };
    }
    return false;
}

/// The expression that `holdPointer` moved into the hidden local `expr` for the statement, or `expr`.
fn substOrig(c: *cy.Chunk, expr: *ir.Expr) *ir.Expr {
    var cur = expr;
    outer: while (cur.code == .local) {
        for (c.alias_ptr_subst.items) |sub| {
            if (sub.local == cur) {
                cur = sub.orig;
                continue :outer;
            }
        }
        break;
    }
    return cur;
}

/// The first reference that the borrows of the value `expr_` go through and that is not `isParamRef`, or null. `lent`
/// is true when the value is given as a borrow. A reference given like that lends its target. A reference that a struct
/// holds (`It{w: self, cur: self.h}`) is a copy that keeps its target alive, so it does not count.
fn deepRef(c: *cy.Chunk, expr_: *ir.Expr, param: sema.LocalId, lent: bool, depth: usize) ?*ir.Expr {
    const expr = substOrig(c, expr_);
    // A value that is too deep to follow (`id(id(...))`) is rejected, not let through.
    if (depth > 16) return expr;
    if (isRef(expr.type)) {
        if (!lent) return null;
        // For a `^T` given as a `^Dyn[T]` (`go(self.h)` of `scope d ^Dyn[T]`), follow the reference that was converted.
        if (expr.code == .trait) return deepRef(c, expr.cast(.trait).ref, param, true, depth + 1);
        const ref = uncopied(c, expr);
        // The `^Dyn[T]` can also be one that the call holds (`holdScopeRef`). Follow the reference in it.
        if (ref.code == .trait) return deepRef(c, ref.cast(.trait).ref, param, true, depth + 1);
        return if (isParamRef(c, ref, param)) null else ref;
    }
    // A borrow read out of what a `scope` call returned (`self.h.res()!`, N-165).
    switch (expr.code) {
        .field, .deref, .unwrap_nz, .case, .local => if (expr.type.info.borrow_only) {
            if (tempCallUnder(c, expr)) |call| {
                if (deepRef(c, call, param, lent, depth + 1)) |ref| return ref;
            }
        },
        else => {},
    }
    switch (expr.code) {
        .address_of => return deepPlace(c, expr.cast(.address_of).expr, param, depth + 1),
        .bitcast => return deepRef(c, expr.cast(.bitcast).expr, param, lent, depth + 1),
        .lift => return deepRef(c, expr.cast(.lift).child, param, lent, depth + 1),
        .init_case => return deepRef(c, expr.cast(.init_case).child, param, lent, depth + 1),
        .init => {
            const init = expr.cast(.init);
            for (init.args[0..init.nargs]) |arg| {
                if (deepRef(c, arg, param, false, depth + 1)) |ref| return ref;
            }
            return null;
        },
        .local => {
            // A local that holds a borrow of a place behind a reference (`r := &hr.next.?.xs[0]`).
            const id = liveLocalOfIr(c, expr.cast(.local).id) orelse return null;
            return if (isDeepLocal(c, id)) expr else null;
        },
        // A borrow read out of a local that holds it (`b.p` of `b := B{p: &hr.next.?.xs[0]}`, `o.?` of
        // `o := hr.next.?.opt()`).
        .field => {
            const rec = expr.cast(.field).rec;
            return switch (rec.type.kind()) {
                .pointer, .borrow, .ex_borrow => null,
                else => deepRef(c, rec, param, false, depth + 1),
            };
        },
        .unwrap_nz => return deepRef(c, expr.cast(.unwrap_nz).option, param, false, depth + 1),
        .deref => {
            const inner = substOrig(c, expr.cast(.deref).expr);
            if (inner.code == .call and expr.type.info.borrow_only) {
                // For a borrow in an element of a container (`ls[0]` of `ls []&str`), follow what the container holds.
                const call = inner.cast(.call);
                if (call.numArgs == 0 or !builtinIndex(c, call.func)) return null;
                const rec = substOrig(c, call.args[0]);
                return deepRef(c, if (rec.code == .address_of) rec.cast(.address_of).expr else rec, param, false, depth + 1);
            }
            if (inner.code != .unwrap_addr) return null;
            const choice = substOrig(c, inner.cast(.unwrap_addr).choice);
            if (choice.code != .address_of) return null;
            return deepRef(c, choice.cast(.address_of).expr, param, false, depth + 1);
        },
        .call => {
            const call = expr.cast(.call);
            const idx = call.func.sig.scope_param_idx;
            if (idx == cy.NullU8 or idx >= call.numArgs) return null;
            const arg = call.args[idx];
            const params = call.func.sig.params();
            const param_t = if (idx < params.len) params[idx].get_type() else return null;
            return deepScopeArg(c, arg, param_t, param, depth);
        },
        .call_trait => {
            const call = expr.cast(.call_trait);
            if (call.scope_idx != cy.NullU8 and call.scope_idx != 0) {
                // The result borrows another argument (`d.sel(&s)`).
                if (call.scope_idx >= call.nargs) return null;
                const arg = call.args[call.scope_idx];
                return deepScopeArg(c, arg, arg.type, param, depth);
            }
            const rec = substOrig(c, call.trait);
            // The object of a `^Dyn[T]` is behind that reference, like the target of a `^T` (N-160).
            if (rec.type.kind() == .ref_trait) return if (isParamRef(c, rec, param)) null else rec;
            return deepRef(c, rec, param, true, depth + 1);
        },
        // The object of a `^Dyn[T]` is behind that reference.
        .trait => return deepRef(c, expr.cast(.trait).ref, param, lent, depth + 1),
        else => return null,
    }
}

/// `deepRef` of the `scope` argument `arg` of a call, which is given for a parameter of `param_t`.
fn deepScopeArg(c: *cy.Chunk, arg: *ir.Expr, param_t: *cy.Type, param: sema.LocalId, depth: usize) ?*ir.Expr {
    if (arg.code == .address_of) {
        const place = arg.cast(.address_of).expr;
        if (deepPlace(c, place, param, depth + 1)) |ref| return ref;
        // The callee can return a borrow behind the reference at the place (`pick(&hr.next)`).
        if (isRef(place.type) and !isParamRef(c, place, param)) return place;
        return null;
    }
    if (deepRef(c, arg, param, true, depth + 1)) |ref| return ref;
    // When the argument is a borrow of a reference (`pick(hr)` of `scope hr &^H`), the callee can go through that
    // reference.
    if (isRef(param_t)) return null;
    const child_t = param_t.getRefLikeChild() orelse return null;
    if (!isRef(child_t)) return null;
    const arg_ = substOrig(c, arg);
    if (arg_.code == .local and liveLocalOfIr(c, arg_.cast(.local).id) == param) return null;
    return arg_;
}

/// The reference that `expr` copies to give it by value (`go(d)`), or `expr` when it is no copy. The copy refers to the
/// same object.
fn uncopied(c: *cy.Chunk, expr: *ir.Expr) *ir.Expr {
    const src = copiedFrom(c, expr);
    return if (src == expr) expr else substOrig(c, src);
}

/// `uncopied`, except that for a reference that is held for the statement (`holdScopeRef`) the result is the hidden
/// local that holds it.
fn copiedFrom(c: *cy.Chunk, expr: *ir.Expr) *ir.Expr {
    if (expr.code == .retain) return expr.cast(.retain).expr;
    if (expr.code != .call) return expr;
    const call = expr.cast(.call);
    if (call.numArgs != 1 or call.args[0].code != .address_of or !builtinFunc(c, call.func, "@copy")) return expr;
    return call.args[0].cast(.address_of).expr;
}

/// Whether a value of the type keeps an object alive: `^T` or `^Dyn[T]`.
fn isRef(type_: *cy.Type) bool {
    return type_.isRefPointer() or type_.kind() == .ref_trait;
}

/// The first reference on the path to `place` that is not `isParamRef`, or null.
fn deepPlace(c: *cy.Chunk, place: *ir.Expr, param: sema.LocalId, depth: usize) ?*ir.Expr {
    if (depth > 16) return place;
    // An element of what a `scope` call returned (`&self.h.items()[0]`, N-165).
    if (tempCallUnder(c, place)) |call| {
        if (deepRef(c, call, param, true, depth + 1)) |ref| return ref;
    }
    var cur = place;
    while (true) {
        switch (cur.code) {
            .field => {
                const rec = cur.cast(.field).rec;
                switch (rec.type.kind()) {
                    .pointer => {
                        if (!rec.type.isRefPointer() or isParamRef(c, rec, param)) return null;
                        return rec;
                    },
                    .borrow, .ex_borrow => return deepRef(c, rec, param, true, depth + 1),
                    else => cur = rec,
                }
            },
            .deref => {
                const inner = cur.cast(.deref).expr;
                if (inner.code == .call) {
                    // An element of a list or a map: its container.
                    const call = inner.cast(.call);
                    if (call.numArgs == 0) return null;
                    const rec = call.args[0];
                    if (rec.code != .address_of) return deepRef(c, rec, param, true, depth + 1);
                    cur = rec.cast(.address_of).expr;
                    // An element of a span is where the span points, not in the span (`k := self.o.its()`, then `&k[0]`).
                    if (sema.isSpanLike(c, cur.type)) return deepRef(c, cur, param, true, depth + 1);
                    continue;
                }
                switch (inner.type.kind()) {
                    .pointer => {
                        if (!inner.type.isRefPointer() or isParamRef(c, inner, param)) return null;
                        return inner;
                    },
                    .borrow, .ex_borrow => return deepRef(c, inner, param, true, depth + 1),
                    else => return null,
                }
            },
            .unwrap_nz => cur = cur.cast(.unwrap_nz).option,
            .unwrap_addr => cur = cur.cast(.unwrap_addr).choice,
            else => return null,
        }
    }
}


