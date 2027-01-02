const std = @import("std");
const cy = @import("cyber.zig");
const ir = cy.ir;
const rt = cy.rt;
const bt = cy.types.BuiltinTypes;
const sema_func = cy.sema_func;
const Argument = cy.sema_func.Argument;
const fmt = cy.fmt;
const v = fmt.v;
const ast = cy.ast;
const Sym = cy.Sym;
const sema = cy.sema;
const sema_stmt = cy.sema_stmt;
const sema_local = cy.sema_local;
const sema_expr = cy.sema_expr;
const sema_hint = cy.sema_hint;
const sema_assign = cy.sema_assign;
const sema_access = cy.sema_access;
const sema_move = cy.sema_move;
const sema_init = cy.sema_init;

/// A method call `recv.method(args)`: the receiver node and the method name.
const MethodCall = struct {
    recv: *ast.Node,
    method: []const u8,
};

fn methodCallOf(node: *ast.Node) ?MethodCall {
    if (node.type() != .callExpr) return null;
    const call = node.cast(.callExpr);
    if (call.callee.type() != .accessExpr) return null;
    const access = call.callee.cast(.accessExpr);
    if (access.right.type() != .ident) return null;
    return .{ .recv = access.left, .method = access.right.cast(.ident).name.slice() };
}

/// The `Slice` methods that return a new list, paired with the method that changes the receiver in place.
const slice_new_value_methods = [_][2][]const u8{
    .{ "appended", "append" }, .{ "inserted", "insert" }, .{ "removed", "remove" },
};

/// The `Slice` methods that change the receiver in place and return nothing. Before 0.4.15 they returned the new list.
const slice_in_place_methods = [_][]const u8{ "append", "insert", "remove", "clear", "size_down", "size_up" };

/// `src` with the method name `from` after the receiver replaced by `to`: `xs.appended(2)` -> `xs.append(2)`.
fn renameMethodSrc(buf: []u8, src: []const u8, recv: []const u8, from: []const u8, to: []const u8) ?[]const u8 {
    if (!std.mem.startsWith(u8, src, recv)) return null;
    const rest = src[recv.len..];
    if (!std.mem.startsWith(u8, rest, ".") or !std.mem.startsWith(u8, rest[1..], from)) return null;
    return std.fmt.bufPrint(buf, "{s}.{s}{s}", .{recv, to, rest[1 + from.len..]}) catch null;
}

var rename_buf: [160]u8 = undefined;

/// Reports `_ = xs.appended(v)` or a bare `xs.appended(v)`. The methods that return a new list leave the receiver as
/// it was, so a dropped result is a lost update: the in-place method was meant.
pub fn checkDroppedSliceResult(c: *cy.Chunk, expr_t: *cy.Type, node: *ast.Node) !void {
    const mc = methodCallOf(node) orelse return;
    const instance = expr_t.sym().instance orelse return;
    if (instance.getSymTemplate() != c.sema.slice_tmpl) return;
    for (slice_new_value_methods) |pair| {
        if (!std.mem.eql(u8, mc.method, pair[0])) continue;
        const recv = c.nodeString(mc.recv);
        if (renameMethodSrc(&rename_buf, c.nodeString(node), recv, pair[0], pair[1])) |fixed| {
            if (recv.len <= 40) {
                return c.reportErrorFmt("`{}` returns a new list and leaves `{}` as it was. To change `{}` in place, write `{}`.", &.{v(pair[0]), v(recv), v(recv), v(fixed)}, node);
            }
        }
        return c.reportErrorFmt("`{}` returns a new list and leaves the receiver as it was. To change it in place, call `{}`.", &.{v(pair[0]), v(pair[1])}, node);
    }
}

/// Checks a `void` call where a value was expected. It is `checkSliceInPlaceResult` for an assignment, which names
/// the assigned variable when that is the receiver (`xs = xs.append(v)`).
pub fn checkSliceInPlaceAssign(c: *cy.Chunk, node: *ast.Node) !void {
    try checkSliceInPlaceResult(c, c.sema.void_t, node, if (c.assign_right == node) c.assign_target else null, false);
}

/// Whether `node` is a call of a method of a `Slice` that returned nothing. The call is the last one that sema
/// analyzed (`Chunk.slice_void_call`), so this is asked right after the call.
fn isSliceVoidCall(c: *cy.Chunk, node: *ast.Node) bool {
    return c.slice_void_call == node;
}

/// Whether the methods of `sym` are methods of a `Slice`.
fn isSliceMethodSym(c: *cy.Chunk, sym: *cy.sym.FuncSym) bool {
    const type_sym = sym.head.parent orelse return false;
    const type_ = type_sym.getStaticType() orelse return false;
    const instance = type_.sym().instance orelse return false;
    return instance.type == .sym and instance.getSymTemplate() == c.sema.slice_tmpl;
}

/// Reports `xs = xs.append(v)` or `ys := xs.append(v)`, the form from before 0.4.15. `append` and the other resize
/// methods of `Slice` now change the receiver in place and return nothing. `res_t` is the type of the call. `left` is
/// the assigned variable, or null for a declaration or another place. `must_be_slice` is for a place where a `void`
/// value is not an error by itself (a declaration): only a call of a `Slice` method is reported there.
pub fn checkSliceInPlaceResult(c: *cy.Chunk, res_t: *cy.Type, node: *ast.Node, left: ?*ast.Node, must_be_slice: bool) !void {
    if (res_t.id() != bt.Void) return;
    const mc = methodCallOf(node) orelse return;
    var found = false;
    for (slice_in_place_methods) |m| {
        if (std.mem.eql(u8, mc.method, m)) found = true;
    }
    if (!found) return;
    // The receiver is a `Slice`, so the message can name the method that returns a new list.
    const slice_recv = isSliceVoidCall(c, node);
    if (must_be_slice and !slice_recv) return;
    const recv = c.nodeString(mc.recv);
    const call_src = c.nodeString(node);
    if (recv.len > 40 or call_src.len > 80) {
        return c.reportErrorFmt("`{}` changes the receiver in place and returns nothing. Call it as a statement.", &.{v(mc.method)}, node);
    }
    if (left) |left_n| {
        if (std.mem.eql(u8, c.nodeString(left_n), recv)) {
            // The fix replaces the assignment `xs = xs.append(v)` with the call.
            return c.reportErrorFix("`{}` changes `{}` in place and returns nothing. Write `{}` as a statement.", &.{v(mc.method), v(recv), v(call_src)}, node, .{
                .pos = left_n.pos(),
                .end_pos = node.end(),
                .text = call_src,
            });
        }
    }
    if (slice_recv) for (slice_new_value_methods) |pair| {
        if (!std.mem.eql(u8, mc.method, pair[1])) continue;
        if (renameMethodSrc(&rename_buf, call_src, recv, pair[1], pair[0])) |new_src| {
            return c.reportErrorFmt("`{}` changes `{}` in place and returns nothing. Write `{}` as a statement, or `{}` for a new list that leaves `{}` as it was.", &.{
                v(mc.method), v(recv), v(call_src), v(new_src), v(recv),
            }, node);
        }
    };
    return c.reportErrorFmt("`{}` changes `{}` in place and returns nothing. Write `{}` as a statement.", &.{v(mc.method), v(recv), v(call_src)}, node);
}

/// Whether `node` is a variable or a field path (`xs`, `self.out`). Sema of such a node has no side effects, so
/// `semaOpAssignMethod` can look at its type and still fall back to `x = x op y`.
fn isPlainPlace(node: *ast.Node) bool {
    return switch (node.type()) {
        .ident => true,
        .accessExpr => isPlainPlace(node.cast(.accessExpr).left),
        // `xs.*` of a borrow `&&[]T` parameter: without the method, `xs.* += x` would copy the whole slice.
        .deref => isPlainPlace(node.cast(.deref).left),
        else => false,
    };
}

/// `x op= y` calls the `op=` method of the type of `x` when the type declares one, so that the type can
/// change `x` in place (`Slice` appends in place for `+=`). Otherwise `x op= y` is `x = x op y` and this
/// returns false.
pub fn semaOpAssignMethod(c: *cy.Chunk, node: *ast.Node) !bool {
    const stmt = node.cast(.op_assign_stmt);
    if (!isPlainPlace(stmt.left)) return false;
    return semaOpAssignMethodOn(c, node, false);
}

/// `semaOpAssignMethod` for a place whose parts are read once: a name and its fields, or an element (`rows[i]`)
/// whose container and index `semaAssignStmt` holds in hidden locals first (`stabilizeOpAssignLeft`).
/// With `need_place`, the element must be a place. An `@index` that gives a copy (`ArrayStore`, a type with
/// `@set_index`) goes through `x = x op y`, which writes the new value back.
pub fn semaOpAssignMethodOn(c: *cy.Chunk, node: *ast.Node, need_place: bool) !bool {
    const stmt = node.cast(.op_assign_stmt);
    var name_buf: [8]u8 = undefined;
    const name = std.fmt.bufPrint(&name_buf, "{s}=", .{stmt.op.name()}) catch return false;
    const var_start = c.varStack.items.len;
    // When the type has no such method, what the analysis of the left side generated is discarded (`sema_func.Probe`),
    // and the caller analyzes the left side again.
    const probe = try sema_func.Probe.begin(c);
    var probe_open = true;
    defer if (probe_open) probe.keep(c);
    // `place_trial` keeps the keys of the path out of statements where it can (`Chunk.place_trial`).
    const saved_trial = c.place_trial;
    c.place_trial = true;
    const left_res = c.semaExprSkipSym(stmt.left, .{});
    c.place_trial = saved_trial;
    const left = try left_res;
    const has_method = has: {
        if (left.resType == .sym) break :has null;
        if (need_place and !left.addressable) break :has null;
        switch (left.type.kind()) {
            // A reference keeps the guided error of `x = x op y` (`checkRefOperand`).
            .int, .raw, .float, .pointer => break :has null,
            else => {},
        }
        break :has try c.accessResolvedSym(left.type, name, node);
    };
    probe_open = false;
    const sym = has_method orelse {
        probe.discard(c);
        return false;
    };
    probe.keep(c);
    const func_sym = try requireFuncSym(c, sym, node);
    const res = try c.semaCallFuncSymRec(func_sym, stmt.left, left, &.{ stmt.right }, false, node);
    const is_void = res.resType == .ct_value and res.data.ct_value.type.id() == bt.Void;
    if (!is_void and res.type.id() != bt.Void and res.type.id() != bt.Never) {
        // The statement has no place for a value, and `_ = x op= y` is not a statement.
        const ret_name = try c.sema.allocTypeName(res.type);
        defer c.alloc.free(ret_name);
        const rec_name = try c.sema.allocTypeName(left.type);
        defer c.alloc.free(rec_name);
        return c.reportErrorFmt("The `{}` method of `{}` returns `{}`, but an `x {} y` statement cannot use or drop the value. Declare the method without a return type.", &.{v(name), v(rec_name), v(ret_name), v(name)}, node);
    }
    try sema_stmt.semaExprStmtEnd(c, res, var_start, node);
    return true;
}

pub fn requireFuncSym(c: *cy.Chunk, sym: *Sym, node: *ast.Node) !*cy.sym.FuncSym {
    if (sym.type != .func) {
        return c.reportErrorFmt("Expected `{}` to be a function.", &.{v(sym.name())}, node);
    }
    return sym.cast(.func);
}

// Invoke a type's sym as the callee.
fn callTypeInit(c: *cy.Chunk, sym: *Sym, sym_n: *ast.Node, args: []const *ast.Node, req_value: bool, node: *ast.Node) !sema.ExprResult {
    const call_sym = try c.getResolvedSymOrFail(sym, "@init", sym_n);
    if (call_sym.type == .func) {
        return c.semaCallFuncSym(call_sym.cast(.func), args, req_value, node);
    } else if (call_sym.type == .func_template) {
        // const template = call_sym.cast(.func_template);
        // if (template.callable) {
        //     return c.semaCallGenericFunc(template, args, req_value, node);
        // }
    }
    return c.reportErrorFmt("Expected `{}` to be a function.", &.{v(sym.name())}, node);
}

pub fn callSym(c: *cy.Chunk, sym: *Sym, sym_node: *ast.Node, args: []*ast.Node, req_value: bool, node: *ast.Node) !sema.ExprResult {
    try sema_local.referenceSym(c, sym, sym_node);
    switch (sym.type) {
        .func => {
            const funcSym = sym.cast(.func);
            return c.semaCallFuncSym(funcSym, args, req_value, node);
        },
        .func_template => {
            // A call does not infer the parameters of `fn f[T Any]`, only those declared with `%T`.
            const name = sym.name();
            return c.reportErrorFmt("`{}` is a function template, so a call does not infer its template parameters. Give them, `{}[int](...)`, or declare them in the parameter types with `%`, `fn {}(x %T)`.", &.{v(name), v(name), v(name)}, sym_node);
        },
        .variant_func => {
            return c.reportErrorFmt("The function `{}` belongs to the instances of a template. Expand the template first.", &.{v(sym.name())}, sym_node);
        },
        .type_const => {
            // `Al(3)` for `type Al const: return Foo` is `Foo(3)`.
            const type_const = sym.cast(.type_const);
            try cy.sema_type.resolve_type_const2(c, type_const, sym_node);
            return callSym(c, @ptrCast(type_const.type.sym()), sym_node, args, req_value, node);
        },
        .type,
        .template => {
            return callTypeInit(c, sym, sym_node, args, req_value, node);
        },
        .union_case => {
            const case = sym.cast(.union_case);
            if (case.payload_t == c.sema.void_t) {
                return c.reportErrorFmt("This `cunion` case has no payload. Write it without `(...)`.", &.{}, sym_node);
            }
            if (args.len != 1) {
                return c.reportErrorFmt("A case with a payload takes one argument, found {}.", &.{v(args.len)}, sym_node);
            }
            var payload = try c.semaExprCstr(args[0], case.payload_t);
            payload = try sema_move.semaOwn(c, payload, args[0]);
            return sema_init.semaInitCunionCase(c, case.type, case.idx, payload, node);
        },
        .const_ => {
            // `const K = h`: `K(1)` is `h(1)`.
            const const_ = sym.cast(.const_);
            const src_chunk = c.compiler.chunks.items[const_.head.declNode().src()];
            try cy.sema_resolve.resolveConst(src_chunk, const_);
            if (const_.type.kind() == .func_sym) {
                const func = const_.value.asPtr(*cy.Func);
                const res = try sema_func.matchFunc(c, func, &.{}, args, req_value, node);
                if (res.kind == .ct) return res.data.ct;
                return c.semaCallFuncResult(.{ .func = res.func, .kind = res.kind, .data = res.data }, node);
            }
        },
        .choice_case => {
            const case = sym.cast(.choice_case);
            if (case.payload_t == c.sema.void_t) {
                return c.reportErrorFmt("This choice case has no payload. Write it without `(...)`.", &.{}, sym_node);
            }
            if (args.len != 1) {
                return c.reportErrorFmt("A case with a payload takes one argument, found {}.", &.{v(args.len)}, sym_node);
            }
            var payload = try c.semaExprCstr(args[0], case.payload_t);
            payload = try sema_move.semaOwn(c, payload, args[0]);
            return sema_init.semaInitChoice(c, case.type, case.idx, case.val, payload, node);
        },
        .userVar,
        .hostVar => {
            var callee = try sema_expr.symbol(c, sym, true, sym_node);
            callee = try sema_move.semaOwn(c, callee, sym_node);
            return c.semaCallValue(callee, sym_node, args, node);
        },
        else => {},
    }
    // try pushCallArgs(c, node.data.callExpr.argHead, numArgs, true);
    return c.reportErrorFmt("A symbol of this kind cannot be called: `{}`.", &.{v(sym.type)}, sym_node);
}

/// Whether `func` can be a value. The others have no runtime function to point to.
pub fn isFuncValue(func: *cy.Func) bool {
    return switch (func.type) {
        .generic, .host_const_eval, .host_builtin, .reserved, .trait, .vm_extern_variant => false,
        else => true,
    };
}

pub fn sema_func_sym(c: *cy.Chunk, func: *cy.Func, prefer_ct_sym: bool, opt_target: ?*cy.Type, node: *ast.Node) !sema.ExprResult {
    const ptr_t = try cy.sema.getFuncPtrType(c, func.sig);
    if (prefer_ct_sym) {
        return sema.ExprResult.initCustom(undefined, .func, ptr_t, .{ .func = func });
    }
    if (!isFuncValue(func)) {
        return c.reportErrorFmt("The function `{}` cannot be used as a value.", &.{v(func.name())}, node);
    }
    // A function value is code like a call: a body that failed has no IR to point to.
    try checkCallee(c, func, node);
    func.info.escaped = true;
    var loc = try c.ir.newExpr(.func_ptr, ptr_t, node, .{ .func = func });
    var res = sema.ExprResult.initCustom(loc, .func, ptr_t, .{ .func = func });
    if (opt_target) |target_t| {
        if (target_t.kind() == .func and cy.sema_err.sigFits(func.sig, target_t.cast(.func).sig)) {
            if (func.sig != target_t.cast(.func).sig) {
                // A smaller error set of the return type: the same function under the target's signature.
                loc.type = try cy.sema.getFuncPtrType(c, target_t.cast(.func).sig);
            }
            loc = try c.ir.newExpr(.func, target_t, node, .{
                .expr = res.ir,
            });
            res = sema.ExprResult.initOwned(loc);
        }
    }
    return res;
}

/// First arg contains the receiver.
pub fn semaCallFuncSymRec2(c: *cy.Chunk, sym: *cy.sym.FuncSym, args: []const Argument, node: *ast.Node) !sema.ExprResult {
    if (sym.first.type == .trait) {
        // A receiver that the trait function can replace (a global, a place behind `^T`) is held (N-87).
        var held_args: [4]Argument = undefined;
        var call_args = args;
        if (args.len > 0 and args.len <= held_args.len and (args[0].type == .receiver or args[0].type == .pre_resolved)) {
            const rec_res = if (args[0].type == .receiver) args[0].data.receiver else args[0].data.pre_resolved;
            if (rec_res.type.kind() == .ref_trait and !rec_res.owned and calleeRoot(rec_res.ir) == .changeable) {
                @memcpy(held_args[0..args.len], args);
                const held = try holdCallee(c, rec_res, args[0].node);
                if (args[0].type == .receiver) held_args[0].data = .{ .receiver = held } else held_args[0].data = .{ .pre_resolved = held };
                call_args = held_args[0..args.len];
            }
        }
        // Trait function will always match first argument.
        const res = try sema_func.matchFuncSym(c, sym, call_args, &.{}, false, node);
        try cy.global_init.recordIndirectCall(c);
        const loc = try c.ir.newExpr(.call_trait, res.func.sig.ret, node, .{
            .trait = res.data.rt.args[0], // The receiver after `matchFuncSym`: a temporary is released.
            .vtable_idx = @intCast(res.func.data.trait.vtable_idx),
            .scope_idx = res.func.sig.scope_param_idx,
            .nargs = @intCast(res.data.rt.nargs),
            .args = res.data.rt.args,
        });
        try semaCancelPad(c, @intFromPtr(loc), node);
        const rec_res: ?sema.ExprResult = switch (call_args[0].type) {
            .receiver => call_args[0].data.receiver,
            .pre_resolved => call_args[0].data.pre_resolved,
            else => null,
        };
        const out = traitCallResult(c, loc, if (rec_res) |*r| r.recParentLocal() else null, res.data.rt.ret_parent_scope_local);
        return cy.sema_alias.endCallMarks(c, out, node);
    } else {
        return sema_func.matchFuncSym2(c, sym, args, &.{}, false, node);
    }
}

pub fn semaCallFuncSymRec(c: *cy.Chunk, sym: *cy.sym.FuncSym, rec: *ast.Node, rec_res: sema.ExprResult,
    args: []const *ast.Node, req_value: bool, node: *ast.Node) !sema.ExprResult {
    const saved_rec = c.global_take_rec;
    const saved_args = c.global_take_args;
    const saved_take = c.global_take;
    c.global_take_rec = rec;
    c.global_take_args = args;
    c.global_take = null;
    defer {
        c.global_take_rec = saved_rec;
        c.global_take_args = saved_args;
        c.global_take = saved_take;
    }
    if (try reuseSliceBuffer(c, sym, rec, rec_res, args, node)) |res| return res;
    const res = try semaCallFuncSymRecInner(c, sym, rec, rec_res, args, req_value, node);
    if (res.type.id() == bt.Void and isSliceMethodSym(c, sym)) {
        c.slice_void_call = node;
    }
    if (c.global_take) |take| {
        return sema_move.restoreGlobal(c, take, res, node);
    }
    return res;
}

/// Reuses the buffer of a local for a new-list method of `Slice` (`appended`, `inserted`, `removed`, `+`) on the last
/// use of the local. `xs.appended(v)` becomes `_reuse := move xs` and `_reuse.append(v)`, which copies only when
/// another value shares the buffer. The result is the same, without the copy. The last use is the only name of the
/// local in its statement, and no later statement of the block names the local. Returns null when the call does not
/// qualify. See `docs/decisions/project_last_use.md` "B".
fn reuseSliceBuffer(c: *cy.Chunk, sym: *cy.sym.FuncSym, rec: *ast.Node, rec_res: sema.ExprResult, args: []const *ast.Node,
    node: *ast.Node) anyerror!?sema.ExprResult {
    const name = sym.head.name();
    const in_place: []const u8 = if (std.mem.eql(u8, name, "appended"))
        "append"
    else if (std.mem.eql(u8, name, "inserted"))
        "insert"
    else if (std.mem.eql(u8, name, "removed"))
        "remove"
    else if (std.mem.eql(u8, name, "+"))
        "+="
    else
        return null;
    if (!isSliceMethodSym(c, sym)) return null;
    if (rec.type() != .ident or rec_res.resType != .value_local or rec_res.ir.code != .local) return null;
    const id = rec_res.data.value_local;
    const local = c.varStack.items[id];
    if (local.type != .local or local.inner.local.hidden) return null;
    // A `Slice` value, not a reference or a borrow of one.
    if (local.decl_t != rec_res.type or local.decl_t.isObjectLike() or local.decl_t.info.borrow_only) return null;
    if (local.active_borrows > 0 or local.active_ex_borrows > 0 or local.has_inactive_struct_fields) return null;
    if (c.vm.config.persist_main and c.proc().func == null and c.semaBlocks.items.len == 1) return null;
    // Two forms qualify. The local is of this block, and this statement of the block is its last use.
    // Or the statement assigns the result to the local (`xs = xs.appended(v)`), from any block. The left side and
    // the receiver are then the only names of the local in the statement.
    const ctx = c.stmt_ctx;
    if (ctx.stmts.len == 0 or ctx.block != c.semaBlocks.items.len - 1) return null;
    const text = sema_stmt.stmtText(c, ctx.stmts, ctx.idx) orelse return null;
    if (sema_assign.movesIntoAssign(c, id) and assignsToName(ctx.stmts[ctx.idx], local.name())) {
        if (sema_stmt.countNames(text, local.name()) != 2) return null;
        // The local is moved before the arguments, and the assignment gives it a value after them. A jump from in
        // between would leave the local moved in code where it is still declared (`checkAssignMoveJump`).
        // The user wrote no move, so the statement copies instead.
        if (canLeaveAssign(c, text, id)) return null;
    } else {
        if (id < c.block().varStart) return null;
        if (sema_stmt.countNames(text, local.name()) != 1) return null;
        if ((sema_stmt.lastNamingStmt(c, ctx.stmts, ctx.idx, local.name()) orelse return null) != ctx.idx) return null;
    }

    const in_sym = (try c.accessResolvedSym(rec_res.type, in_place, node)) orelse return null;
    if (in_sym.type != .func) return null;
    const own_sym = (try c.accessResolvedSym(rec_res.type, "own_buffer", node)) orelse return null;
    if (own_sym.type != .func) return null;
    const moved = try sema_move.semaMove(c, rec_res, rec);
    const tmp = try sema_local.declareHiddenLocal(c, "_reuse", rec_res.type, moved, rec);
    const tmp_res = try sema_expr.semaLocal(c, tmp.id, rec);
    const saved_void = c.slice_void_call;
    const saved_reuse = c.reuse_call;
    c.reuse_call = .{ .node = node, .written = sym, .in_place = in_sym.cast(.func) };
    const call = c.semaCallFuncSymRec(in_sym.cast(.func), rec, tmp_res, args, false, node) catch |err| {
        c.reuse_call = saved_reuse;
        return err;
    };
    c.reuse_call = saved_reuse;
    _ = try c.ir.pushStmt(.discard, node, .{ .expr = call.ir });
    // An in-place method that does not grow the buffer can leave it shared (`remove` of the last element, `append`
    // of an empty span). The result of a new-list method shares its buffer with no other value.
    c.reuse_call = .{ .node = node, .written = sym, .in_place = in_sym.cast(.func), .record = false };
    const own_call = c.semaCallFuncSymRec(own_sym.cast(.func), rec, try sema_expr.semaLocal(c, tmp.id, rec), &.{}, false, node) catch |err| {
        c.reuse_call = saved_reuse;
        return err;
    };
    c.reuse_call = saved_reuse;
    c.slice_void_call = saved_void;
    _ = try c.ir.pushStmt(.discard, node, .{ .expr = own_call.ir });
    return try sema_move.semaMove(c, try sema_expr.semaLocal(c, tmp.id, rec), rec);
}

/// Turns `s.xs = s.xs.appended(v)` (also `inserted`, `removed`, `+`) into the in-place call `s.xs.append(v)`, which
/// copies only when another value shares the buffer. The member is both the receiver and the target. The path must go
/// through struct values from a local, or from an exclusive borrow (`self.xs` of a `&&T` method). That local must not
/// be borrowed, and the arguments must not name it, so nothing else can read the member in between. Returns false to
/// leave the statement to the assignment. See `docs/decisions/project_last_use.md`.
pub fn reuseMemberSliceBuffer(c: *cy.Chunk, left_n: *ast.Node, right: *ast.Node, node: *ast.Node) !bool {
    if (!isPlainPlace(left_n)) return false;
    var written: []const u8 = undefined;
    var in_place: []const u8 = undefined;
    var recv: *ast.Node = undefined;
    var args: []const *ast.Node = undefined;
    if (methodCallOf(right)) |mc| {
        for (slice_new_value_methods) |pair| {
            if (!std.mem.eql(u8, mc.method, pair[0])) continue;
            written = pair[0];
            in_place = pair[1];
            break;
        } else return false;
        recv = mc.recv;
        args = right.cast(.callExpr).args.slice();
    } else if (right.type() == .binExpr and right.cast(.binExpr).op == .plus) {
        written = "+";
        in_place = "+=";
        recv = right.cast(.binExpr).left;
        args = @as([*]const *ast.Node, @ptrCast(&right.cast(.binExpr).right))[0..1];
    } else return false;
    if (!isPlainPlace(recv) or left_n.src() != c.id or right.src() != c.id) return false;
    if (!std.mem.eql(u8, c.nodeString(left_n), c.nodeString(recv))) return false;
    var root = left_n;
    while (root.type() == .accessExpr) root = root.cast(.accessExpr).left;
    const root_name = root.cast(.ident).name.slice();
    // The receiver is the only name of the root on the right side.
    if (sema_stmt.countNames(c.nodeString(right), root_name) != 1) return false;

    const place = try c.semaExprSkipSym(left_n, .{});
    if (place.resType != .value_field) return false;
    const instance = place.type.sym().instance orelse return false;
    if (instance.type != .sym or instance.getSymTemplate() != c.sema.slice_tmpl) return false;
    var cur = place.ir;
    while (cur.code == .field) {
        const rec = cur.cast(.field).rec;
        if (rec.type.kind() != .struct_t) {
            if (rec.type.kind() != .ex_borrow or rec.code != .local) return false;
        }
        cur = rec;
    }
    if (cur.code != .local) return false;
    const id = place.recParentLocal() orelse return false;
    const local = c.varStack.items[id];
    if (local.type != .local or local.inner.local.hidden or local.inner.local.id != cur.cast(.local).id) return false;
    if (local.active_borrows > 0 or local.active_ex_borrows > 0 or local.has_inactive_struct_fields) return false;

    const written_sym = (try c.accessResolvedSym(place.type, written, node)) orelse return false;
    if (written_sym.type != .func) return false;
    const in_sym = (try c.accessResolvedSym(place.type, in_place, node)) orelse return false;
    if (in_sym.type != .func) return false;
    const own_sym = (try c.accessResolvedSym(place.type, "own_buffer", node)) orelse return false;
    if (own_sym.type != .func) return false;

    const saved_void = c.slice_void_call;
    const saved_reuse = c.reuse_call;
    c.reuse_call = .{ .node = right, .written = written_sym.cast(.func), .in_place = in_sym.cast(.func) };
    const call = c.semaCallFuncSymRec(in_sym.cast(.func), recv, place, args, false, right) catch |err| {
        c.reuse_call = saved_reuse;
        return err;
    };
    c.reuse_call = saved_reuse;
    _ = try c.ir.pushStmt(.discard, node, .{ .expr = call.ir });
    // See `reuseSliceBuffer`: the result of a new-list method shares its buffer with no other value.
    const own_place = try c.semaExprSkipSym(left_n, .{});
    c.reuse_call = .{ .node = right, .written = written_sym.cast(.func), .in_place = in_sym.cast(.func), .record = false };
    const own_call = c.semaCallFuncSymRec(own_sym.cast(.func), recv, own_place, &.{}, false, right) catch |err| {
        c.reuse_call = saved_reuse;
        return err;
    };
    c.reuse_call = saved_reuse;
    c.slice_void_call = saved_void;
    _ = try c.ir.pushStmt(.discard, node, .{ .expr = own_call.ir });
    return true;
}

/// Whether the statement with the source `text`, an assignment to the local `id`, can jump from its right side to
/// where the local is still declared. Such a jump is a `break` or `continue` (in an `?else:` block), or a failing `!`
/// that goes to the handler of a `try` statement or leaves a `scope` block around the declaration. A `return` and a
/// `!` that returns from the function are not such jumps. Like the other checks of the last use, this reads the text.
/// A word in a string or a comment counts too, which only costs the reuse.
fn canLeaveAssign(c: *cy.Chunk, text: []const u8, id: sema.LocalId) bool {
    if (sema_stmt.countNames(text, "break") > 0 or sema_stmt.countNames(text, "continue") > 0) return true;
    const try_ctx = c.proc().try_ctx orelse return false;
    // A local of the body leaves with the body.
    if (id >= c.semaBlocks.items[try_ctx.body_block].varStart) return false;
    var pos: usize = 0;
    while (std.mem.indexOfScalarPos(u8, text, pos, '!')) |idx| {
        pos = idx + 1;
        const rest = text[pos..];
        // `!=`, and `!else` with a default value, which does not propagate.
        if (rest.len > 0 and rest[0] == '=') continue;
        if (std.mem.startsWith(u8, rest, "else") and (rest.len == 4 or !sema_move.isIdentChar(rest[4]))) continue;
        return true;
    }
    return false;
}

/// Whether `stmt` is `name = ...`, or a multiple assignment with `name` among its places (`name, n = ...`).
fn assignsToName(stmt: *ast.Node, name: []const u8) bool {
    if (stmt.type() == .multi_stmt) {
        const multi = stmt.cast(.multi_stmt);
        if (multi.decl) return false;
        for (multi.stmts) |pair| {
            if (assignsToName(pair, name)) return true;
        }
        return false;
    }
    if (stmt.type() != .assign_stmt) return false;
    const left = stmt.cast(.assign_stmt).left;
    return left.type() == .ident and std.mem.eql(u8, left.cast(.ident).name.slice(), name);
}

fn semaCallFuncSymRecInner(c: *cy.Chunk, sym: *cy.sym.FuncSym, rec: *ast.Node, rec_res: sema.ExprResult,
    args: []const *ast.Node, req_value: bool, node: *ast.Node) !sema.ExprResult {
    var rec_v = rec_res;
    if (sym.first.type == .trait and rec_v.type.kind() == .ref_trait and !rec_v.owned and calleeRoot(rec_v.ir) == .changeable) {
        rec_v = try holdCallee(c, rec_v, rec);
    }
    const rec_arg = Argument.initReceiver(rec, rec_v);
    if (sym.first.type == .trait) {
        // Trait function will always match first argument.
        const res = try sema_func.matchFuncSym(c, sym, &.{rec_arg}, args, false, node);
        try cy.global_init.recordIndirectCall(c);
        const loc = try c.ir.newExpr(.call_trait, res.func.sig.ret, node, .{
            .trait = res.data.rt.args[0], // The receiver after `matchFuncSym`: a temporary is released.
            .vtable_idx = @intCast(res.func.data.trait.vtable_idx),
            .scope_idx = res.func.sig.scope_param_idx,
            .nargs = @intCast(res.data.rt.nargs),
            .args = res.data.rt.args,
        });
        try semaCancelPad(c, @intFromPtr(loc), node);
        const out = traitCallResult(c, loc, rec_v.recParentLocal(), res.data.rt.ret_parent_scope_local);
        return cy.sema_alias.endCallMarks(c, out, node);
    } else {
        return sema_func.matchFuncSym2(c, sym, &.{rec_arg}, args, req_value, node);
    }
}

/// A call site inside a loop marks the callee hot. The code generator then inlines at the sites in the callee's body
/// as if they were in a loop (`mir_lower.inlineCost`).
pub fn markHotCall(c: *cy.Chunk, func: *cy.Func) void {
    if (c.semaProcs.items.len > 0 and c.loopBlock(c.proc().block_start) != null) {
        func.info.bc_hot = true;
    }
}

/// Checks a call to `func`, or a function value of it, when its body did not compile in an earlier compile of the
/// session (`FuncInfo.body_failed`).
/// A body that the failed compile left unchecked (`Compiler.carry_funcs`) finds such a function through a type it
/// already has, and so can this source. The function has no IR, so code cannot be generated for the call
/// (SIGSEGV in the inline check of the tree generator before 2026-11-22).
/// - From this source: the body is checked again with this compile (`Compiler.recheck_funcs`), which reports the
///   error at its place in the body. So does error recovery, which reports the same error as a run
///   (`docs/decisions/project_lazy_instance_bodies.md`). It checks the body only when no other error is reported, like
///   the other bodies that the program reaches after the pass over their chunk (`Compiler.semaReachedFuncs`).
/// - From a carried body: the error does not belong to this source. The carried body fails and is dropped in turn.
pub fn checkCallee(c: *cy.Chunk, func: *cy.Func, node: *ast.Node) !void {
    try c.compiler.noteLateRef(c, func);
    if (func.info.body_failed) {
        const compiler = c.compiler;
        if (compiler.checking_carried) return cy.template.failedInstance(c, node);
        // The mark stays until the body compiles (`sema_local`): this compile can fail before it gets there.
        if (std.mem.indexOfScalar(*cy.Func, compiler.recheck_funcs.items, func) == null) {
            func.info.emitted = false;
            func.info.bc_inline = 0;
            try compiler.recheck_funcs.append(compiler.alloc, func);
        }
        return;
    }
    const inst = cy.compiler.ownerInstance(func) orelse return;
    if (inst.failed) return cy.template.failedInstance(c, node);
}

/// Whether a call of `func`, a function of a builtin module, can run code of the program. Such a function is declared
/// with `#[runs_script]`. Its call suspends the fiber that makes it, and the other fibers of the thread run meanwhile,
/// or it resumes a fiber (`Fiber.resume`, `Fiber.cancel`). So the checks cannot take it as a call that runs no code of
/// the program (`sema_alias.callMayRunScript`, `sema_move.mayRunScript`).
pub fn funcRunsScript(func: *cy.Func) bool {
    const decl = func.decl orelse return false;
    if (decl.type() != .funcDecl) return false;
    return ast.findAttr(decl.cast(.funcDecl).attrs.slice(), .runs_script) != null;
}

/// Whether `func` is a method of an instance of a builtin type template whose type arguments can carry code of the
/// program (`List[K].sort` calls the `<` of a user type `K`). `List[int]` and `Map[str, int]` carry none: their
/// methods stay calls that run no code of the program.
pub fn instanceRunsScript(func: *cy.Func) bool {
    // A method that returns a borrow of its receiver (`@index_addr`, `span`) is an access. Its record would last to
    // the end of the statement and reject the `G[0].name = v` that the access is part of. Such a method of a map
    // hashes the key (`M[k]` of a key type with `hash`), which `mapEntryRunsScript` covers.
    if (func.sig.scope_param_idx != cy.NullU8) return false;
    // The parent of a method is its overload group, under the type.
    var cur: ?*cy.Sym = func.parent;
    while (cur) |sym| : (cur = sym.parent) {
        if (sym.type == .chunk) return false;
        if (sym.instance()) |inst| {
            var path: TypePath = .{};
            return instanceArgsRunScript(inst, &path);
        }
    }
    return false;
}

/// Whether `func` is a function of a builtin module, and no type argument of it or of the types around it can carry code
/// of the program.
pub fn builtinInstanceRunsNone(c: *cy.Chunk, func: *cy.Func) bool {
    const decl = func.decl orelse return false;
    if (func.type == .userLambda or !c.compiler.chunks.items[decl.src()].is_builtin or funcRunsScript(func)) return false;
    var path: TypePath = .{};
    if (func.instance) |inst| {
        if (instanceArgsRunScript(inst, &path)) return false;
    }
    var cur: ?*cy.Sym = func.parent;
    while (cur) |sym| : (cur = sym.parent) {
        if (sym.type == .chunk) return true;
        const inst = sym.instance() orelse continue;
        if (instanceArgsRunScript(inst, &path)) return false;
    }
    return true;
}

/// Whether `func` finds an entry of a map and returns a borrow of it, and can run code of the program while it does so.
/// That code is the `hash` and `==` of the key, the functions of a `HashMap`, and the `@deinit` of the key or of a
/// value that is not put. The receiver of such a call gets marks that hold only while the map looks for the entry
/// (`sema_alias.markMapEntry`, N-142).
pub fn mapEntryRunsScript(func: *cy.Func) bool {
    if (func.sig.scope_param_idx == cy.NullU8) return false;
    if (!std.mem.eql(u8, func.name(), "get_or_put") and !std.mem.eql(u8, func.name(), "@index_addr")) return false;
    var cur: ?*cy.Sym = func.parent;
    while (cur) |sym| : (cur = sym.parent) {
        if (sym.type == .chunk) return false;
        const inst = sym.instance() orelse continue;
        if (!sym.getRootChunk().is_builtin) return false;
        const name = sym.name();
        if (!std.mem.eql(u8, name, "Map") and !std.mem.eql(u8, name, "HashMap")) return false;
        var path: TypePath = .{};
        // `m[k]` drops no value: a map of nodes (`Map[int, ^Node]`) has no marks for it.
        const index = std.mem.eql(u8, func.name(), "@index_addr");
        for (inst.param_types, inst.params, 0..) |param_t, param, i| {
            if (index and i == 1) continue;
            if (paramRunsScript(param_t, param, &path)) return true;
        }
        return false;
    }
    return false;
}

/// The types being looked at, to stop at a type that contains itself (`Node` with a `?^Node` field).
pub const TypePath = struct {
    buf: [32]*cy.Type = undefined,
    len: usize = 0,
};

fn instanceArgsRunScript(inst: *cy.Instance, path: *TypePath) bool {
    for (inst.param_types, inst.params) |param_t, param| {
        if (paramRunsScript(param_t, param, path)) return true;
    }
    return false;
}

fn paramRunsScript(param_t: *cy.Type, param: cy.Value, path: *TypePath) bool {
    if (param_t.kind() == .func_sym) {
        // A function of the program that the template calls (`HashMap[int, V, my_hash, my_eq]`).
        return !param.asPtr(*cy.Func).parent.getRootChunk().is_builtin;
    }
    if (param_t.id() != bt.Type) return false;
    return typeRunsScript(param.asPtr(*cy.Type), path);
}

/// Whether a method that a builtin template calls on a value of `t` can be code of the program.
pub fn typeRunsScript(t: *cy.Type, path: *TypePath) bool {
    for (path.buf[0..path.len]) |seen| {
        if (seen == t) return false;
    }
    // A deep nesting of types is assumed to run code of the program.
    if (path.len == path.buf.len) return true;
    path.buf[path.len] = t;
    path.len += 1;
    defer path.len -= 1;

    switch (t.kind()) {
        .func_ptr, .func, .func_sym, .ref_trait, .borrow_trait, .dyn_trait, .generic_trait, .generic => return true,
        .pointer => return typeRunsScript(t.cast(.pointer).child_t, path),
        .borrow => return typeRunsScript(t.cast(.borrow).child_t, path),
        .ex_borrow => return typeRunsScript(t.cast(.ex_borrow).child_t, path),
        else => {},
    }
    const sym = t.sym();
    const builtin = sym.head.getRootChunk().is_builtin;
    if (sym.instance) |inst| {
        if (instanceArgsRunScript(inst, path)) return true;
        // An instance of a template of the program (`Box[str]`) has hooks of its own.
        if (builtin) return false;
    } else if (builtin) return false;
    // A type of the program: a builtin template calls only its hooks (an operator, an `@` function such as `@deinit`
    // or `@copy`, `text` of `Display`, `hash`), and those of its fields (the `==` of a struct compares the fields).
    var it = sym.getMod().symMap.iterator();
    while (it.next()) |entry| {
        if (entry.value_ptr.*.type == .func and isHookName(entry.key_ptr.*)) return true;
    }
    if (t.fields()) |fields| {
        for (fields) |field| {
            if (typeRunsScript(field.type, path)) return true;
        }
    }
    if (t.cases()) |cases| {
        for (cases) |case| {
            if (typeRunsScript(case.payload_t, path)) return true;
        }
    }
    return false;
}

/// Whether a copy of a value of `t` (the builtin `@copy`) runs a `@copy` of the program: that of `t`, or that of a
/// value that `t` holds in its own memory. A reference, a function and the elements of a `[]T` are shared, not copied.
pub fn copyRunsProgram(t: *cy.Type, path: *TypePath) bool {
    for (path.buf[0..path.len]) |seen| {
        if (seen == t) return false;
    }
    // A deep nesting of types is assumed to run a `@copy` of the program.
    if (path.len == path.buf.len) return true;
    path.buf[path.len] = t;
    path.len += 1;
    defer path.len -= 1;

    switch (t.kind()) {
        .struct_t, .choice => {
            if (t.info.copy_user and !t.sym().head.getRootChunk().is_builtin) return true;
        },
        .option, .result, .vector, .partial_vector => {
            // The payload or the elements: the type arguments of the instance.
            const inst = t.sym().instance orelse return true;
            for (inst.param_types, inst.params) |param_t, param| {
                if (param_t.id() == bt.Type and copyRunsProgram(param.asPtr(*cy.Type), path)) return true;
            }
            return false;
        },
        else => return false,
    }
    if (t.fields()) |fields| {
        for (fields) |field| {
            if (copyRunsProgram(field.type, path)) return true;
        }
    }
    if (t.cases()) |cases| {
        for (cases) |case| {
            if (copyRunsProgram(case.payload_t, path)) return true;
        }
    }
    return false;
}

fn isHookName(name: []const u8) bool {
    if (name.len == 0) return false;
    if (name[0] == '@') return true;
    if (std.mem.eql(u8, name, "text") or std.mem.eql(u8, name, "hash")) return true;
    return !(std.ascii.isAlphanumeric(name[0]) or name[0] == '_');
}

/// Checks a site in the body of a function of a builtin module that can run code of the program: an `await`, a
/// `suspend`, or a call of a function with `#[runs_script]` (`callee`). The function around the site must be declared
/// with `#[runs_script]` too, so that its callers see it. A lambda is exempt, because callers already take a function
/// value as code of the program.
pub fn checkScriptSite(c: *cy.Chunk, callee: ?*cy.Func, node: *ast.Node) !void {
    if (callee) |func| {
        if (!funcRunsScript(func)) return;
    }
    const proc_func = c.proc().func orelse return;
    if (proc_func.type == .userLambda) return;
    // A destruction routine (`@destruct[Scope]`) is called by the compiler, not with borrows that a caller marks.
    if (proc_func.instance != null and isCancelKeepFunc(c.compiler, proc_func)) return;
    // The source of the declaration: an instance (`Future[T].await`) is checked with the chunk that made it.
    const decl = proc_func.decl orelse return;
    if (!c.compiler.chunks.items[decl.src()].is_builtin) return;
    if (funcRunsScript(proc_func)) return;
    return c.reportErrorFmt("`{}` can run code of the program here: it suspends a fiber or resumes one. Declare it with `#[runs_script]`.", &.{v(proc_func.name())}, node);
}

pub fn sema_call_ir(c: *cy.Chunk, func: *cy.Func, args: []const *ir.Expr, node: *ast.Node) !sema.ExprResult {
    try checkCallee(c, func, node);
    try checkScriptSite(c, func, node);
    recordCallRef(c, node, func);
    markHotCall(c, func);
    try cy.global_init.recordCall(c, func);
    try semaCancelHoist(c);
    const expr = try c.ir.newExpr(.call, func.sig.ret, node, .{ 
        .func = func, .numArgs = @intCast(args.len), .args = args.ptr,
    });
    try semaCancelPad(c, @intFromPtr(expr), node);
    try semaOperandPads(c, expr);
    return sema.ExprResult.initOwned(expr);
}

/// Where a frame goes when its fiber is cancelled at a site (`Chunk.cancel_pads`).
pub const CancelPad = union(enum) {
    /// The frame keeps running. This is for the sites of a destruction routine (`isCancelKeepFunc`). A fiber
    /// cancelled inside a `@deinit` that `@destruct` called returns from the `@deinit` to the rest of
    /// `@destruct`, which destructs the fields.
    keep,
    /// The statements that destruct the locals that are alive at the site and return.
    pad: *ir.Stmt,
};

/// Whether `func` destructs a value: an instance of the destructor templates (`@destruct`, `@partial_destruct`,
/// `@deinitObject`), `@destructBox`, and a `@deinit` declared in a builtin module (`Generator.@deinit`, the
/// collections). Their code only destructs, so a cancel lets a frame of theirs finish (`CancelPad.keep`).
/// A `@deinit` of a script is not one: a cancel does not run more of it.
/// The templates are compared by identity (`Sema.dtor_fn` and the others), so a renamed one is still found.
/// The answer is cached in `func.info.cancel_keep`.
pub fn isCancelKeepFunc(compiler: *cy.Compiler, func: *cy.Func) bool {
    switch (func.info.cancel_keep) {
        1 => return true,
        2 => return false,
        else => {},
    }
    const keep = computeCancelKeep(compiler, func);
    func.info.cancel_keep = if (keep) 1 else 2;
    return keep;
}

fn computeCancelKeep(compiler: *cy.Compiler, func: *cy.Func) bool {
    if (func.type == .userLambda) return false;
    const decl = func.decl orelse return false;
    const src = decl.src();
    if (src >= compiler.chunks.items.len or !compiler.chunks.items[src].is_builtin) return false;
    const s = &compiler.sema;
    if (func.instance) |inst| {
        if (inst.type == .func) {
            const tmpl = inst.data.func.template;
            if (tmpl == s.dtor_fn.data.generic or tmpl == s.members_dtor_fn.data.generic or
                tmpl == s.partial_dtor_fn.data.generic or tmpl == s.deinit_obj_tmpl)
            {
                return true;
            }
        }
    }
    if (s.destruct_box_fn == func) return true;
    // The destructor hook of a builtin type. The name is the language's, like `meta.has_decl(T, '@deinit')`.
    return std.mem.eql(u8, func.name(), "@deinit");
}

/// Whether destructing a `type_` can run a `@deinit` of a script, which is code that can suspend a fiber.
/// The answer is true for what this function does not see through (function values, trait objects).
pub fn destructMayRunScript(c: *cy.Chunk, type_: *cy.Type, depth: u32) bool {
    if (depth > 8) return true;
    if (!type_.isManaged()) return false;
    if (type_.id() == bt.Str) return false;
    switch (type_.kind()) {
        .pointer => {
            const ptr_t = type_.cast(.pointer);
            return ptr_t.ref and destructMayRunScript(c, ptr_t.child_t, depth + 1);
        },
        .borrow, .ex_borrow => return false,
        .option => return destructMayRunScript(c, type_.cast(.option).child_t, depth + 1),
        .result => return destructMayRunScript(c, type_.cast(.result).child_t, depth + 1),
        .choice => {
            for (type_.cast(.choice).cases()) |case| {
                if (destructMayRunScript(c, case.payload_t, depth + 1)) return true;
            }
            return false;
        },
        .vector => return destructMayRunScript(c, type_.cast(.vector).elem_t, depth + 1),
        .partial_vector => return destructMayRunScript(c, type_.cast(.partial_vector).elem_t, depth + 1),
        .struct_t => {
            // Dropping a generator runs the deinit block of its body (`Generator.end`), which is script code.
            if (type_.isInstanceOf(c.sema.generator_tmpl)) return true;
            if (type_.sym().getMod().getSym("@deinit")) |deinit_sym| {
                if (deinit_sym.type == .func) {
                    if (deinit_sym.cast(.func).first.decl) |decl| {
                        if (!c.compiler.chunks.items[decl.src()].is_builtin) return true;
                    }
                } else return true;
            }
            for (type_.cast(.struct_t).fields()) |field| {
                if (destructMayRunScript(c, field.type, depth + 1)) return true;
            }
            // A collection of the builtin modules destructs its elements, which its fields do not show.
            if (type_.sym().instance) |inst| {
                for (inst.param_types, inst.params) |param_t, param| {
                    if (param_t != c.sema.type_t) continue;
                    if (destructMayRunScript(c, param.asPtr(*cy.Type), depth + 1)) return true;
                }
            }
            return false;
        },
        else => return true,
    }
}

/// The type that a destruction routine destructs (`isCancelKeepFunc`), or null when it is not known.
pub fn cancelKeepSubject(c: *cy.Chunk, func: *cy.Func) ?*cy.Type {
    if (func.instance) |inst| {
        if (inst.param_types.len > 0 and inst.param_types[0] == c.sema.type_t) {
            return inst.params[0].asPtr(*cy.Type);
        }
    }
    if (func.isMethod() and func.sig.params_len > 0) {
        const rec_t = func.sig.params()[0].get_type();
        return switch (rec_t.kind()) {
            .borrow => rec_t.cast(.borrow).child_t,
            .ex_borrow => rec_t.cast(.ex_borrow).child_t,
            .pointer => rec_t.cast(.pointer).child_t,
            else => rec_t,
        };
    }
    return null;
}

/// Whether the code that is analyzed can run in a frame of a fiber that is cancelled. False while a cancel pad is
/// built. The main block is never on a fiber's stack. A generator body can be: its frame runs on the stack of the
/// fiber that consumes it, and its pad ends the generator (`semaCancelPad`).
fn cancelPadApplies(c: *cy.Chunk) bool {
    if (c.cancel_pad_building) return false;
    return c.proc().func != null;
}

/// Moves the operands of an expression that are done and own a managed value to locals (`seqFlush`), before a call is
/// added to the expression. The pad of the call then destructs them. Without this, `'a' + f()` would leak the string
/// when the fiber is cancelled inside `f`.
pub fn semaCancelHoist(c: *cy.Chunk) !void {
    if (c.ir.seq_pending == 0 or !cancelPadApplies(c)) return;
    const depth = c.ir.stmtBlockStack.items.len;
    for (c.seq_pending.items) |*e| {
        // The local of an overload candidate that did not match is gone.
        sema_move.seqValidate(c, e);
        if (e.var_id != cy.NullId or e.depth != depth or e.proc_depth != c.semaProcs.items.len) continue;
        if (e.owned and e.orig.type.isManaged()) {
            return sema_move.seqFlush(c);
        }
    }
}

/// Attaches a cancel pad to the IR node at `key` (a call expr, a `suspend_` or an `await_` stmt). The pad holds the
/// statements that a `return` at this point would run to destruct the proc's locals, and a return without a value.
/// The code generator emits the pad after the function body and records the site in `ByteCodeBuffer.cancel_table`.
/// `Fiber.cancel` sends every frame of a suspended fiber to the pad of the site it is at, so the frames
/// release what they own from the top down and the fiber ends. Nothing runs on the normal path.
/// Consecutive sites with the same live locals share a pad.
pub fn semaCancelPad(c: *cy.Chunk, key: usize, node: *ast.Node) anyerror!void {
    if (!cancelPadApplies(c)) return;
    const proc = c.proc();
    if (isCancelKeepFunc(c.compiler, proc.func.?)) {
        try c.cancel_pads.put(c.alloc, key, .keep);
        return;
    }

    var hasher = std.hash.Wyhash.init(0);
    const b = c.procBlock();
    // At the call of a destructor at the end of a block, the locals from the destructed one up are not alive.
    var var_end = c.varStack.items.len;
    if (c.cancel_pad_var_end) |end| {
        if (c.cancel_pad_var_proc == c.semaProcs.items.len and end >= b.varStart and end < var_end) {
            var_end = end;
        }
    }
    const skip: ?usize = if (c.cancel_pad_skip_proc == c.semaProcs.items.len) c.cancel_pad_skip else null;
    // The value of a `return` whose locals are destructed (N-65).
    const ret_local: ?usize = if (c.cancel_pad_ret) |id| blk: {
        if (c.cancel_pad_ret_proc != c.semaProcs.items.len or id < var_end or id >= c.varStack.items.len) break :blk null;
        break :blk if (c.varStack.items[id].type == .local) id else null;
    } else null;
    if (ret_local) |id| {
        std.hash.autoHash(&hasher, @as(usize, 0x7265_7400));
        std.hash.autoHash(&hasher, id);
    }
    for (c.varStack.items[b.varStart..var_end], b.varStart..) |*local, i| {
        if (local.type != .local or skip == i) continue;
        std.hash.autoHash(&hasher, i);
        std.hash.autoHash(&hasher, @intFromPtr(local.decl_t));
        std.hash.autoHash(&hasher, local.inner.local.id);
        // A lent parameter is not destructed (`sema_local.lendParams`).
        std.hash.autoHash(&hasher, local.inner.local.lent);
        // A pad destructs the members of a partly moved local that are alive (`move h.a`, `h.a = v`).
        if (local.has_inactive_struct_fields) {
            if (proc.var_active_struct_fields.get(@intCast(i))) |fields| {
                std.hash.autoHash(&hasher, fields.len);
                for (fields) |f| std.hash.autoHash(&hasher, f);
            }
        }
    }
    // Zero is "no pad yet".
    const sig = hasher.final() | 1;
    if (proc.cancel_pad) |pad| {
        if (proc.cancel_pad_sig == sig) {
            try c.cancel_pads.put(c.alloc, key, .{ .pad = pad });
            return;
        }
    }

    c.cancel_pad_building = true;
    defer c.cancel_pad_building = false;
    // The pad is not part of the expression that is analyzed. Its statements must not flush the operands that
    // are still pending there (`ir.Buffer.pushStmt` would).
    const saved_flushing = c.seq_flushing;
    c.seq_flushing = true;
    defer c.seq_flushing = saved_flushing;
    try c.ir.pushStmtBlock(c.alloc);
    {
        errdefer _ = c.ir.popStmtBlock();
        const pad_var_start = c.varStack.items.len;
        try sema_local.semaDestructBlock3(c, b, var_end);
        if (ret_local) |id| try sema_local.semaDestructLocal(c, &c.varStack.items[id], node);
        // A destructor call can declare a local (`_mark` of a borrowed argument). It belongs to the pad: the next pad
        // or statement must not see it (the code generator checks that the locals are declared in order).
        try sema_local.popLocals2(c, pad_var_start, true, node);
        if (proc.func.?.info.generator) {
            // The frame of a generator body leaves like the deinit block of a `yield`: `RET_Y` marks the
            // generator as done and returns to the consumer, whose own pad drops the generator.
            const gen_t = proc.getReturnType(c.sema).cast(.pointer).child_t;
            const funcptr_t = gen_t.sym().instance.?.params[0].asPtr(*cy.Type);
            const opt_t = try sema.getOptionType(c, funcptr_t.cast(.func_ptr).sig.ret);
            _ = try c.ir.pushStmt(.yield, node, .{
                .deinit_head = null,
                .ret_opt_t = opt_t,
                .end = true,
            });
        } else {
            _ = try c.ir.pushStmt(.ret, node, .{ .return_value = false });
        }
    }
    const block = c.ir.popStmtBlock();
    // `proc` can be stale: analyzing a destructor can add procs.
    const cur = c.proc();
    cur.cancel_pad = block.first;
    cur.cancel_pad_sig = sig;
    try c.cancel_pads.put(c.alloc, key, .{ .pad = block.first.? });
}

/// Builds the cancel pads of the calls in `place` again, for the point where the place is found. `place` is the
/// expression of a place that was analyzed earlier and is evaluated in the statement that is added next: the left side
/// of an assignment, which is found after the right side (`sema_assign.StorePlace`). The pad of a call is built when
/// the call is analyzed (`semaCancelPad`), from the locals that are alive then. The locals that were declared since
/// (`_res`, the temporaries of the right side) are alive when the place is found, and a local that the right side
/// moved is not (N-237).
///
/// The pads are built from the locals that are alive now, with the operands in `place` that a hidden local holds for
/// its consumer (`Local.seq_owned`, the read of a `move x`): such a local holds the value until the consumer runs, so
/// it is alive in the pads of the calls that run before the consumer and dead in the pad of the consumer, which takes
/// the value. The calls keep their old pads when `place` has an expression that this function does not see through.
pub fn semaPlacePads(c: *cy.Chunk, place: *ir.Expr) anyerror!void {
    if (!cancelPadApplies(c)) return;
    if (isCancelKeepFunc(c.compiler, c.proc().func.?)) return;

    var pp = PlacePads{};
    defer pp.held.deinit(c.alloc);
    defer pp.members.deinit(c.alloc);
    if (!try pp.scan(c, place)) return;
    if (!pp.has_site) return;

    var members = RevivedMembers{};
    defer members.restore(c);
    try members.revive(c, pp.members.items);
    // Each held operand is alive until its consumer.
    for (pp.held.items) |h| c.varStack.items[h.var_id].type = .local;
    defer for (pp.held.items) |h| {
        c.varStack.items[h.var_id].type = h.type;
    };
    try pp.build(c, place);
}

/// `semaPlacePads` for a copy of a place that runs before `consumer`, which is not part of it (the check of a write,
/// `sema_alias.sliceBufferArgs`). The operands that `consumer` holds are alive in the pads of the copy (N-247).
pub fn semaPlacePadsBefore(c: *cy.Chunk, place: *ir.Expr, consumer: ?*ir.Expr) anyerror!void {
    if (!cancelPadApplies(c)) return;
    if (isCancelKeepFunc(c.compiler, c.proc().func.?)) return;

    var pp = PlacePads{};
    defer pp.held.deinit(c.alloc);
    defer pp.members.deinit(c.alloc);
    if (!try pp.scan(c, place)) return;
    if (!pp.has_site) return;
    // The members that the consumer moves (`move w.a`) are alive until it runs.
    var members = RevivedMembers{};
    defer members.restore(c);
    try members.revive(c, pp.members.items);
    if (consumer) |con| {
        var later = PlacePads{};
        defer later.held.deinit(c.alloc);
        defer later.members.deinit(c.alloc);
        if (try later.scan(c, con)) {
            for (later.held.items) |h| {
                for (pp.held.items) |p| {
                    if (p.var_id == h.var_id) break;
                } else try pp.held.append(c.alloc, h);
            }
            try members.revive(c, later.members.items);
        }
    }

    for (pp.held.items) |h| c.varStack.items[h.var_id].type = .local;
    defer for (pp.held.items) |h| {
        c.varStack.items[h.var_id].type = h.type;
    };
    try pp.build(c, place);
}

/// `semaPlacePads` for the operands of the call `call` that was just built, when one of them stayed where it is while
/// a later operand added a statement (`Chunk.cancel_pads_passed`): the place of a receiver, which is found after the
/// arguments (`b[k].xs.append(f())`), or a place that is read where it is used (`b[k].s + f()`).
pub fn semaOperandPads(c: *cy.Chunk, call: *ir.Expr) !void {
    // A destructor call of a pad is not the consumer.
    if (!cancelPadApplies(c)) return;
    if (!c.cancel_pads_passed) {
        // The operand can still be registered: the consumer ends it after the call is built.
        for (c.seq_pending.items) |*e| {
            if (e.passed and e.var_id == cy.NullId and e.proc_depth == c.semaProcs.items.len) break;
        } else return;
    }
    c.cancel_pads_passed = false;
    return semaPlacePads(c, call);
}

/// Copies the expression of a place for another use of it. The copy has its own calls, so that each use has its own
/// cancel pads (`semaPlacePads`). An expression that is not on the way to the place or one of its keys is shared.
pub fn clonePlace(c: *cy.Chunk, expr: *ir.Expr) anyerror!*ir.Expr {
    switch (expr.code) {
        inline .field, .deref, .address_of, .bitcast, .cast, .retain, .unwrap_addr, .unwrap_nz, .case, .call => |code| {
            const new = try c.ir.alloc.create(ir.ExprImpl(code));
            new.* = expr.cast(code).*;
            switch (code) {
                .field => new.rec = try clonePlace(c, new.rec),
                .deref, .address_of, .bitcast, .cast, .retain => new.expr = try clonePlace(c, new.expr),
                .unwrap_addr => new.choice = try clonePlace(c, new.choice),
                .unwrap_nz => new.option = try clonePlace(c, new.option),
                .case => new.child = try clonePlace(c, new.child),
                .call => {
                    const args = try c.ir.allocArray(*ir.Expr, new.numArgs);
                    for (args, new.args[0..new.numArgs]) |*dst, arg| dst.* = try clonePlace(c, arg);
                    new.args = args.ptr;
                    if (c.cancel_pads.get(@intFromPtr(expr))) |pad| try c.cancel_pads.put(c.alloc, @intFromPtr(new), pad);
                },
                else => unreachable,
            }
            return @ptrCast(new);
        },
        else => return expr,
    }
}

/// The states of moved members (`Chunk.member_moves`) that are made active while the pads are built, and put back after.
const RevivedMembers = struct {
    saved: std.ArrayListUnmanaged(struct { state: []bool, offset: u32, old: []bool }) = .empty,

    fn revive(self: *RevivedMembers, c: *cy.Chunk, moves: []const cy.sema_move.MemberMove) !void {
        for (moves) |m| {
            const state = c.proc().var_active_struct_fields.get(m.var_id) orelse continue;
            const range = state[m.offset..][0..m.len];
            try self.saved.append(c.alloc, .{ .state = state, .offset = m.offset, .old = try c.alloc.dupe(bool, range) });
            @memset(range, true);
        }
    }

    /// In reverse, so that a range saved twice gets its first state.
    fn restore(self: *RevivedMembers, c: *cy.Chunk) void {
        var i = self.saved.items.len;
        while (i > 0) {
            i -= 1;
            const m = self.saved.items[i];
            @memcpy(m.state[m.offset..][0..m.old.len], m.old);
            c.alloc.free(m.old);
        }
        self.saved.deinit(c.alloc);
    }
};

const PlacePads = struct {
    held: std.ArrayListUnmanaged(Held) = .empty,
    /// The member moves in the expression (`Chunk.member_moves`).
    members: std.ArrayListUnmanaged(cy.sema_move.MemberMove) = .empty,
    /// Whether a call in the place has a pad.
    has_site: bool = false,

    const Held = struct {
        var_id: sema.LocalId,
        type: sema.LocalVarType,
    };

    const max_children = 4;

    /// The operands of `expr` in the order they are evaluated, or `null` for an expression that is not seen through.
    /// `buf` holds the operands of an expression with a fixed number of them.
    fn children(expr: *ir.Expr, buf: *[max_children]*ir.Expr) ?[]const *ir.Expr {
        switch (expr.code) {
            .captured, .const8, .const16, .const32, .const64, .falsev, .truev, .func, .func_ptr, .init_zero, .local,
            .global, .string, .undef, .voidv => return buf[0..0],
            .field => buf[0] = expr.cast(.field).rec,
            .deref => buf[0] = expr.cast(.deref).expr,
            .address_of => buf[0] = expr.cast(.address_of).expr,
            .bitcast => buf[0] = expr.cast(.bitcast).expr,
            .cast => buf[0] = expr.cast(.cast).expr,
            .trunc => buf[0] = expr.cast(.trunc).expr,
            .retain => buf[0] = expr.cast(.retain).expr,
            .sext, .zext => buf[0] = @as(*ir.Widen, @ptrCast(@alignCast(expr))).expr,
            .f2i, .i2f, .fabs, .fneg, .neg, .not => buf[0] = @as(*ir.UnOp2, @ptrCast(@alignCast(expr))).expr,
            .unary_op => buf[0] = expr.cast(.unary_op).expr,
            .is_zero => buf[0] = expr.cast(.is_zero).child,
            .lift => buf[0] = expr.cast(.lift).child,
            .init_case => buf[0] = expr.cast(.init_case).child,
            .trait => buf[0] = expr.cast(.trait).ref,
            .unwrap_addr => buf[0] = expr.cast(.unwrap_addr).choice,
            .unwrap_nz => buf[0] = expr.cast(.unwrap_nz).option,
            .case => buf[0] = expr.cast(.case).child,
            .binary_op => {
                buf[0] = expr.cast(.binary_op).left;
                buf[1] = expr.cast(.binary_op).right;
                return buf[0..2];
            },
            .cmp => {
                buf[0] = expr.cast(.cmp).left;
                buf[1] = expr.cast(.cmp).right;
                return buf[0..2];
            },
            .fadd, .fsub, .fmod, .fmul, .fdiv, .asr, .lsr, .lsl, .xor, .add, .sub, .imul, .mul, .idiv, .div, .imod,
            .mod => {
                const op: *ir.BinOp2 = @ptrCast(@alignCast(expr));
                buf[0] = op.left;
                buf[1] = op.right;
                return buf[0..2];
            },
            .init => {
                const init = expr.cast(.init);
                return init.args[0..init.nargs];
            },
            .call => {
                const call = expr.cast(.call);
                return call.args[0..call.numArgs];
            },
            // The trait object is the first argument.
            .call_trait => {
                const call = expr.cast(.call_trait);
                return call.args[0..call.nargs];
            },
            // The right side of `and` and `or` does not always run, and a call of a function value evaluates the
            // callee and the arguments in an order that is not read here.
            else => return null,
        }
        return buf[0..1];
    }

    /// The local that holds the operand `expr` for its consumer, or `null`.
    fn heldLocal(c: *cy.Chunk, expr: *ir.Expr) ?sema.LocalId {
        if (expr.code != .local or !expr.type.isManaged()) return null;
        const var_id = c.proc().varStart + expr.cast(.local).id;
        if (var_id >= c.varStack.items.len) return null;
        const local = &c.varStack.items[var_id];
        switch (local.type) {
            .dead => if (!local.seq_owned and !expr.cast(.local).moved) return null,
            // A key that the place owns again until it is found (`sema_move.seqPushHeldKey`).
            .local => if (!local.seq_owned) return null,
        }
        return @intCast(var_id);
    }

    /// Whether `expr` reads a managed local that is dead and is not known to hold the value for its consumer.
    fn deadRead(c: *cy.Chunk, expr: *ir.Expr) bool {
        if (expr.code != .local or !expr.type.isManaged()) return false;
        const var_id = c.proc().varStart + expr.cast(.local).id;
        if (var_id >= c.varStack.items.len) return true;
        return c.varStack.items[var_id].type == .dead and heldLocal(c, expr) == null;
    }

    /// Collects the held operands. Returns false when the place is not seen through.
    fn scan(self: *PlacePads, c: *cy.Chunk, expr: *ir.Expr) !bool {
        var buf: [max_children]*ir.Expr = undefined;
        const ops = children(expr, &buf) orelse return false;
        for (ops) |op| {
            if (deadRead(c, op)) return false;
            if (heldLocal(c, op)) |var_id| {
                for (self.held.items) |h| {
                    // Two consumers of one local: not an operand that is held for one of them.
                    if (h.var_id == var_id) return false;
                }
                try self.held.append(c.alloc, .{ .var_id = var_id, .type = c.varStack.items[var_id].type });
            } else if (c.member_moves.get(@intFromPtr(op))) |m| {
                // A moved member (`move w.a`) is held for its consumer like a local.
                try self.members.append(c.alloc, m);
            } else if (!try self.scan(c, op)) return false;
        }
        if (c.cancel_pads.contains(@intFromPtr(expr))) self.has_site = true;
        return true;
    }

    fn build(self: *PlacePads, c: *cy.Chunk, expr: *ir.Expr) !void {
        var buf: [max_children]*ir.Expr = undefined;
        const ops = children(expr, &buf).?;
        for (ops) |op| {
            if (heldLocal(c, op) == null and !c.member_moves.contains(@intFromPtr(op))) try self.build(c, op);
        }
        // The consumer takes its operands.
        for (ops) |op| {
            if (c.member_moves.get(@intFromPtr(op))) |m| {
                if (c.proc().var_active_struct_fields.get(m.var_id)) |state| @memset(state[m.offset..][0..m.len], false);
                continue;
            }
            if (op.code != .local) continue;
            const var_id = c.proc().varStart + op.cast(.local).id;
            for (self.held.items) |h| {
                if (h.var_id == var_id) c.varStack.items[var_id].type = .dead;
            }
        }
        const key = @intFromPtr(expr);
        if (c.cancel_pads.contains(key)) try semaCancelPad(c, key, expr.node);
    }
};

pub fn semaCallFuncResult(c: *cy.Chunk, res: sema_func.FuncResult, node: *ast.Node) !sema.ExprResult {
    // try referenceSym(c, @ptrCast(matcher.sym), node);
    var out = try sema_call_ir(c, res.func, res.data.rt.args[0..res.data.rt.nargs], node);
    // A returned borrow points into the `scope` argument, as for a call by name (`matchFuncSym2`).
    out.data.value.parent_local = res.data.rt.ret_parent_scope_local;
    return cy.sema_alias.endCallMarks(c, out, node);
}

pub fn semaCallValue(c: *cy.Chunk, callee_: sema.ExprResult, callee_n: *ast.Node, args: []*ast.Node, node: *ast.Node) !sema.ExprResult {
    var callee = callee_;
    switch (callee.type.kind()) {
        .borrow, .ex_borrow => {
            // A borrowed function (`f &OpaqueFunc[fn(int) -> int]`) is called without `.*`: `f(1)` is `f.*(1)`.
            const child_t = callee.type.getRefLikeChild().?;
            if (child_t.kind() == .func or child_t.kind() == .func_ptr) {
                callee = try sema_move.semaManage(c, callee, callee_n);
                callee = try sema_expr.semaDeref(c, callee, callee_n);
            }
        },
        else => {},
    }
    if (callee.type.kind() == .func_ptr) {
        return c.semaCallPtr(callee, callee.type.cast(.func_ptr).sig, args, node);
    } else if (callee.type.kind() == .func) {
        return c.semaCallUnion(callee, callee_n, callee.type.cast(.func).sig, args, node);
    } else {
        return c.reportErrorFmt("Expected something to call, found {}.", &.{v(callee.type.kind())}, node);
    }
}

/// Reports a call of a function value that returns a borrow. The result of such a call is not tied to an argument, so
/// nothing would check the borrow, and the borrowed value could be freed while the result lives (N-169). A function
/// type that is written out cannot return a borrow either (`sema_type.resolveFuncType`), but the type of `g := go` is
/// inferred from the function.
fn checkFuncValueRet(c: *cy.Chunk, sig: *sema.FuncSig, node: *ast.Node) !void {
    if (!sig.ret.info.borrow_only) return;
    const what: []const u8 = switch (sig.ret.kind()) {
        .borrow, .ex_borrow, .borrow_trait => "a borrow",
        else => "a borrow container",
    };
    return c.reportErrorFmt("A call of a function value cannot return {}, because the result is not tied to an argument. Call the function by its name.", &.{v(what)}, node);
}

pub fn semaCallPtr(c: *cy.Chunk, func_: sema.ExprResult, sig: *sema.FuncSig, args: []*ast.Node, node: *ast.Node) !sema.ExprResult {
    try checkFuncValueRet(c, sig, node);
    const ir_args = try c.ir.allocArray(*ir.Expr, args.len);
    var match_err: sema_func.FuncMatchError = undefined;
    // The callee is evaluated before a statement that an argument adds (`seqFlush`).
    var func = func_;
    const seq_start = c.seq_pending.items.len;
    errdefer sema_move.seqPop(c, seq_start);
    try sema_move.seqPushValue(c, &func, args, node);
    _ = (try sema_func.matchFuncSig(c, sig, &.{}, args, ir_args, false, false, &match_err)) orelse {
        return sema_func.reportCallFuncMismatch(c, &.{}, args, "", sig, match_err, node);
    };
    try sema_move.seqSettle(c, seq_start);
    sema_move.seqPop(c, seq_start);
    if (sig.extern_) {
        func.type.cast(.func_ptr).extern_is_called = true;
    }
    try cy.global_init.recordIndirectCall(c);
    try semaCancelHoist(c);
    const loc = try c.ir.newExpr(.call_ptr, sig.ret, node, .{
        .callee = func.ir,
        .nargs = @intCast(ir_args.len),
        .args = ir_args.ptr,
    });
    try semaCancelPad(c, @intFromPtr(loc), node);
    return cy.sema_alias.endCallMarks(c, sema.ExprResult.initOwned(loc), node);
}

pub fn semaCallUnion(c: *cy.Chunk, func: sema.ExprResult, func_n: *ast.Node, sig: *sema.FuncSig, args: []*ast.Node, node: *ast.Node) !sema.ExprResult {
    try checkFuncValueRet(c, sig, node);
    var managed = try sema_move.semaManage(c, func, func_n);
    var root: CalleeRoot = if (!managed.owned) calleeRoot(managed.ir) else .stable;
    // The called function can replace it too, through an exclusive borrow that an argument or a fiber holds.
    if (root == .changeable or (root == .local and (localBorrowedEx(c, root) or sema_move.laterMayReplace(c, managed.ir, args)))) {
        managed = try holdCallee(c, managed, func_n);
        root = .stable;
    }
    const borrows_start = c.ir.borrow_roots.items.len;

    const ir_args = try c.ir.allocArray(*ir.Expr, args.len);
    var match_err: sema_func.FuncMatchError = undefined;
    _ = (try sema_func.matchFuncSig(c, sig, &.{}, args, ir_args, false, false, &match_err)) orelse {
        return sema_func.reportCallFuncMismatch(c, &.{}, args, "", sig, match_err, node);
    };
    if (args.len > 0 and localMayChange(c, root, borrows_start)) managed = try holdCallee(c, sema.ExprResult.init2(managed.ir), func_n);
    try cy.global_init.recordIndirectCall(c);
    try semaCancelHoist(c);
    const loc = try c.ir.newExpr(.call_union, sig.ret, node, .{
        .callee = managed.ir,
        .nargs = @intCast(ir_args.len),
        .args = ir_args.ptr,
    });
    try semaCancelPad(c, @intFromPtr(loc), node);
    return cy.sema_alias.endCallMarks(c, sema.ExprResult.initOwned(loc), node);
}

/// Gives the call its own count of a counted callee (a `^Dyn[T]` receiver or a function union), released at the end of
/// the statement. The callee is read before the arguments, and without the count it could be released while the call
/// still uses it (N-87). An argument can replace it (`h.s.grow(f(h))` where `f` assigns `h.s`, `s.grow(set(&&s))`), and
/// so can the called function itself when the callee is a global (`G.area()` where `area` assigns `G`).
fn holdCallee(c: *cy.Chunk, res: sema.ExprResult, node: *ast.Node) !sema.ExprResult {
    var src = res;
    src.addressable = true;
    var copy = try sema_expr.sema_copy(c, src, node);
    copy.owned = true;
    const held = try sema_local.declareHiddenLocal(c, "_callee", res.type, copy, node);
    c.varStack.items[held.id].lifetime = .initTemp();
    const read = try sema_expr.semaLocal(c, held.id, node);
    // A returned borrow of the object is checked against where the reference was read (`sema_alias.checkReturnHops`).
    if (res.type.kind() == .ref_trait) try c.alias_ptr_subst.append(c.alloc, .{ .local = read.ir, .orig = res.ir });
    return read;
}

/// The result of a call of a trait method. A borrow that the method returns borrows what the receiver `&Dyn[T]`
/// borrows, or the `scope` argument (N-160). The object of a `^Dyn[T]` is behind a reference, which
/// `sema_alias.deepRef` follows: the local that holds the reference can be given another one while the borrow lives.
/// For a `^Dyn[T]`, only a `scope d ^Dyn[T]` parameter is noted as the owner, which a returned `&T` needs. Any other
/// place (`self.d`) is not noted, so a returned `&T` of its object is rejected (`sema_borrow.checkReturnOwners`).
fn traitCallResult(c: *cy.Chunk, loc: *ir.Expr, rec_parent: ?sema.LocalId, scope_parent: ?u32) sema.ExprResult {
    var out = sema.ExprResult.initOwned(loc);
    if (!loc.type.info.borrow_only) return out;
    const call = loc.cast(.call_trait);
    if (call.scope_idx != cy.NullU8 and call.scope_idx != 0) {
        out.data.value.parent_local = scope_parent;
    } else if (call.trait.type.kind() != .ref_trait or (rec_parent != null and isScopeDyn(c, rec_parent.?))) {
        out.data.value.parent_local = rec_parent;
    }
    return out;
}

/// Whether the local is the `scope` parameter of the current function and has the type `^Dyn[T]`.
fn isScopeDyn(c: *cy.Chunk, id: sema.LocalId) bool {
    const proc = c.proc();
    const func = proc.func orelse return false;
    if (!func.isResolved() or func.sig.scope_param_idx == cy.NullU8) return false;
    const idx = func.sig.scope_param_idx;
    return id == proc.varStart + idx and func.sig.params()[idx].get_type().kind() == .ref_trait;
}

/// Holds the `^Dyn[T]` that a trait method is called on in a local, also when it comes from an element (`ds[i]`). The
/// mark of the object reads that local again (`sema_alias.markTraitReceiver`). A receiver that is a local already is
/// held only when it is a local of the program and the method returns a borrow of the object: a later part of the
/// expression can replace the local (`d.items()[swap(&&d)]`).
pub fn holdTraitReceiver(c: *cy.Chunk, ret_t: *cy.Type, args: []*ir.Expr, node: *ast.Node) !void {
    if (args[0].code == .local and (!ret_t.info.borrow_only or cy.sema_alias.isHiddenLocal(c, args[0]))) return;
    args[0] = (try holdCallee(c, sema.ExprResult.init2(args[0]), node)).ir;
}

/// Where a callee is read from, which decides whether an argument can replace it.
const CalleeRoot = union(enum) {
    /// A temporary, a captured value, or a place behind a shared borrow (`less.*` of `less &Func[T]`): no argument
    /// changes it.
    stable,
    /// A value local or a field of one: an argument changes it only through a borrow of the local
    /// (`localMayChange`). The called function cannot reach it.
    local: u8,
    /// Behind a `^T`, a `&&T` or a raw pointer, or a global: any call can change it.
    changeable,
};

fn calleeRoot(expr: *ir.Expr) CalleeRoot {
    var cur = expr;
    while (true) {
        switch (cur.code) {
            // A field of a `^T`, a borrow or a pointer reads through it (`h.s` of `h ^H`).
            .field => {
                cur = cur.cast(.field).rec;
                switch (cur.type.kind()) {
                    .borrow, .borrow_trait => return behindBorrow(cur),
                    .pointer, .ex_borrow => return .changeable,
                    else => {},
                }
            },
            .case => cur = cur.cast(.case).child,
            .deref => {
                const ptr = cur.cast(.deref).expr;
                return if (ptr.type.kind() == .borrow) behindBorrow(ptr) else .changeable;
            },
            .local => return .{ .local = cur.cast(.local).id },
            .global => return .changeable,
            else => return .stable,
        }
    }
}

/// The root of a callee behind the shared borrow `ptr`. A local or a field holds the borrow while the arguments are
/// evaluated, so they cannot replace the callee. They can when a call returned the borrow: `fs[0]` (`@index_addr`),
/// `first(&hs).f`.
fn behindBorrow(ptr: *ir.Expr) CalleeRoot {
    return switch (ptr.code) {
        .local, .captured, .field => .stable,
        else => .changeable,
    };
}

/// Whether the arguments analyzed since `start` can have changed the local: one of them took an exclusive borrow of it or
/// a pointer to it (`ir.Buffer.borrow_roots`). A callee is a managed value, which a shared borrow cannot change.
fn localMayChange(c: *cy.Chunk, root: CalleeRoot, start: usize) bool {
    const id = switch (root) {
        .local => |id| id,
        else => return false,
    };
    for (c.ir.borrow_roots.items[start..]) |b| {
        if (b.id == id and !b.read and !b.shared) return true;
    }
    return false;
}

/// Whether an exclusive borrow of the local that was made before the call is alive (`b := &&f; f(set(b))`).
fn localBorrowedEx(c: *cy.Chunk, root: CalleeRoot) bool {
    return c.varStack.items[c.proc().varStart + root.local].active_ex_borrows > 0;
}

pub fn semaCallFunc(c: *cy.Chunk, func: *cy.Func, args: []*ast.Node, node: *ast.Node) !sema.ExprResult {
    const res = try sema_func.matchFunc(c, func, &.{}, args, false, node);
    return c.semaCallFuncResult(.{ .func = res.func, .kind = res.kind, .data = res.data }, node);
}

pub fn semaCallFunc2(c: *cy.Chunk, func: *cy.Func, pre_args: []const Argument, args: []*ast.Node, node: *ast.Node) !sema.ExprResult {
    const res = try sema_func.matchFunc(c, func, pre_args, args, false, node);
    return c.semaCallFuncResult(.{ .func = res.func, .kind = res.kind, .data = res.data }, node);
}

pub fn semaCallFuncSym1(c: *cy.Chunk, sym: *cy.sym.FuncSym, arg1_n: *ast.Node, arg1: sema.ExprResult, node: *ast.Node) !sema.ExprResult {
    const arg = Argument.initPreResolved(arg1_n, arg1);
    return sema_func.matchFuncSym2(c, sym, &.{arg}, &.{}, false, node);
}

pub fn semaCallFuncSym2(c: *cy.Chunk, sym: *cy.sym.FuncSym, arg1_n: *ast.Node, arg1_res: sema.ExprResult,
    arg2_n: *ast.Node, arg2_res: sema.ExprResult, node: *ast.Node) !sema.ExprResult {
    const arg1 = Argument.initPreResolved(arg1_n, arg1_res);
    const arg2 = Argument.initPreResolved(arg2_n, arg2_res);
    return sema_func.matchFuncSym2(c, sym, &.{arg1, arg2}, &.{}, false, node);
}

/// Match first overloaded function.
pub fn semaCallFuncSym(c: *cy.Chunk, sym: *cy.sym.FuncSym, args: []const *ast.Node, req_value: bool, node: *ast.Node) !sema.ExprResult {
    return sema_func.matchFuncSym2(c, sym, &.{}, args, req_value, node);
}

// pub fn semaCallGenericFuncRec(c: *cy.Chunk, template: *cy.sym.FuncTemplate, rec: *ast.Node, rec_res: ExprResult,
//     args: []const *ast.Node, node: *ast.Node) !ExprResult {

//     const rec_arg = Argument.initPreResolved(rec, rec_res);
//     return sema_func.matchGenericFunc(c, template, &.{rec_arg}, args, false, node);
// }

// pub fn semaCallGenericFunc(c: *cy.Chunk, func: *cy.sym.FuncTemplate, args: []const *ast.Node, req_value: bool, node: *ast.Node) !ExprResult {
//     return sema_func.matchGenericFunc(c, func, &.{}, args, req_value, node);
// }

/// A new-list method call of `Slice` that is checked as its in-place method (`reuseSliceBuffer`).
pub const ReuseCall = struct {
    node: *ast.Node,
    written: *cy.sym.FuncSym,
    in_place: *cy.sym.FuncSym,
    /// False for the `own_buffer` call after the in-place one: the script wrote no such call (`recordCallRef`).
    record: bool = true,

    /// Returns the overload of the written new-list method that matches the overload `func` of the in-place method. The
    /// overloads of the new-list method are declared in the order of the in-place ones.
    pub fn writtenFunc(self: ReuseCall, func: *cy.Func) ?*cy.Func {
        var in_place: ?*cy.Func = self.in_place.first;
        var written: ?*cy.Func = self.written.first;
        while (in_place != null and written != null) {
            if (in_place.? == func) return written.?;
            in_place = in_place.?.next;
            written = written.?.next;
        }
        return null;
    }
};

/// Records the call `node` to `func` for the language server (`refs.recordCall`). The calls that the reuse of a
/// slice buffer makes have the node of the call that the script wrote. The in-place method is recorded as the
/// written one, and `own_buffer` is not recorded: two functions for one node would leave the node without the names
/// of its parameters (`refs.paramNames`).
pub fn recordCallRef(c: *cy.Chunk, node: *ast.Node, func: *cy.Func) void {
    if (!c.compiler.record_refs) return;
    var rec_func = func;
    if (c.reuse_call) |reuse| {
        if (reuse.node == node) {
            if (!reuse.record) return;
            rec_func = reuse.writtenFunc(func) orelse func;
        }
    }
    cy.refs.recordCall(c, node, rec_func);
}

const EmbeddedResult = struct {
    /// The embedded field of the receiver type that leads to `sym`.
    field_idx: usize,
    embedded_t: *cy.Type,
    sym: *cy.Sym,
    /// `sym` is a member of `embedded_t` itself, not of a type that it embeds in turn.
    direct: bool,
    /// How many embedded fields lead to `sym`, 1 when `direct`.
    depth: u32,
};

/// Finds the member `name` of a type that `rec_t` embeds, or of a type that an embedded type embeds in turn (`h.a` of
/// `H` with `m use Mid` and `Mid` with `b use Base`). The member that the fewest embedded fields lead to is chosen. Two
/// members at that depth are an error, like in Go: the order of the fields does not choose.
pub fn get_embedded_sym(c: *cy.Chunk, rec_t: *cy.types.Struct, name: []const u8, node: *ast.Node) anyerror!?EmbeddedResult {
    var best: ?EmbeddedResult = null;
    var tie: ?EmbeddedResult = null;
    for (rec_t.getEmbeddedFields()) |field| {
        var found: ?EmbeddedResult = null;
        if (try c.getResolvedSym(&field.embedded_type.sym().head, name, node)) |embedded_sym| {
            found = .{ .field_idx = field.field_idx, .embedded_t = field.embedded_type, .sym = embedded_sym, .direct = true, .depth = 1 };
        } else if (field.embedded_type.has_embeddings()) {
            if (try get_embedded_sym(c, field.embedded_type.cast(.struct_t), name, node)) |inner| {
                found = .{ .field_idx = field.field_idx, .embedded_t = field.embedded_type, .sym = inner.sym, .direct = false, .depth = inner.depth + 1 };
            }
        }
        const res = found orelse continue;
        if (best == null or res.depth < best.?.depth) {
            best = res;
            tie = null;
        } else if (res.depth == best.?.depth) {
            tie = res;
        }
    }
    if (tie) |other| {
        const fields = rec_t.fields();
        const a = fields[best.?.field_idx].sym.head.name();
        const b = fields[other.field_idx].sym.head.name();
        return c.reportErrorFmt("`{}` is ambiguous: the embedded fields `{}` and `{}` both have it. Access it through one of them.", &.{v(name), v(a), v(b)}, node);
    }
    return best;
}

/// Follows the embedded fields from the receiver `rec` down to the value of the type that declares `name`. `res` is
/// what `get_embedded_sym` found for `name`.
pub fn semaEmbeddedRec(c: *cy.Chunk, rec: sema.ExprResult, res: EmbeddedResult, name: []const u8, node: *ast.Node) !sema.ExprResult {
    var cur = try sema_access.semaField(c, rec, node, res.field_idx, res.embedded_t, node);
    var step = res;
    while (!step.direct) {
        step = (try get_embedded_sym(c, step.embedded_t.cast(.struct_t), name, node)).?;
        cur = try sema_access.semaField(c, cur, node, step.field_idx, step.embedded_t, node);
    }
    return cur;
}

/// `fiber f(a, b)` is the call `@new_fiber(f, {a, b})` of the core module: the arguments are evaluated now
/// and `f` is called at the first `resume`.
pub fn semaFiberExpr(c: *cy.Chunk, node: *ast.Node) !sema.ExprResult {
    const child = node.cast(.fiber_expr).child;
    if (child.type() == .lambda_multi) {
        // `fiber:` is `@new_fiber_block(fn(): body)`. The body is a closure, so it captures `^T` variables only.
        const tree = &c.parser.ast;
        const name = "@new_fiber_block";
        const callee = try tree.newNode(.at_lit, .{
            .src = node.src(),
            .pos = node.pos(),
            .value = .{ .ptr = name.ptr, .len = name.len },
        });
        c.internal_callee = @ptrCast(callee);
        const new_args = try tree.dupeNodes(&.{child});
        const new_call = try tree.newNode(.callExpr, .{
            .callee = @ptrCast(callee),
            .args = .{ .ptr = new_args.ptr, .len = new_args.len },
            .hasNamedArg = false,
            .end = child.end(),
        });
        c.updateAstView(tree.view());
        return sema_expr.semaExpr(c, @ptrCast(new_call), .{});
    }
    const call = child.cast(.callExpr);
    try checkEntryMethodCall(c, call, "fiber", "fiber", node);
    const orig = try pickEntryOverload(c, call, "fiber");
    defer restoreEntryCallee(c, call, orig);

    // Report the role and lifetime rules at the `fiber` expression instead of inside `@new_fiber`.
    // A path (`T.method`, `mod.func`) is checked too: a `&T` receiver is a borrow like any parameter.
    if (try entrySig(c, call, "fiber")) |sig| {
        if (sig.ret.kind() == .pointer and sig.ret.cast(.pointer).child_t.isInstanceOf(c.sema.generator_tmpl)) {
            return c.reportError("A generator cannot be the entry of a fiber.", node);
        }
        if (sig.ret.id() != bt.Void) {
            return c.reportError("The entry function of a fiber must return `void`.", node);
        }
        for (sig.params()) |param| {
            const param_t = param.get_type();
            if (param_t.info.borrow_only) {
                // The fiber's stack moves when it grows, and the resumer's frame can be gone at the next resume.
                const type_name = try c.sema.allocTypeName(param_t);
                defer c.alloc.free(type_name);
                return c.reportErrorFmt("Cannot borrow a stack value across fibers. The parameter type is `{}`. Use `^T`.", &.{v(type_name)}, node);
            }
        }
    }

    return semaEntryCall(c, "@new_fiber", call, node);
}

/// `spawn f(a, b)` and `fiber f(a, b)` pass `f` as a value, which names one function. When `f` is overloaded,
/// the overload with as many parameters as there are arguments is chosen. While the call is analyzed, its callee
/// is a node that stands for that function (`Chunk.entry_pick_node`); `restoreEntryCallee` puts `f` back, so that
/// a body that is analyzed again (a generic function) chooses again.
const EntryPick = struct {
    callee: *ast.Node,
    prev_node: ?*ast.Node,
    prev_func: ?*cy.Func,
};

fn pickEntryOverload(c: *cy.Chunk, call: *ast.CallExpr, keyword: []const u8) !?EntryPick {
    if (call.callee.type() != .ident and call.callee.type() != .accessExpr) return null;
    const res = try c.semaExprSkipSym(call.callee, .{});
    if (res.resType != .sym or res.data.sym.type != .func) return null;
    const func_sym = res.data.sym.cast(.func);
    if (func_sym.numFuncs <= 1) return null;
    var found: ?*cy.Func = null;
    var count: usize = 0;
    var next: ?*cy.Func = func_sym.first;
    while (next) |func| {
        next = func.next;
        if (func.sig.numParams() == call.args.len) {
            found = func;
            count += 1;
        }
    }
    const plural: []const u8 = if (call.args.len == 1) "" else "s";
    const func = found orelse {
        return c.reportErrorFmt("`{}` has no overload that takes {} argument{}.", &.{ v(func_sym.head.name()), v(call.args.len), v(plural) }, call.callee);
    };
    if (count > 1) {
        // The arguments are not analyzed before the function is chosen, so their types cannot decide.
        return c.reportErrorFmt("`{} {}(..)` cannot choose between the overloads of `{}` that take {} argument{}. Spawn a function that is not overloaded, which calls it.", &.{ v(keyword), v(func_sym.head.name()), v(func_sym.head.name()), v(call.args.len), v(plural) }, call.callee);
    }
    const tree = &c.parser.ast;
    const zero = "0";
    const lit = try tree.newNode(.decLit, .{
        .src = call.callee.src(),
        .pos = call.callee.pos(),
        .value = .{ .ptr = zero.ptr, .len = zero.len },
    });
    const args = try tree.dupeNodes(&.{@ptrCast(lit)});
    const picked = try tree.newNode(.index_expr, .{
        .left = call.callee,
        .args = .{ .ptr = args.ptr, .len = args.len },
        .end = call.callee.end(),
    });
    // A `spawn` in the arguments picks for itself and puts this pick back.
    const pick = EntryPick{ .callee = call.callee, .prev_node = c.entry_pick_node, .prev_func = c.entry_pick_func };
    call.callee = @ptrCast(picked);
    c.updateAstView(tree.view());
    c.entry_pick_node = @ptrCast(picked);
    c.entry_pick_func = func;
    return pick;
}

fn restoreEntryCallee(c: *cy.Chunk, call: *ast.CallExpr, opt_pick: ?EntryPick) void {
    if (opt_pick) |pick| {
        call.callee = pick.callee;
        c.entry_pick_node = pick.prev_node;
        c.entry_pick_func = pick.prev_func;
    }
}

/// The signature of the entry function of `fiber f(..)` or `spawn f(..)` when the callee is a name or a path.
fn entrySig(c: *cy.Chunk, call: *ast.CallExpr, keyword: []const u8) !?*cy.FuncSig {
    if (call.callee.type() != .ident and call.callee.type() != .accessExpr and call.callee != c.entry_pick_node) return null;
    const callee_res = try c.semaExpr(call.callee, .{});
    if (std.mem.eql(u8, keyword, "spawn") and callee_res.type.kind() == .func) {
        // A `Func` or an `OpaqueFunc`: a closure holds values of this thread.
        return c.reportErrorFmt("A closure cannot be the entry of `spawn`, because what it captures stays with this thread. Pass the values as arguments of a function instead.", &.{}, call.callee);
    }
    if (callee_res.ir.code == .func_ptr) {
        const func = callee_res.ir.cast(.func_ptr).func;
        if (func.type == .extern_ and func.data.extern_.has_impl) {
            // The entry would be called through the C function made for C callers. Its body would run inside a host
            // call, where the stack cannot grow, `suspend` is refused and a panic cannot unwind.
            return c.reportErrorFmt("An extern function with a body cannot be the entry of `{}`. Call it from a function instead: `{} run(...)` with `fn run(...)` that calls `{}`.", &.{v(keyword), v(keyword), v(func.name())}, call.callee);
        }
    }
    return switch (callee_res.type.kind()) {
        .func_ptr => callee_res.type.cast(.func_ptr).sig,
        .func_sym => callee_res.type.cast(.func_sym).sig,
        else => null,
    };
}

/// `fiber obj.work()` and `spawn obj.work()` have no place for the receiver. Name the method through its type instead.
fn checkEntryMethodCall(c: *cy.Chunk, call: *ast.CallExpr, keyword: []const u8, entry: []const u8, node: *ast.Node) !void {
    if (call.callee.type() != .accessExpr) return;
    const access = call.callee.cast(.accessExpr);
    if (access.left.type() != .ident) return;
    const left = try c.semaExprSkipSym(access.left, .{});
    if (left.resType == .sym) return;
    if (try c.accessResolvedSym(left.type, access.right.as_name(), access.right)) |sym| {
        if (sym.type == .func) {
            return c.reportErrorFmt("The entry of a {} cannot be a method call on a value. Pass the receiver as the first argument: `{} T.{}(obj)`.", &.{ v(entry), v(keyword), v(sym.name()) }, node);
        }
    }
}

/// `spawn f(a, b)` is the call `@spawn(f, {a, b})` of the core module: the arguments are evaluated and sent now,
/// and `f` is called on the new thread.
pub fn semaSpawnExpr(c: *cy.Chunk, node: *ast.Node) !sema.ExprResult {
    const call = node.cast(.spawn_expr).child.cast(.callExpr);
    try checkEntryMethodCall(c, call, "spawn", "thread", node);
    const orig = try pickEntryOverload(c, call, "spawn");
    defer restoreEntryCallee(c, call, orig);
    if (try entrySig(c, call, "spawn")) |sig| {
        for (sig.params()) |param| {
            try checkThreadParam(c, param.get_type(), node);
        }
    }
    return semaEntryCall(c, "@spawn", call, node);
}

/// Checks that a parameter of a thread's entry (`spawn`, `Scope.spawn`) is not a borrow. The arguments are sent to the
/// thread's heap, and a borrow would point into the spawning thread.
pub fn checkThreadParam(c: *cy.Chunk, param_t: *cy.Type, node: *ast.Node) !void {
    if (!param_t.info.borrow_only) return;
    const type_name = try c.sema.allocTypeName(param_t);
    defer c.alloc.free(type_name);
    return c.reportErrorFmt("Cannot borrow a value across threads. The parameter type is `{}`. Take the value instead.", &.{v(type_name)}, node);
}

/// Sema of `name(call.callee, {call.args})`, a builtin that takes the entry function and its arguments as a tuple.
fn semaEntryCall(c: *cy.Chunk, name: []const u8, call: *ast.CallExpr, node: *ast.Node) !sema.ExprResult {
    const tree = &c.parser.ast;
    const callee = try tree.newNode(.at_lit, .{
        .src = node.src(),
        .pos = node.pos(),
        .value = .{ .ptr = name.ptr, .len = name.len },
    });
    const args_lit = try tree.newNode(.init_lit, .{
        .args = call.args,
        .src = node.src(),
        .pos = call.callee.end(),
        .end = call.end,
        .array_like = true,
    });
    c.internal_callee = @ptrCast(callee);
    const new_args = try tree.dupeNodes(&.{ call.callee, @ptrCast(args_lit) });
    const new_call = try tree.newNode(.callExpr, .{
        .callee = @ptrCast(callee),
        .args = .{ .ptr = new_args.ptr, .len = new_args.len },
        .hasNamedArg = false,
        .end = call.end,
    });
    c.updateAstView(tree.view());
    return sema_expr.semaExpr(c, @ptrCast(new_call), .{});
}

/// Reports the first named argument of a call.
pub fn reportNamedArg(c: *cy.Chunk, call: *ast.CallExpr) anyerror {
    for (call.args.slice()) |arg| {
        if (arg.type() != .namedArg) continue;
        const name = c.nodeString(arg)[0..arg.cast(.namedArg).name_len];
        return c.reportErrorFmt(cy.parser.Parser.named_arg_msg, &.{ v(name), v(name) }, arg);
    }
    unreachable;
}

pub fn semaCallExpr(c: *cy.Chunk, node: *ast.Node, opt_target: ?*cy.Type) !sema.ExprResult {
    const call = node.cast(.callExpr);
    if (call.hasNamedArg) {
        return reportNamedArg(c, call);
    }

    if (call.callee.type() == .accessExpr) {
        const callee = call.callee.cast(.accessExpr);
        var leftRes = try c.semaExprSkipSym(callee.left, .{});

        const right_name = callee.right.as_name();
        if (leftRes.resType == .sym) {
            const leftSym = leftRes.data.sym;

            if (leftSym.type == .func) {
                return c.reportErrorFmt("The function `{}` has no members.", &.{v(leftSym.name())}, callee.right);
            }

            if (leftSym.isValue()) {
                // Look for sym under left type's module.
                const rightSym = (try c.accessResolvedSym(leftRes.type, right_name, callee.right)) orelse b: {
                    if (leftRes.type.has_embeddings()) {
                        if (try get_embedded_sym(c, leftRes.type.cast(.struct_t), right_name, callee.right)) |embedded_res| {
                            leftRes = try semaEmbeddedRec(c, leftRes, embedded_res, right_name, callee.right);
                            break :b embedded_res.sym;
                        }
                    }
                    const type_name = try c.sema.allocTypeName(leftRes.type);
                    defer c.alloc.free(type_name);
                    const hint = try sema_hint.suggestMember(c, leftRes.type, right_name, callee.right);
                    return c.reportErrorFix("Cannot find the symbol `{}` in `{}`.{}", &.{v(right_name), v(type_name), v(hint)}, callee.right, sema_hint.suggestedFix(c, right_name, callee.right));
                };

                if (rightSym.type == .func) {
                    // Call method.
                    const func_sym = rightSym.cast(.func);
                    const recv = try sema_expr.symbol(c, leftSym, true, callee.left);
                    return c.semaCallFuncSymRec(func_sym, callee.left, recv, call.args.slice(), false, node);
                } else if (rightSym.type == .field) {
                    // Call field value.
                    const field = rightSym.cast(.field);
                    const recv = try sema_expr.symbol(c, leftSym, true, callee.left);
                    const callee_v = try sema_access.semaField(c, recv, callee.left, field.idx, field.type, callee.right);
                    return c.semaCallValue(callee_v, call.callee, call.args.slice(), callee.right);
                } else {
                    return c.reportErrorFmt("Cannot call symbol `{}`.", &.{v(rightSym.type)}, callee.right);
                }
            } else {
                // Look for sym under left module.
                const rightSym = try c.getResolvedSymOrFail(leftSym, right_name, callee.right);

                return try callSym(c, rightSym, callee.right, call.args.slice(), false, node);
            }
        } else {
            // Look for sym under left type's module.
            const rightSym = (try c.accessResolvedSym(leftRes.type, right_name, callee.right)) orelse b: {
                // `hr.get()` of `hr &^H` calls the method of `H` like `hr.*.get()` (N-10).
                const one_ref = try sema_expr.derefToOneRef(c, leftRes, callee.left);
                if (one_ref.type != leftRes.type) {
                    if (try c.accessResolvedSym(one_ref.type, right_name, callee.right)) |sym| {
                        leftRes = one_ref;
                        break :b sym;
                    }
                }
                // A method of an embedded member is found through every reference too (`h.ea()` of `h ^H`, N-15).
                if (one_ref.type.getBaseType().has_embeddings()) {
                    if (try get_embedded_sym(c, one_ref.type.getBaseType().cast(.struct_t), right_name, callee.right)) |embedded_res| {
                        leftRes = try semaEmbeddedRec(c, one_ref, embedded_res, right_name, callee.right);
                        break :b embedded_res.sym;
                    }
                }
                const type_name = try c.sema.allocTypeName(leftRes.type);
                defer c.alloc.free(type_name);
                const hint = try sema_hint.suggestMember(c, leftRes.type, right_name, callee.right);
                return c.reportErrorFix("Cannot find the symbol `{}` in `{}`.{}", &.{v(right_name), v(type_name), v(hint)}, callee.right, sema_hint.suggestedFix(c, right_name, callee.right));
            };

            if (rightSym.type == .func) {
                if (rightSym.cast(.func) == c.sema.scope_start_sym) {
                    return sema_stmt.semaScopeStart(c, callee.left, leftRes, call, node);
                }
                if (rightSym.cast(.func) == c.sema.scope_spawn_sym) {
                    return sema_stmt.semaScopeSpawn(c, callee.left, leftRes, call, node);
                }
                if (rightSym.cast(.func) == c.sema.scope_active_sym or rightSym.cast(.func) == c.sema.scope_cancel_after_sym) {
                    sema_stmt.noteScopeNameUse(c, callee.left, leftRes);
                } else if (rightSym.cast(.func) == c.sema.scope_timeout_sym) {
                    try sema_stmt.noteScopeTimeout(c, callee.left, leftRes, node);
                }
                return c.semaCallFuncSymRec(rightSym.cast(.func), callee.left, leftRes, call.args.slice(), false, node);
            } else if (rightSym.type == .func_template) {
                // const template = rightSym.cast(.func_template);
                // if (template.callable) {
                //     return c.semaCallGenericFuncRec(template, callee.left, leftRes, call.args, node);
                // } else {
                    return c.reportErrorFmt("Expand the function template first.", &.{v(right_name)}, callee.left);
                // }
            } else if (rightSym.type == .field) {
                // Call field value. The receiver is already evaluated: analyzing `call.callee` again would run
                // `mk().f(1)`'s `mk()` twice.
                try cy.module.check_sym_visible(c, rightSym, callee.right);
                const field = rightSym.cast(.field);
                const callee_v = try sema_access.semaField(c, leftRes, callee.left, field.idx, field.type, callee.right);
                return c.semaCallValue(callee_v, call.callee, call.args.slice(), callee.right);
            } else {
                const callee_v = try c.semaExpr(call.callee, .{});
                return c.semaCallValue(callee_v, call.callee, call.args.slice(), callee.right);
            }
        }
    } else if (call.callee.type() == .dot) {
        const target_t = opt_target orelse {
            return c.reportError("Cannot tell the type to initialize. Write the type.", node);
        };
        const sym = try c.getResolvedSymOrFail(&target_t.sym().head, "@init", node);
        const init_sym = try requireFuncSym(c, sym, node);
        return c.semaCallFuncSym(init_sym, call.args.slice(), false, node);
    } else if (call.callee.type() == .ident or call.callee.type() == .at_lit) {
        const name = call.callee.as_name();
        const varRes = try sema_local.lookupIdent(c, name, call.callee);
        if (call.callee.type() == .at_lit and varRes == .static) {
            try sema_expr.checkIntrinsicUse(c, call.callee);
        }
        switch (varRes) {
            .local => {
                const calleeRes = try c.semaExpr(call.callee, .{});
                return c.semaCallValue(calleeRes, call.callee, call.args.slice(), node);
            },
            .capture => |idx| {
                var callee = try sema_expr.semaCaptured(c, idx, node);
                callee = try sema_move.semaOwn(c, callee, node);
                return c.semaCallValue(callee, call.callee, call.args.slice(), node);
            },
            .static => |sym| {
                return callSym(c, sym, call.callee, call.args.slice(), false, node);
            },
            .ct_var => {
                return c.reportErrorFmt("TODO ct_var", &.{}, call.callee);
            },
            .ct_value => |ct_value| {
                defer c.heap.destructValue(ct_value);
                if (ct_value.type.id() == bt.Type) {
                    const type_ = ct_value.value.asPtr(*cy.Type);
                    const sym = type_.sym();
                    return callSym(c, @ptrCast(sym), call.callee, call.args.slice(), false, node);
                } else {
                    if (ct_value.type.kind() == .func_sym) {
                        const func = ct_value.value.asPtr(*cy.Func);
                        return c.semaCallFunc(func, call.args.slice(), node);
                    } else {
                        return c.reportErrorFmt("TODO ct_value", &.{}, call.callee);
                    }
                }
            },
        }
    } else if (call.callee.type() == .dot_lit and opt_target != null) {
        // `.circle(2.0)` and `return .value(x)` find the case or function in the target type, as `.empty` does.
        // `?Shape` looks in `Shape`.
        const target_t = if (opt_target.?.kind() == .option) opt_target.?.cast(.option).child_t else opt_target.?;
        const name = call.callee.cast(.dot_lit).as_dot_infer_name();
        if (try c.getResolvedSym(&target_t.sym().head, name, call.callee)) |sym| {
            return callSym(c, sym, call.callee, call.args.slice(), false, node);
        }
        return c.reportErrorFmt("`{}` has no case or function `{}`.", &.{v(target_t.name()), v(name)}, call.callee);
    } else {
        const calleeRes = try c.semaExprSkipSym(call.callee, .{});
        if (calleeRes.resType == .sym) {
            return callSym(c, calleeRes.data.sym, call.callee, call.args.slice(), false, node);
        } else if (calleeRes.resType == .func) {
            return c.semaCallFunc(calleeRes.data.func, call.args.slice(), @ptrCast(node));
        } else {
            return c.semaCallValue(calleeRes, call.callee, call.args.slice(), node);
        }
    }
}
