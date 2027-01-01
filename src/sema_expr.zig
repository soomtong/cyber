const std = @import("std");
const stdx = @import("stdx");
const cy = @import("cyber.zig");
const ir = cy.ir;
const bt = cy.types.BuiltinTypes;
const sema_func = cy.sema_func;
const sema_type = cy.sema_type;
const ct_inline = cy.ct_inline;
const Argument = cy.sema_func.Argument;
const cte = cy.cte;
const fmt = cy.fmt;
const v = fmt.v;
const ast = cy.ast;
const TypeId = cy.types.TypeId;
const Sym = cy.Sym;
const TypeValue = cy.TypeValue;
const log = cy.log.scoped(.sema);
const sema = cy.sema;
const sema_stmt = cy.sema_stmt;
const sema_local = cy.sema_local;
const sema_borrow = cy.sema_borrow;
const sema_call = cy.sema_call;
const sema_hint = cy.sema_hint;
const sema_access = cy.sema_access;
const sema_resolve = cy.sema_resolve;
const sema_switch = cy.sema_switch;
const sema_move = cy.sema_move;
const sema_init = cy.sema_init;
const sema_lit = cy.sema_lit;

/// Analyzes an operand of `and` or `or`, which must be a `bool`. The error for an option explains that
/// `if ok and s.index(x) |i|:` unwraps the whole condition, so the `|i|` does not reach the operand.
fn semaLogicOperand(c: *cy.Chunk, node: *ast.Node) !sema.ExprResult {
    const res = try c.semaExprTarget(node, c.sema.bool_t);
    if (res.type.id() == bt.Bool or res.type.id() == bt.Never) return res;
    if (res.type.kind() == .option) {
        const type_name = try c.sema.allocTypeName(res.type);
        defer c.alloc.free(type_name);
        return c.reportErrorFmt("Expected type `bool`, found `{}`. `|v|` unwraps the whole condition of the `if`, not an operand of `and` or `or`. Unwrap the option in an `if` of its own inside this one: `if x |v|:`, or compare it with `none`.", &.{v(type_name)}, node);
    }
    return sema_lit.reportExpectedType(c, c.sema.bool_t, res.type, node);
}

fn semaLogicOr(c: *cy.Chunk, left: *ast.Node, right: *ast.Node, node: *ast.Node) !sema.ExprResult {
    const res_local = try sema_local.declareHiddenLocal(c, "_temp", c.sema.bool_t, null, node);

    const outer = try sema_local.pushBlock(c, node);
    {
        // The left operand always runs: a move in it is a move in the block around the expression (`moveBlock`).
        c.block().move_branch = .if_cond;
        const cond = try semaLogicOperand(c, left);
        c.semaBlocks.items[outer].move_branch = .none;

        _ = try sema_local.pushBlock(c, left);
        {
            const true_value = try sema_lit.semaTrue(c, left);
            _ = try c.ir.pushStmt(.set_local, left, .{
                .id = @intCast(res_local.ir_id),
                .right = true_value.ir,
            });
            try sema_stmt.semaBreakTo(c, outer, left);
        }
        const block = try sema_local.popBlock2(c, false);
        _ = try c.ir.pushStmt(.if_block, left, .{
            .cond_expr = cond.ir,
            .body_head = block.first,
        });

        const right_value = try semaLogicOperand(c, right);
        _ = try c.ir.pushStmt(.set_local, right, .{
            .id = @intCast(res_local.ir_id),
            .right = right_value.ir,
        });
    }
    const block = try sema_local.popBlock(c);
    _ = try c.ir.pushStmt(.block, @ptrCast(node), .{ .bodyHead = block.first });

    const res = try takeHiddenResult(c, res_local.id, node);
    return sema.ExprResult.init2(res);
}

fn semaLogicAnd(c: *cy.Chunk, left: *ast.Node, right: *ast.Node, node: *ast.Node) !sema.ExprResult {
    const res_local = try sema_local.declareHiddenLocal(c, "_temp", c.sema.bool_t, null, node);

    const outer = try sema_local.pushBlock(c, node);
    {
        // The left operand always runs: a move in it is a move in the block around the expression (`moveBlock`).
        c.block().move_branch = .if_cond;
        var cond = try semaLogicOperand(c, left);
        c.semaBlocks.items[outer].move_branch = .none;
        const expr = try c.ir.newExpr(.unary_op, c.sema.bool_t, left, .{
            .childT = c.sema.bool_t, .op = .lnot, .expr = cond.ir,
        });
        cond = sema.ExprResult.init2(expr);

        _ = try sema_local.pushBlock(c, left);
        {
            const false_value = try sema_lit.semaFalse(c, left);
            _ = try c.ir.pushStmt(.set_local, left, .{
                .id = @intCast(res_local.ir_id),
                .right = false_value.ir,
            });
            try sema_stmt.semaBreakTo(c, outer, left);
        }
        const block = try sema_local.popBlock2(c, false);
        _ = try c.ir.pushStmt(.if_block, left, .{
            .cond_expr = cond.ir,
            .body_head = block.first,
        });

        const right_value = try semaLogicOperand(c, right);
        _ = try c.ir.pushStmt(.set_local, right, .{
            .id = @intCast(res_local.ir_id),
            .right = right_value.ir,
        });
    }
    const block = try sema_local.popBlock(c);
    _ = try c.ir.pushStmt(.block, @ptrCast(node), .{ .bodyHead = block.first });

    const res = try takeHiddenResult(c, res_local.id, node);
    return sema.ExprResult.init2(res);
}

pub fn semaLogicAnd2(c: *cy.Chunk, left: *ast.Node, left_value: sema.ExprResult, right: *ast.Node, right_value: sema.ExprResult, node: *ast.Node) !sema.ExprResult {
    const res_local = try sema_local.declareHiddenLocal(c, "_temp", c.sema.bool_t, null, node);

    const outer = try sema_local.pushBlock(c, node);
    {
        var cond = left_value;
        const expr = try c.ir.newExpr(.unary_op, c.sema.bool_t, left, .{
            .childT = c.sema.bool_t, .op = .lnot, .expr = left_value.ir,
        });
        cond = sema.ExprResult.init2(expr);

        _ = try sema_local.pushBlock(c, left);
        {
            const false_value = try sema_lit.semaFalse(c, left);
            _ = try c.ir.pushStmt(.set_local, left, .{
                .id = @intCast(res_local.ir_id),
                .right = false_value.ir,
            });
            try sema_stmt.semaBreakTo(c, outer, left);
        }
        const block = try sema_local.popBlock2(c, false);
        _ = try c.ir.pushStmt(.if_block, left, .{
            .cond_expr = cond.ir,
            .body_head = block.first,
        });

        _ = try c.ir.pushStmt(.set_local, right, .{
            .id = @intCast(res_local.ir_id),
            .right = right_value.ir,
        });
    }
    const block = try sema_local.popBlock(c);
    _ = try c.ir.pushStmt(.block, @ptrCast(node), .{ .bodyHead = block.first });

    const res = try takeHiddenResult(c, res_local.id, node);
    return sema.ExprResult.init2(res);
}

/// Whether `.name` names a member of `type_`: a case of an enum or a choice, or a symbol of the type.
fn hasDotMember(c: *cy.Chunk, type_: *cy.Type, name: []const u8, node: *ast.Node) !bool {
    switch (type_.kind()) {
        .enum_t => return type_.cast(.enum_t).getCase(name) != null,
        .choice => return type_.cast(.choice).getCase(name) != null,
        .struct_t => return (try c.getResolvedSym(&type_.sym().head, name, node)) != null,
        else => return false,
    }
}

pub fn symbol(c: *cy.Chunk, sym: *Sym, prefer_ct_sym: bool, node: *ast.Node) !sema.ExprResult {
    return symbol2(c, sym, prefer_ct_sym, null, node);
}

/// The function signature of a value target: `fn(T) -> U`, `Func[...]`, `&OpaqueFunc[...]`, `fnsym(T) -> U` (a
/// `const` template parameter, N-28), or one of them in an option (`?fn(T) -> U`).
pub fn targetFuncSig(opt_target: ?*cy.Type) ?*cy.FuncSig {
    var target_t = opt_target orelse return null;
    if (target_t.kind() == .option) target_t = target_t.cast(.option).child_t;
    if (target_t.kind() == .func_sym) return target_t.cast(.func_sym).sig;
    return sema_func.funcSigOfType(target_t);
}

/// The overload of `func_sym` whose signature fits the function type target `opt_target`, as in
/// `var f fn(int) -> int = foo`. Null when there is no such target, or when not exactly one overload fits (N-26).
pub fn overloadForTarget(c: *cy.Chunk, func_sym: *cy.sym.FuncSym, opt_target: ?*cy.Type, node: *ast.Node) !?*cy.Func {
    const target_sig = targetFuncSig(opt_target) orelse return null;
    var found: ?*cy.Func = null;
    var next: ?*cy.Func = func_sym.first;
    while (next) |func| : (next = func.next) {
        try sema_resolve.ensure_resolved_func(c, func, true, node);
        if (func.type == .generic or func.info.const_eval_only) continue;
        if (!cy.sema_err.sigFits(func.sig, target_sig)) continue;
        if (found != null) return null;
        found = func;
    }
    return found;
}

/// An overloaded function name as a value: the overload that the function type target picks, or an error. `path` is
/// the name as written (`S.m`, `m.foo`) for the hint.
fn overloadedFuncValue(c: *cy.Chunk, func: *cy.sym.FuncSym, opt_target: ?*cy.Type, path: []const u8, node: *ast.Node) !sema.ExprResult {
    if (try overloadForTarget(c, func, opt_target, node)) |picked| {
        return sema_call.sema_func_sym(c, picked, false, opt_target, node);
    }
    return reportOverloadedFuncValue(c, func, opt_target, path, node);
}

/// The error for an overloaded function name where one function is expected and `opt_target` does not pick one.
pub fn reportOverloadedFuncValue(c: *cy.Chunk, func: *cy.sym.FuncSym, opt_target: ?*cy.Type, path: []const u8, node: *ast.Node) anyerror {
    if (targetFuncSig(opt_target)) |target_sig| {
        const sig_str = c.sema.allocFuncSigStr(target_sig, true, c) catch |err| return err;
        defer c.alloc.free(sig_str);
        return c.reportErrorFmt("`{}` names {} overloaded functions, but not exactly one of them has the signature `fn{}`.", &.{
            v(path), v(func.numFuncs), v(sig_str)}, node);
    }
    return c.reportErrorFmt("`{}` names {} overloaded functions, so it cannot be used as a value without a function type. Write the type to pick one: `var f fn(int) -> int = {}`.", &.{
        v(path), v(func.numFuncs), v(path)}, node);
}

/// `symbol2` for the right side of `left.name`.
pub fn symbolOfAccess(c: *cy.Chunk, sym: *Sym, prefer_ct_sym: bool, opt_target: ?*cy.Type, left_n: *ast.Node, right_n: *ast.Node) !sema.ExprResult {
    if (sym.type == .func and !prefer_ct_sym) {
        const func = sym.cast(.func);
        if (func.numFuncs != 1) {
            const path = c.compiler.chunks.items[left_n.src()].ast.src[left_n.pos()..right_n.end()];
            return overloadedFuncValue(c, func, opt_target, path, right_n);
        }
    }
    return symbol2(c, sym, prefer_ct_sym, opt_target, right_n);
}

pub fn symbol2(c: *cy.Chunk, sym: *Sym, prefer_ct_sym: bool, opt_target: ?*cy.Type, node: *ast.Node) !sema.ExprResult {
    try sema_local.referenceSym(c, sym, node);
    switch (sym.type) {
        .const_ => {
            const const_ = sym.cast(.const_);
            const src_chunk = c.compiler.chunks.items[const_.head.declNode().src()];
            try sema_resolve.resolveConst(src_chunk, const_);

            // Use cached IR when target type matches or inferring from value.
            if (const_.ir) |expr| {
                if (opt_target) |target_t| {
                    if (target_t.id() == const_.type.id()) {
                        var const_res = sema.ExprResult.initCustom(expr, .const_, const_.type, .{ .const_ = sym });
                        const_res.owned = true;
                        return const_res;
                    }
                } else {
                    var const_res = sema.ExprResult.initCustom(expr, .const_, const_.type, .{ .const_ = sym });
                    const_res.owned = true;
                    return const_res;
                }
            }
            const res = try ct_inline.value(c, cy.TypeValue.init(const_.type, const_.value), opt_target, node);
            var const_res = sema.ExprResult.initCustom(res.ir, .const_, res.type, .{ .const_ = sym });
            const_res.owned = true;
            return const_res;
        },
        .userVar => {
            // In a global initializer this is allowed for a global that is initialized earlier.
            // `global_init.check` reports the others.
            const user_var = sym.cast(.userVar);
            try cy.global_init.recordGlobal(c, user_var);
            const src_chunk = c.compiler.chunks.items[user_var.head.declNode().src()];
            try sema_resolve.resolveUserVar(src_chunk, user_var, );
            const loc = try c.ir.newExpr(.global, user_var.type, node, .{ .sym = sym });
            var res = sema.ExprResult.initCustom(loc, .varSym, user_var.type, .{ .varSym = sym });
            res.addressable = true;
            return res;
        },
        .extern_var => {
            if (c.cur_sema_proc.global_init) {
                // Extern globals are bound after the global initializers run (`@initBindLib`).
                return c.reportError("A global initializer cannot use an extern global.", node);
            }
            const extern_var = sym.cast(.extern_var);
            const expr = try c.ir.newExpr(.global, extern_var.type, node, .{ .sym = sym });
            var res = sema.ExprResult.initCustom(expr, .varSym, extern_var.type, .{ .varSym = sym });
            res.addressable = true;
            return res;
        },
        .hostVar => {
            // The host binds its globals when the module loads, before any initializer runs.
            const host_var = sym.cast(.hostVar);
            const loc = try c.ir.newExpr(.global, host_var.type, node, .{ .sym = sym });
            var res = sema.ExprResult.initCustom(loc, .varSym, host_var.type, .{ .varSym = sym });
            res.addressable = true;
            return res;
        },
        .func => {
            // `symbol` being invoked suggests the func sym is not ambiguous.
            const func = sym.cast(.func);
            if (func.numFuncs != 1) {
                if (prefer_ct_sym) {
                    return sema.ExprResult.initCustom(undefined, .sym, c.sema.void_t, .{ .sym = sym });
                }
                return overloadedFuncValue(c, func, opt_target, c.nodeString(node), node);
            }
            return sema_call.sema_func_sym(c, func.first, prefer_ct_sym, opt_target, node);
        },
        .type => {
            if (prefer_ct_sym) {
                const sym_t = sym.getStaticType().?;
                return sema.ExprResult.initCustom(undefined, .sym, sym_t, .{ .sym = sym });
            }
            return c.reportError("A compile-time symbol cannot be used here. Expand it with `#{expr}`, or use it in a compile-time context.", node);
        },
        .union_case => {
            const case = sym.cast(.union_case);
            if (case.payload_t.id() != bt.Void) {
                if (prefer_ct_sym) {
                    return sema.ExprResult.initCustom(undefined, .sym, c.sema.void_t, .{ .sym = sym });
                }
                return c.reportError("This `cunion` case has a payload. Initialize it with one.", node);
            }
            return sema_init.semaInitCunionNoPayload(c, case.type, case.idx, node);
        },
        .choice_case => {
            const case = sym.cast(.choice_case);
            if (case.payload_t.id() != bt.Void) {
                if (prefer_ct_sym) {
                    return sema.ExprResult.initCustom(undefined, .sym, c.sema.void_t, .{ .sym = sym });
                }
                return c.reportError("This choice case has a payload. Initialize it with one.", node);
            }
            return sema_init.semaInitChoiceNoPayload(c, case, node);
        },
        .enum_case => {
            const case = sym.cast(.enum_case);
            return c.semaConst(case.val, case.type, node);
        },
        .chunk,
        .func_template,
        .template => {
            if (prefer_ct_sym) {
                return sema.ExprResult.initCustom(undefined, .sym, c.sema.void_t, .{ .sym = sym });
            }
        },
        .use_alias => {
            const alias = sym.cast(.use_alias);
            if (!alias.resolved) {
                try sema_resolve.resolveUseAlias(c, alias);
            }
            return symbol(c, alias.sym, prefer_ct_sym, node);
        },
        .type_const => {
            // `MyType[Foo]{...}` of a `type X[T] const:` template: the type that its body returns.
            const type_const = sym.cast(.type_const);
            try sema_type.resolve_type_const2(c, type_const, node);
            return symbol2(c, @ptrCast(type_const.type.sym()), prefer_ct_sym, opt_target, node);
        },
        .type_alias => {
            const alias = sym.cast(.type_alias);
            if (!alias.resolved) {
                try sema_type.resolve_type_alias(c, alias);
            }
            return symbol(c, @ptrCast(alias.sym), prefer_ct_sym, node);
        },
        .field => {
            return c.reportErrorFmt("A field cannot be used without a value that has it.", &.{}, node);
        },
        else => {
            return c.reportErrorFmt("Unsupported: {}", &.{v(sym.type)}, node);
        }
    }

    return c.reportErrorFmt("The symbol `{}` cannot be used as a value at run time.", &.{v(sym.name())}, node);
}

/// Reads the result of an expression out of its hidden local and kills the local. The local is `.dead` until the
/// branches set it, so a branch that leaves early does not see it alive.
///
/// The read is a move, as in `sema_alias`. When the cancel pad of a later operand runs before the consumer takes the
/// value (`W{b: f() !else g(), n: susp()}`), that pad destructs the value (`sema_move.seqPush`).
///
/// A value with nothing to destruct is read as a plain local. A moved read is held in a local of its own when a later
/// operand runs a statement, and a long list of branch results would use up the locals.
pub fn takeHiddenResult(c: *cy.Chunk, id: sema.LocalId, node: *ast.Node) !*ir.Expr {
    c.varStack.items[id].type = .local;
    const read = (try semaLocal(c, id, node)).ir;
    if (read.code == .local and read.type.isManaged()) {
        read.cast(.local).moved = true;
        c.varStack.items[id].branch_result = true;
    }
    c.varStack.items[id].type = .dead;
    return read;
}

pub fn semaLocal(c: *cy.Chunk, id: sema.LocalId, node: *ast.Node) !sema.ExprResult {
    const local = &c.varStack.items[id];
    switch (local.type) {
        .local => {
            const expr = try c.ir.newExpr(.local, local.decl_t, node, .{ .id = local.inner.local.id });
            var res = sema.ExprResult.initLocal(expr, local.stack_idx);
            res.addressable = true;
            if (local.has_inactive_struct_fields) {
                c.temp_access_path.var_id = local.stack_idx;
                c.temp_access_path.struct_field_offset = 0;
                c.temp_access_path.state_len = local.decl_t.cast(.struct_t).field_state_len;
                res.check_struct_field_access = true;
            }
            return res;
        },
        .dead => {
            if (local.undef_init and c.ptr_of_root == node and isBuiltinModuleNode(c, node)) {
                // `*x` of a local declared with `undef` in a builtin module: the code writes the value in place
                // (`@memcpy(as *x, ...)`, `@ptr_init(*meta.access(x, f), ...)`). A script has no such write.
                if (c.move_undo_depth > 0) {
                    try c.move_undo.append(c.alloc, .{ .id = id, .revive = true, .site = c.moved_sites.get(id), .has_site = true, .undef_init = true });
                }
                local.undef_init = false;
                local.type = .local;
                _ = c.moved_sites.remove(id);
                return semaLocal(c, id, node);
            }
            if (c.assign_left == node and c.moved_sites.contains(id) and !local.inner.local.hidden) {
                // The left side of `x = y`: the assignment gives a moved local a value again (`semaAssignStmt`).
                const expr = try c.ir.newExpr(.local, local.decl_t, node, .{ .id = local.inner.local.id });
                var res = sema.ExprResult.initLocal(expr, local.stack_idx);
                res.addressable = true;
                return res;
            }
            if (c.moved_sites.get(id)) |site| {
                const ast_ = c.compiler.chunks.items[site.src()].ast;
                var line: u32 = undefined;
                var col: u32 = undefined;
                var line_start: u32 = undefined;
                ast_.computeLinePos(site.pos(), &line, &col, &line_start);
                if (local.undef_init) {
                    return c.reportErrorFmt("`{}` has no value yet: it was declared with `undef` at {}:{}. Assign it a value first.", &.{v(local.name()), v(line + 1), v(col + 1)}, node);
                }
                return c.reportErrorFmt("`{}` was moved at {}:{}. Borrow it with `&{}` or clone it to use it here.", &.{v(local.name()), v(line + 1), v(col + 1), v(local.name())}, node);
            }
            return c.reportErrorFmt("`{}` is no longer alive in this scope.", &.{v(local.name())}, node);
        },
    }
}

pub fn semaCaptured(c: *cy.Chunk, idx: usize, node: *ast.Node) !sema.ExprResult {
    const info = &c.proc().captures.items[idx];
    const loc = try c.ir.newExpr(.captured, info.val_t, node, .{ .idx = @intCast(idx) });
    if (info.copy) {
        // The closure has its own `^T` copy of the local. The borrows of the copy in the lambda (`acc.add(1)` of a
        // `fn (&&Acc) add`, `&&acc`, `r := &acc.items[0]`) are checked against the captured local. That local outlives
        // the lambda's locals, and the copy lives as long as the closure. A method can change the copy, but an
        // assignment to the copy is an error (`sema_assign.checkConstPart`). The borrows of the local itself are set
        // aside until `popLambdaProc`, because they point into the local and not into the copy.
        if (!info.borrows_set_aside) {
            const outer = &c.varStack.items[info.parent_var_idx];
            info.outer_borrows = outer.active_borrows;
            info.outer_ex_borrows = outer.active_ex_borrows;
            outer.active_borrows = 0;
            outer.active_ex_borrows = 0;
            info.borrows_set_aside = true;
        }
        var res = try semaDeref(c, sema.ExprResult.init2(loc), node);
        res.data.value.parent_local = info.parent_var_idx;
        return res;
    }
    var res = sema.ExprResult.initCustom(loc, .capturedLocal, info.val_t, undefined);
    res.addressable = true;
    return res;
}

fn semaIdent(c: *cy.Chunk, cstr: sema.Cstr, prefer_ct_sym: bool, node: *ast.Node) !sema.ExprResult {
    const name = node.cast(.ident).name.slice();
    return semaIdent2(c, cstr, prefer_ct_sym, name, node);
}

fn semaIdent2(c: *cy.Chunk, cstr: sema.Cstr, prefer_ct_sym: bool, name: []const u8, node: *ast.Node) !sema.ExprResult {
    const res = try sema_local.lookupIdent(c, name, node);
    switch (res) {
        .local => |id| {
            return semaLocal(c, id, node);
        },
        .capture => |idx| {
            return semaCaptured(c, idx, node);
        },
        .static => |sym| {
            if (cstr.return_infer_error and !prefer_ct_sym and sym.type == .type) {
                // A type is not a runtime argument: the overload does not match (`make(int, 1)` with a
                // `make(x str, n int)` overload). The call tries the next one.
                return sema.ExprResult.initInferError(error.CtSymbol);
            }
            return symbol2(c, sym, prefer_ct_sym, cstr.target_t, node);
        },
        .ct_var => {
            const var_t = res.ct_var.getType();
            if (cstr.return_infer_error and !prefer_ct_sym and var_t.id() == bt.Type) {
                return sema.ExprResult.initInferError(error.CtSymbol);
            }
            const type_value = TypeValue.init(var_t, res.ct_var.value);
            return ct_inline.value(c, type_value, cstr.target_t, node);
        },
        .ct_value => |ct_value| {
            defer c.heap.destructValue(ct_value);
            // A type parameter is not a runtime argument either (`g(T, 1)` in a template, N-188).
            if (cstr.return_infer_error and !prefer_ct_sym and ct_value.type.id() == bt.Type) {
                return sema.ExprResult.initInferError(error.CtSymbol);
            }
            return ct_inline.value(c, ct_value, cstr.target_t, node);
        },
    }
}

pub fn semaArray(c: *cy.Chunk, array_t: *cy.Type, args: []*ir.Expr, node: *ast.Node) !sema.ExprResult {
    const init_elems = (try c.getResolvedSym(@ptrCast(array_t.sym()), "@init_sequence", node)).?;
    return sema_init.sema_init_seq2(c, init_elems, args, node);
}

pub fn semaStringTemplate(c: *cy.Chunk, template: *ast.StringTemplate) !sema.ExprResult {
    const nexprs = template.parts.len / 2;

    const str_span_t = try sema.get_span_type(c, c.sema.str_t);
    const str_borrow_t = try sema.getBorrowType(c, c.sema.str_t);

    // strs as [&]str
    const nstrs = nexprs+1;
    const strs_loc = try c.ir.allocArray(*ir.Expr, nstrs);
    for (0..nexprs+1) |i| {
        const str_n = template.parts[i*2];
        const str = str_n.cast(.stringt_part).value.slice();
        const str_res = try c.semaString(str, str_n);
        strs_loc[i] = str_res.ir;
    }
    const str_vec_t = try sema.getVectorType(c, c.sema.str_t, @intCast(nstrs));
    const strs_init = try semaVector(c, str_vec_t, strs_loc, @ptrCast(template));
    const strs_local = try sema_local.declareHiddenLocal(c, "_strs_vec", str_vec_t, strs_init, @ptrCast(template));
    const strs = try semaLocal(c, strs_local.id, @ptrCast(template));
    const str_base = try semaAddressOf(c, strs, str_borrow_t, @ptrCast(template));
    const str_span = try sema_init.sema_span(c, str_span_t, str_base, @intCast(nstrs), @ptrCast(template));

    // exprs as [&]str
    const exprs_loc = try c.ir.allocArray(*ir.Expr, nexprs);
    const seq_tmpl_start = c.seq_pending.items.len;
    errdefer sema_move.seqPop(c, seq_tmpl_start);
    for (0..nexprs) |i| {
        const expr = template.parts[1 + i*2].cast(.stringt_expr);
        var res = try c.semaExpr(expr.child, .{});
        res = try cy.sema_err.toOpenError(c, res, expr.child);
        if (res.type.kind() == .result and !sema_hint.inGenericCode(c)) {
            const type_name = try c.sema.allocTypeName(res.type);
            defer c.alloc.free(type_name);
            return c.reportErrorFmt("Cannot print `{}`. Unwrap it with `!` first, or handle the error with `!else` or `try`.", &.{v(type_name)}, expr.child);
        }

        // `'%{m}'` reads a `Map` through a borrow, as `print(m)` does: the value stays where it is.
        res = try sema_borrow.semaViewArg(c, res, expr.child);
        const to_print_string_func = try sema.getToPrintStringFunc(c, res.type, expr.child);
        const expr_arg = Argument.initPreResolved(expr.child, res);
        const expr_str = try c.semaCallFunc2(to_print_string_func, &.{expr_arg}, &.{}, expr.child);
        exprs_loc[i] = expr_str.ir;
        try sema_move.seqPush(c, &exprs_loc[i], expr_str.owned, expr.child);
    }
    sema_move.seqPop(c, seq_tmpl_start);
    const expr_vec_t = try sema.getVectorType(c, c.sema.str_t, @intCast(nexprs));
    const exprs_init = try semaVector(c, expr_vec_t, exprs_loc, @ptrCast(template));
    const exprs_local = try sema_local.declareHiddenLocal(c, "_exprs_vec", expr_vec_t, exprs_init, @ptrCast(template));
    const exprs = try semaLocal(c, exprs_local.id, @ptrCast(template));
    const expr_base = try semaAddressOf(c, exprs, str_borrow_t, @ptrCast(template));
    const expr_span = try sema_init.sema_span(c, str_span_t, expr_base, @intCast(nexprs), @ptrCast(template));

    const sym = c.sema.str_t.sym().getMod().getSym("interpolate").?;
    const func_sym = try sema_call.requireFuncSym(c, sym, @ptrCast(template));
    return c.semaCallFuncSym2(func_sym, @ptrCast(template), str_span, @ptrCast(template), expr_span, @ptrCast(template));
}

pub fn reportIncompatType(c: *cy.Chunk, exp_t: *cy.Type, act_t: *cy.Type, node: *ast.Node) anyerror {
    const exp_name = try c.sema.allocTypeName(exp_t);
    defer c.alloc.free(exp_name);
    const act_name = try c.sema.allocTypeName(act_t);
    defer c.alloc.free(act_name);
    var type_hint_buf: [512]u8 = undefined;
    const hint = sema_hint.redeclaredTypeHint(exp_t, act_t, .expected_found, &type_hint_buf);
    return c.reportErrorFmt("Expected type `{}`, found `{}`.{}", &.{v(exp_name), v(act_name), v(hint)}, node);
}

fn checkTypeCstr(c: *cy.Chunk, ctype: cy.TypeId, cstr_t: TypeId, node: *ast.Node) !void {
    return checkTypeCstr2(c, ctype, cstr_t, cstr_t, node);
}

fn checkTypeCstr2(c: *cy.Chunk, ctype: cy.TypeId, cstr_t: TypeId, reportCstrTypeId: TypeId, node: *ast.Node) !void {
    // Dynamic is allowed.
    if (ctype != bt.Dyn) {
        if (!cy.types.isTypeCompat(c.compiler, ctype, cstr_t)) {
            if (ctype == bt.Void) try sema_call.checkSliceInPlaceAssign(c, node);
            const cstrName = try c.sema.allocTypeName(reportCstrTypeId);
            defer c.alloc.free(cstrName);
            const typeName = try c.sema.allocTypeName(ctype);
            defer c.alloc.free(typeName);
            return c.reportErrorFmt("Expected type `{}`, found `{}`.", &.{v(cstrName), v(typeName)}, node);
        }
    }
}

fn pushExprRes(c: *cy.Chunk, res: sema.ExprResult) !void {
    try c.exprResStack.append(c.alloc, res);
}

pub fn semaMadd(c: *cy.Chunk, base: sema.ExprResult, scale: i64, mul: sema.ExprResult, node: *ast.Node) !sema.ExprResult {
    const scale_res = try c.semaConst(@bitCast(scale), c.sema.i64_t, node);
    const mul_res = try c.ir.newExpr(.mul, c.sema.i64_t, node, .{
        .left = mul.ir,
        .right = scale_res.ir,
    });
    const loc = try c.ir.newExpr(.add, c.sema.i64_t, node, .{
        .left = base.ir,
        .right = mul_res,
    });
    return sema.ExprResult.init2(loc);
}

pub fn semaAddressOf(c: *cy.Chunk, child: sema.ExprResult, ptr_t: *cy.Type, node: *ast.Node) !sema.ExprResult {
    const expr = try c.ir.newExpr(.address_of, ptr_t, node, .{
        .expr = child.ir,
    });
    var res = sema.ExprResult.init2(expr);
    res.data.value.parent_local = child.recParentLocal();
    return res;
}

pub fn sema_bitcast_nocheck(c: *cy.Chunk, expr: sema.ExprResult, target_t: *cy.Type, node: *ast.Node) !sema.ExprResult {
    const res = try c.ir.newExpr(.bitcast, target_t, node, .{
        .expr = expr.ir,
    });
    return sema.ExprResult.init2(res);
}

pub fn semaBitcast(c: *cy.Chunk, expr: sema.ExprResult, target_t: *cy.Type, node: *ast.Node) !sema.ExprResult {
    for ([_]*cy.Type{ target_t, expr.type }) |type_| {
        if (!type_.has_size()) {
            const name = try c.sema.allocTypeName(type_);
            defer c.alloc.free(name);
            return c.reportErrorFmt("The type `{}` has no size.", &.{v(name)}, node);
        }
    }
    if (target_t.size() != expr.type.size()) {
        return c.reportErrorFmt("Expected a value of the same size as the target type: the value has {} bytes, the target {}.", &.{v(expr.type.size()), v(target_t.size())}, node);
    }
    return sema_bitcast_nocheck(c, expr, target_t, node);
}

/// Dereferences a reference to a reference until one reference is left, for a member access: `hr.n` of `hr &^H` works
/// like `hr.*.n` (N-10). The access takes the last reference itself.
pub fn derefToOneRef(c: *cy.Chunk, res: sema.ExprResult, node: *ast.Node) !sema.ExprResult {
    var cur = res;
    while (cur.type.getRefLikeChild()) |child_t| {
        if (!child_t.isRefLike()) break;
        cur = try sema_move.semaManage(c, cur, node);
        cur = try semaDeref(c, cur, node);
    }
    return cur;
}

pub fn semaDeref(c: *cy.Chunk, ptr: sema.ExprResult, node: *ast.Node) !sema.ExprResult {
    const child_t = ptr.type.getRefLikeChild().?;
    try sema_type.requireValueType(c, child_t, "read as a value", node);
    const deref = try c.ir.newExpr(.deref, child_t, node, .{
        .expr = ptr.ir,
    });
    const parent_local = ptr.recParentLocal();
    var res = sema.ExprResult.init2(deref);
    res.data.value.parent_local = parent_local;
    // A dereference is always addressable: its address is the pointer value itself.
    // Taking `ptr.addressable` made `*(as[Ptr[T]] p)[i]` copy the element into a hidden
    // temp (no retain), return the temp's address and then destruct the temp.
    res.addressable = true;
    return res;
}

pub fn reportNoCopy(c: *cy.Chunk, type_: *cy.Type, node: *ast.Node) anyerror {
    const name = try c.sema.allocTypeName(type_);
    defer c.alloc.free(name);

    const no_copy = c.sema.types.items[bt.NoCopy].cast(.generic_trait);
    if (try sema_type.implements(c, type_, no_copy, node)) {
        return c.reportErrorFmt("Cannot copy `{}`: the type implements `NoCopy`.", &.{v(name)}, node);
    } else if (sema_type.deinitWithoutCopyIn(c, type_)) |cause| {
        // A `@deinit` without a `@copy` makes the type `NoCopy` (`sema_type.resolve_type_info`, N-260).
        if (cause == type_) {
            return c.reportErrorFmt("Cannot copy `{}`: the type has a `@deinit` and no `@copy`. Move the value with `move`, or give the type a `@copy`.", &.{v(name)}, node);
        }
        const cause_name = try c.sema.allocTypeName(cause);
        defer c.alloc.free(cause_name);
        return c.reportErrorFmt("Cannot copy `{}`: its member type `{}` has a `@deinit` and no `@copy`. Move the value with `move`, or give `{}` a `@copy`.", &.{v(name), v(cause_name), v(cause_name)}, node);
    } else {
        return c.reportErrorFmt("Cannot copy `{}`: a member of the type implements `NoCopy`.", &.{v(name)}, node);
    }
}

pub fn sema_copy(c: *cy.Chunk, expr: sema.ExprResult, node: *ast.Node) anyerror!sema.ExprResult {
    try sema_access.checkPartialMoveWhole(c, expr, "copy", node);
    if (expr.type.info.no_copy) {
        return reportNoCopy(c, expr.type, node);
    }
    if (!expr.type.hasCopyCtor()) {
        return expr;
    }

    switch (expr.type.id()) {
        else => {
            switch (expr.type.kind()) {
                .pointer => {
                    const pointer = expr.type.cast(.pointer);
                    if (pointer.ref and !expr.type.info.copy_user) {
                        const loc = try c.ir.newExpr(.retain, expr.type, node, .{
                            .expr = expr.ir,
                        });
                        return sema.ExprResult.initOwned(loc);
                    }
                },
                .func => {
                    if (!expr.type.info.copy_user) {
                        const loc = try c.ir.newExpr(.retain, expr.type, node, .{
                            .expr = expr.ir,
                        });
                        return sema.ExprResult.initOwned(loc);
                    }
                },
                else => {},
            }
        },
    }
    // Invoke @copy.
    const addr_expr = expr;
    if (!expr.addressable) {
        return c.reportErrorFmt("Unexpected value with managed type is not addressable.", &.{}, node);
        // const tempv = try declareHiddenLocal(c, "_temp", expr.type, expr, node);
        // addr_expr = try semaLocal(c, tempv.id, node);
    }
    const ptr_t = try sema.getPtrType(c, expr.type);
    // A copy only reads the place. Its address does not count as a borrow that an operand makes
    // (`sema_move.seqMayChange`).
    const borrow_roots_len = c.ir.borrow_roots.items.len;
    const ptr_loc = try c.ir.newExpr(.address_of, ptr_t, node, .{
        .expr = addr_expr.ir,
    });
    c.ir.borrow_roots.items.len = borrow_roots_len;
    const ptr = sema.ExprResult.init(ptr_loc, ptr_t);
    const copy_fn = try sema.getCopyFunc(c, expr.type, node);
    const arg = Argument.initPreResolved(node, ptr);
    return c.semaCallFunc2(copy_fn, &.{arg}, &.{}, node);
}

/// Skips emitting IR for a sym.
pub fn semaExprSkipSym(c: *cy.Chunk, node: *ast.Node, cstr: sema.Cstr) !sema.ExprResult {
    if (c.place_subst.items.len > 0) {
        if (try cy.sema_assign.semaPlaceSubst(c, node)) |res| return res;
    }
    switch (node.type()) {
        .group => {
            const child_n = node.cast(.group).child;
            return semaExprSkipSym(c, child_n, cstr);
        },
        .at_lit => {
            const name = node.cast(.at_lit).value.slice();
            if (c.semaProcs.items.len > 0) {
                const res = (try sema_resolve.getResolvedName(c, name, node)) orelse {
                    return sema_lit.reportOldSymbolLit(c, name, node);
                };
                try checkIntrinsicUse(c, node);
                switch (res.type) {
                    .sym => {
                        return symbol2(c, res.data.sym, true, cstr.target_t, node);
                    },
                    .ct_value => {
                        return c.reportErrorFmt("TODO ct_value", &.{}, node);
                    },
                    .ct_var => {
                        return c.reportErrorFmt("TODO ct_var", &.{}, node);
                    },
                }
            }
            return sema_lit.reportOldSymbolLit(c, name, node);
        },
        .ident => {
            return semaIdent(c, cstr, true, node);
        },
        .index_expr => {
            const index_expr = node.cast(.index_expr);
            var left = try semaExprSkipSym(c, index_expr.left, .{});
            if (left.resType == .sym) {
                switch (left.data.sym.type) {
                    .template => {
                        const template = left.data.sym.cast(.template);
                        const final_sym = try cy.template.expand_template_ast(c, template, index_expr.args.slice(), node);
                        return symbol(c, final_sym, true, node);
                    },
                    .func_template => {
                        const template = left.data.sym.cast(.func_template);
                        const func_res = try cy.template.expandTemplateFuncForArgs(c, template, index_expr.args.slice(), node);
                        return sema.ExprResult.initCustom(undefined, .func, c.sema.void_t, .{ .func = func_res });
                    },
                    .func => {
                        const func_sym = left.data.sym.cast(.func);
                        std.debug.assert(func_sym.numFuncs > 1);
                        const idx = try cte.evalCheck(c, index_expr.args.ptr[0], c.sema.i64_t);
                        const func = func_sym.get_func(@intCast(idx.value.asInt())) orelse {
                            return c.reportError("Index out of bounds.", index_expr.args.ptr[0]);
                        };
                        return sema_call.sema_func_sym(c, func, true, null, node);
                    },
                    else => {
                        left = try symbol(c, left.data.sym, false, node);
                    },
                }
            } else if (left.resType == .func) {
                return c.reportError("Expected an overloaded function.", node);
            }
            return sema_access.semaIndexExpr(c, index_expr.left, left, cstr, node);
        },
        .accessExpr => {
            const access = node.cast(.accessExpr);
            // A backtick name (`` E.`return` ``) is read as a value.
            if ((access.left.type() == .ident or access.left.type() == .accessExpr) and access.right.type() == .ident) {

                // TODO: Check if ident is sym to reduce work.
                return sema_access.semaAccessExpr(c, access, true, cstr.target_t);
            } else {
                return c.semaExpr(node, .{});
            }
        },
        .generic_vector_type => {
            const vector_t = node.cast(.generic_vector_type);
            const sym = try cy.template.expand_template_ast(c, c.sema.generic_vector_tmpl, &.{ vector_t.elem_t }, node);
            return sema.ExprResult.initCustom(undefined, .sym, sym.getStaticType().?, .{ .sym = sym });
        },
        .partial_vector_type => {
            const vector_t = node.cast(.partial_vector_type);
            const sym = try cy.template.expand_template_ast(c, c.sema.partial_vector_tmpl, &.{ vector_t.child, vector_t.n }, node);
            return sema.ExprResult.initCustom(undefined, .sym, sym.getStaticType().?, .{ .sym = sym });
        },
        .vector_type => {
            const vector_t = node.cast(.vector_type);
            const sym = try cy.template.expand_template_ast(c, c.sema.vector_tmpl, &.{ vector_t.child, vector_t.n }, node);
            return sema.ExprResult.initCustom(undefined, .sym, sym.getStaticType().?, .{ .sym = sym });
        },
        .span_type => {
            const span_type = node.cast(.span_type);
            const span_tmpl = if (span_type.is_const) c.sema.const_span_tmpl else c.sema.span_tmpl;
            const sym = try cy.template.expand_template_ast(c, span_tmpl, &.{ span_type.child }, node);
            return sema.ExprResult.initCustom(undefined, .sym, sym.getStaticType().?, .{ .sym = sym });
        },
        .slice_type => {
            const slice_type = node.cast(.slice_type);
            const sym = try cy.template.expand_template_ast(c, c.sema.slice_tmpl, &.{ slice_type.child }, node);
            return sema.ExprResult.initCustom(undefined, .sym, sym.getStaticType().?, .{ .sym = sym });
        },
        .option_type => {
            const option_type = node.cast(.option_type);
            const sym = try cy.template.expand_template_ast(c, c.sema.option_tmpl, &.{ option_type.child }, node);
            return sema.ExprResult.initCustom(undefined, .sym, sym.getStaticType().?, .{ .sym = sym });
        },
        .error_union => {
            const res_t = try cte.evalType(c, node);
            const sym: *cy.Sym = @ptrCast(res_t.sym());
            return sema.ExprResult.initCustom(undefined, .sym, res_t, .{ .sym = sym });
        },
        else => {
            // Not a symbol path.
            return c.semaExpr(node, cstr);
        },
    }
}

/// The vector type that a hint names, through an option or a result: `[3]int`, `?[3]int`, `![3]int`.
fn hintVectorType(target_t: *cy.Type) ?*cy.types.Vector {
    return switch (target_t.kind()) {
        .vector => target_t.cast(.vector),
        .option => hintVectorType(target_t.cast(.option).child_t),
        .result => hintVectorType(target_t.cast(.result).child_t),
        else => null,
    };
}

pub fn semaExprHint(c: *cy.Chunk, node: *ast.Node, target_t: ?*cy.Type) !sema.ExprResult {
    return try semaExpr(c, node, .{
        .target_t = target_t,
        .fit_target = false,
        .reqTypeCstr = false,
    });
}

pub fn semaExprTarget(c: *cy.Chunk, node: *ast.Node, target_t: ?*cy.Type) !sema.ExprResult {
    return try semaExpr(c, node, .{
        .target_t = target_t,
        .reqTypeCstr = false,
        .fit_target = true,
    });
}

pub fn semaExprCstr(c: *cy.Chunk, node: *ast.Node, target_t: *cy.Type) !sema.ExprResult {
    return try semaExpr(c, node, .{
        .target_t = target_t,
        .reqTypeCstr = true,
        .fit_target = true,
    });
}

/// `semaExprCstr` for a caller that tries something else when the type does not fit `target_t`. Instead of a report,
/// `fits` is set to false and the expression is returned with its own type. An error inside the expression is reported
/// as usual.
///
/// `fits` is never set to true, so the branches of an `if` or `switch` expression can share one flag. They are checked
/// the same way (`Cstr.soft_fits`). When a branch does not fit, the whole expression is returned with the type
/// `target_t` and `fits` is false.
pub fn semaExprCstrSoft(c: *cy.Chunk, node_: *ast.Node, target_t: *cy.Type, fits: *bool) !sema.ExprResult {
    return semaExprCstrSoftExact(c, node_, target_t, fits, false);
}

/// `semaExprCstrSoft`, with `exact` for `Cstr.soft_exact`.
pub fn semaExprCstrSoftExact(c: *cy.Chunk, node_: *ast.Node, target_t: *cy.Type, fits: *bool, exact: bool) !sema.ExprResult {
    // A group hands its constraint to the child, which would report.
    var node = node_;
    while (node.type() == .group) {
        node = node.cast(.group).child;
    }
    if (exact and !sema_func.literal_fits_exact(node, target_t)) {
        fits.* = false;
        return sema_lit.semaVoid(c, node);
    }
    const res = try semaExprUnchecked(c, node, .{
        .target_t = target_t,
        .reqTypeCstr = true,
        .fit_target = !exact,
        .return_infer_error = true,
        .soft_fits = fits,
        .soft_exact = exact,
    });
    if (res.resType == .infer_error) {
        // A literal that cannot be made for `target_t` (`{1, 2}` for `str`), or an inferred lambda whose body does not
        // have the result type that `target_t` declares. There is no expression, so the caller gets a placeholder to go
        // on with.
        fits.* = false;
        return sema_lit.semaVoid(c, node);
    }
    // `checkExprCstr` without the report.
    if (res.type == target_t) {
        return res;
    }
    if (!exact) {
        if (try sema_lit.semaFitTarget(c, res, target_t, node)) |new| {
            return new;
        }
    }
    if (res.type.id() != bt.Never) {
        fits.* = false;
    }
    return res;
}

/// `semaExprCstr`, or `semaExprCstrSoft` with `opt_fits`.
pub fn semaExprCstrOptSoft(c: *cy.Chunk, node: *ast.Node, target_t: *cy.Type, opt_fits: ?*bool, exact: bool) !sema.ExprResult {
    if (opt_fits) |fits| {
        return semaExprCstrSoftExact(c, node, target_t, fits, exact);
    }
    return semaExprCstr(c, node, target_t);
}

pub fn semaExpr(c: *cy.Chunk, node: *ast.Node, cstr: sema.Cstr) !sema.ExprResult {
    const res = try semaExprUnchecked(c, node, cstr);
    return checkExprCstr(c, res, cstr, node);
}

/// `semaExpr` before the result is checked against the constraint.
fn semaExprUnchecked(c: *cy.Chunk, node: *ast.Node, cstr: sema.Cstr) !sema.ExprResult {
    // Set current node for unexpected errors.
    c.curNode = node;
    const res = try c.semaExprNoCheck(node, cstr);
    return finishExpr(c, node, res);
}

/// The steps of `semaExprUnchecked` after the expression is analyzed.
fn finishExpr(c: *cy.Chunk, node: *ast.Node, res: sema.ExprResult) !sema.ExprResult {
    if (cy.Trace) {
        log.tracev("expr.{s}: end {s}", .{@tagName(node.type()), res.type.name()});
    }
    if (c.compiler.record_refs) {
        cy.refs.recordExpr(c, node, res.type);
    }
    if (c.compiler.config.deny_raw_ptrs) {
        try check_raw_ptr(c, res.type, node);
    }
    return res;
}

fn checkExprCstr(c: *cy.Chunk, res: sema.ExprResult, cstr: sema.Cstr, node: *ast.Node) !sema.ExprResult {
    if (cstr.target_t) |target_t| {
        if (target_t == res.type) {
            return res;
        }

        if (cstr.fit_target) {
            if (try sema_lit.semaFitTarget(c, res, target_t, node)) |new| {
                return new;
            }
        }

        if (res.type.id() == bt.Never) {
            return res;
        }

        if (cstr.reqTypeCstr) {
            return sema_lit.reportExpectedType(c, target_t, res.type, node);
        }
    }
    return res;
}

/// Reports a value of a raw pointer type in a script chunk when the host sets `deny_raw_ptrs` (F-06). Without `Ptr[T]`
/// and `PtrSpan[T]` values there is nothing to dereference at an arbitrary address (`as[Ptr[int]] 8`, `Ptr[int](8)`,
/// `as[Ptr[int]] &x` + `p[100000]`, `alloc(int)`, `PtrSpan[int]{length: 4}`). Standard module chunks are exempt because
/// the core library is built on raw pointers. `^T` and `&T` cannot be cast from an integer and stay allowed.
pub fn check_raw_ptr(c: *cy.Chunk, type_: *cy.Type, node: *ast.Node) !void {
    var ptr_t = type_;
    if (ptr_t.kind() == .null) {
        // An argument probed against overloads (`s.trim({' ', '\t'})`) has no type yet.
        return;
    }
    if (ptr_t.kind() == .option) {
        ptr_t = ptr_t.cast(.option).child_t;
    }
    if (!ptr_t.isPointer() and !ptr_t.isInstanceOf(c.sema.ptr_span_tmpl)) {
        return;
    }
    // The node's own chunk decides, not `c`: a struct field default such as `PtrSpan.ptr = none` is evaluated
    // under the script chunk that writes the initializer, and core nodes stay exempt.
    const node_chunk = c.compiler.chunks.items[node.src()];
    if (cy.compiler.is_std_module_uri(node_chunk.srcUri)) {
        return;
    }
    const name = try c.sema.allocTypeName(ptr_t);
    defer c.alloc.free(name);
    return c.reportErrorFmt("Raw pointer type `{}` is not allowed. The host disabled raw pointers for this script (`deny_raw_ptrs`).", &.{v(name)}, node);
}

pub fn semaExprNoCheck(c: *cy.Chunk, node: *ast.Node, cstr: sema.Cstr) anyerror!sema.ExprResult {
    try sema.enterNest(c, node);
    defer c.compiler.sema_nest -= 1;
    return semaExprNoCheck2(c, node, cstr);
}

fn semaExprNoCheck2(c: *cy.Chunk, node: *ast.Node, cstr: sema.Cstr) anyerror!sema.ExprResult {
    if (cy.Trace) {
        const nodeStr = c.encoder.formatTrunc(node);
        log.tracev("expr.{s}: \"{s}\"", .{@tagName(node.type()), nodeStr});
    }

    // The argument of an overload (`pick(1, if (c) g(2) else 3)`): a branch that does not fit the parameter makes the
    // candidate not match, instead of a report, so that the next candidate is tried (N-214). The overload match
    // discards what the expression generated (`sema_func.tryRtOverload`).
    if ((node.type() == .if_expr or node.type() == .switchExpr) and cstr.return_infer_error and cstr.target_t != null and
        cstr.soft_fits == null and !cstr.join_hint)
    {
        var fits = true;
        var soft = cstr;
        soft.soft_fits = &fits;
        // The exact pass of the match does not convert (N-243).
        soft.soft_exact = !cstr.fit_target;
        const res = try semaExprNoCheck2(c, node, soft);
        if (!fits) return sema.ExprResult.initInferError(error.BranchTarget);
        return res;
    }

    c.curNode = node;

    if (c.place_subst.items.len > 0) {
        if (try cy.sema_assign.semaPlaceSubst(c, node)) |res| return res;
    }

    if (node.type() == .lambda_cont_expr) {
        c.cur_cont_expr = node.cast(.lambda_cont_expr);
        const child = node.cast(.lambda_cont_expr).child;
        return c.semaExprNoCheck(child, cstr);
    }

    switch (node.type()) {
        .group, .unary_expr, .binExpr => {
            var buf: [48]u8 = undefined;
            if (try sema_lit.intLitText(c, node, cstr.target_t, &buf)) |text| {
                return (try sema_lit.semaInferSignedLit(c, text, unaryOperandTarget(cstr.target_t).?, 10, node)).?;
            }
        },
        else => {},
    }

    switch (node.type()) {
        .noneLit => {
            const target_t = cstr.target_t orelse {
                if (cstr.return_infer_error) {
                    return sema.ExprResult.initInferError(error.NoneTarget);
                }
                return c.reportErrorFmt("Cannot tell the type of `none` here. Write the option type.", &.{}, node);
            };
            if (cstr.return_infer_error and !noneFits(target_t)) {
                // The argument of an overload whose parameter is not a `?T`: the call tries the next one.
                return sema.ExprResult.initInferError(error.NoneTarget);
            }
            return c.semaNone(target_t, node);
        },
        .error_lit => {
            const name = node.cast(.error_lit).name.as_name();
            if (cstr.target_t) |target_t_| {
                // `error.X` where a set is expected: X must be one of its names. `?E` expects one of `E`.
                const target_t = if (target_t_.kind() == .option and cy.types.errSetOf(target_t_.cast(.option).child_t) != null)
                    target_t_.cast(.option).child_t
                else
                    target_t_;
                if (cy.types.errSetOf(target_t) != null) {
                    return cy.sema_err.semaErrorName(c, target_t, name, "", node);
                }
                if (cy.types.resultErrSet(target_t) != null) {
                    const res_name = try c.sema.allocTypeName(target_t);
                    defer c.alloc.free(res_name);
                    const what = try std.fmt.allocPrint(c.alloc, " of `{s}`", .{res_name});
                    defer c.alloc.free(what);
                    return cy.sema_err.semaErrorName(c, target_t.cast(.result).err_t, name, what, node);
                }
            }
            const id = try c.sema.ensureSymbol(name);
            return c.semaConst(@intCast(id), c.sema.error_t, node);
        },
        .dot_lit => {
            const name = node.cast(.dot_lit).as_dot_infer_name();
            if (cstr.target_t) |opt_target_t| {
                // `?Mode` infers from `Mode`, and the value becomes the payload: `return .payment`.
                var target_t = if (opt_target_t.kind() == .option) opt_target_t.cast(.option).child_t else opt_target_t;
                // `E!T` infers from the names of `E` and the members of `T`. A name in both is ambiguous.
                if (target_t.kind() == .result) {
                    const res_t = target_t.cast(.result);
                    const payload_t = if (res_t.child_t.kind() == .option) res_t.child_t.cast(.option).child_t else res_t.child_t;
                    const in_payload = try hasDotMember(c, payload_t, name, node);
                    if (cy.types.errSetOf(res_t.err_t)) |set| {
                        const id: u32 = @intCast(try c.sema.ensureSymbol(name));
                        if (set.has(id)) {
                            if (in_payload) {
                                const res_name = try c.sema.allocTypeName(target_t);
                                defer c.alloc.free(res_name);
                                const payload_name = try c.sema.allocTypeName(payload_t);
                                defer c.alloc.free(payload_name);
                                return c.reportErrorFmt("`.{}` is ambiguous in `{}`: it is a name of the error set and a member of `{}`. Write `error.{}` or `{}.{}`.", &.{
                                    v(name), v(res_name), v(payload_name), v(name), v(payload_name), v(name),
                                }, node);
                            }
                            return c.semaConst(id, res_t.err_t, node);
                        }
                        if (!in_payload and payload_t.kind() != .enum_t and payload_t.kind() != .choice) {
                            if (cstr.return_infer_error) {
                                return sema.ExprResult.initInferError(error.DotLitTarget);
                            }
                            const res_name = try c.sema.allocTypeName(target_t);
                            defer c.alloc.free(res_name);
                            const what = try std.fmt.allocPrint(c.alloc, " of `{s}`", .{res_name});
                            defer c.alloc.free(what);
                            return cy.sema_err.reportNotInSet(c, res_t.err_t, name, what, node);
                        }
                    } else if (!in_payload and payload_t.kind() != .enum_t and payload_t.kind() != .choice and !cstr.return_infer_error) {
                        return cy.sema_err.reportOpenDotName(c, name, node);
                    }
                    target_t = payload_t;
                }
                // `.NotFound` where a value of an error set is expected: a name of the set.
                if (cy.types.errSetOf(target_t) != null) {
                    if (cstr.return_infer_error) {
                        const id: u32 = @intCast(try c.sema.ensureSymbol(name));
                        if (!cy.types.errSetOf(target_t).?.has(id)) {
                            return sema.ExprResult.initInferError(error.DotLitTarget);
                        }
                    }
                    return cy.sema_err.semaErrorName(c, target_t, name, "", node);
                }
                if (target_t.id() == bt.Error and !cstr.return_infer_error) {
                    return cy.sema_err.reportOpenDotName(c, name, node);
                }
                if (target_t.kind() == .enum_t) {
                    const case = target_t.cast(.enum_t).getCase(name) orelse {
                        if (cstr.return_infer_error) {
                            return sema.ExprResult.initInferError(error.DotLitTarget);
                        }
                        return c.reportErrorFmt("The enum `{}` has no case `{}`.", &.{v(target_t.name()), v(name)}, node);
                    };
                    return c.semaConst(@intCast(case.val), target_t, node);
                }

                if (try c.getResolvedSym(&target_t.sym().head, name, node)) |sym| {
                    return symbol(c, sym, false, node);
                }
            }
            if (cstr.return_infer_error) {
                // The argument of an overload whose parameter type has no such member: the call tries the next one.
                return sema.ExprResult.initInferError(error.DotLitTarget);
            }
            return c.reportErrorFmt("Cannot resolve `.{}` here. The expected type is unknown, or it has no such member.", &.{v(name)}, node);
        },
        .at_lit => {
            const at_name = node.cast(.at_lit).value.slice();
            if (c.semaProcs.items.len > 0) {
                if ((try sema_resolve.getResolvedName(c, at_name, node)) != null) {
                    try checkIntrinsicUse(c, node);
                }
            }
            return sema_lit.reportOldSymbolLit(c, at_name, node);
        },
        .void_lit => {
            return c.semaVoid(node);
        },
        .undef_lit => {
            if (cstr.target_t) |target_t| {
                if (target_t.id() == bt.Never) {
                    return c.reportError("`undef` cannot have the type `never`, which has no value.", node);
                }
                const loc = try c.ir.newExpr(.undef, target_t, node, .{});
                return sema.ExprResult.initOwned(loc);
            } else {
                return c.reportErrorFmt("Cannot tell the type of `undef` here. Write the type.", &.{}, node);
            }
        },
        .trueLit => {
            return c.semaTrue(node);
        },
        .falseLit => return c.semaFalse(node),
        .floatLit => {
            const literal = node.cast(.floatLit).value.slice();
            // A `?f32` or `!f32` target reads the literal as an `f32` that is wrapped after, like an integer literal
            // (N-283).
            if (unaryOperandTarget(cstr.target_t)) |target_t| {
                if (target_t.id() == bt.F32) {
                    const val = try sema_lit.semaParseFloat(c, f32, literal, node);
                    return c.semaConst32(@bitCast(val), c.sema.f32_t, node);
                }
            }
            const val = try sema_lit.semaParseFloat(c, f64, literal, node);
            return c.semaConst(@bitCast(val), c.sema.f64_t, node);
        },
        .dec_u => {
            // `123u`: an unsigned decimal, stored as its 64-bit pattern.
            const literal = node.cast(.dec_u).asDecU();
            const val = try sema_lit.semaParseInt(c, u64, literal, 10, node);
            return c.semaConst(val, c.sema.i64_t, node);
        },
        .decLit => {
            const literal = node.cast(.decLit).value.slice();
            if (cstr.target_t) |target_t| {
                if (try sema_lit.semaInferSignedLit(c, literal, target_t, 10, node)) |res| {
                    return res;
                }
            }
            // A plain decimal is an `int`, so it must fit in i64. Larger bit patterns need `u`, hex or `r64`.
            const val = try sema_lit.semaParseInt(c, i64, literal, 10, node);
            return c.semaConst(@bitCast(val), c.sema.i64_t, node);
        },
        .binLit => {
            const literal = node.cast(.binLit).asBin();
            if (cstr.target_t) |target_t| {
                if (try sema_lit.semaInferUnsignedLit(c, literal, target_t, 2, node)) |res| {
                    return res;
                }
            }
            const val = try sema_lit.semaParseInt(c, u64, literal, 2, node);
            return c.semaConst(val, c.sema.i64_t, node);
        },
        .octLit => {
            const literal = node.cast(.octLit).asOct();
            if (cstr.target_t) |target_t| {
                if (try sema_lit.semaInferUnsignedLit(c, literal, target_t, 8, node)) |res| {
                    return res;
                }
            }
            const val = try sema_lit.semaParseInt(c, u64, literal, 8, node);
            return c.semaConst(val, c.sema.i64_t, node);
        },
        .hexLit => {
            const literal = node.cast(.hexLit).asHex();
            if (cstr.target_t) |target_t| {
                if (try sema_lit.semaInferUnsignedLit(c, literal, target_t, 16, node)) |res| {
                    return res;
                }
            }
            const val = try sema_lit.semaParseInt(c, u64, literal, 16, node);
            return c.semaConst(val, c.sema.i64_t, node);
        },
        .ident => {
            return try semaIdent(c, cstr, false, node);
        },
        .string_lit => {
            return c.semaStringTarget(node.cast(.string_lit).asString(), cstr.target_t, node);
        },
        .string_multi_lit => return c.semaStringTarget(node.cast(.string_multi_lit).asStringMulti(), cstr.target_t, node),
        .sq_string_lit => {
            return c.semaStringTarget(node.cast(.sq_string_lit).asString(), cstr.target_t, node);
        },
        .sq_string_multi_lit => return c.semaStringTarget(node.cast(.sq_string_multi_lit).asStringMulti(), cstr.target_t, node),
        .raw_string_lit => {
            const lit = node.cast(.raw_string_lit).asRawString();
            if (cstr.target_t) |target_t| {
                if (target_t.isPointer()) {
                    const child_t = target_t.cast(.pointer).child_t;
                    if (child_t.id() == bt.R8 or child_t.id() == bt.I8) {
                        return c.semaRawStringAs(lit, target_t, node);
                    }
                }
            }
            return c.semaRawString(lit, node);
        },
        .raw_string_multi_lit => {
            const lit = node.cast(.raw_string_multi_lit).asRawStringMulti();
            if (cstr.target_t) |target_t| {
                if (target_t.isPointer()) {
                    const child_t = target_t.cast(.pointer).child_t;
                    if (child_t.id() == bt.R8 or child_t.id() == bt.I8) {
                        return c.semaRawStringAs(lit, target_t, node);
                    }
                }
            }
            return c.semaRawString(lit, node);
        },
        .special_string_lit => {
            const special_string = node.cast(.special_string_lit);
            switch (special_string.kind) {
                .ascii_cp => {
                    const cp = try sema_lit.semaStringLitCodepoint(c, special_string.asString(), node);
                    if (cp > 0xFF) {
                        return c.reportError("Expected an ASCII codepoint.", node);
                    }
                    return c.semaConst8(@intCast(cp), c.sema.i8_t, node);
                },
                .unicode_cp => {
                    const cp = try sema_lit.semaStringLitCodepoint(c, special_string.asString(), node);
                    return c.semaConst(cp, c.sema.i64_t, node);
                },
                else => {
                    return c.reportErrorFmt("TODO", &.{}, node);
                },
            }
        },
        .if_expr => {
            const if_expr = node.cast(.if_expr);

            // Turn into if statement that writes to a result local.
            const res_local = try sema_local.declareHiddenLocal(c, "_temp", cstr.target_t orelse c.sema.void_t, null, node);
            // The local has no value until a branch sets it. A branch that returns (`if (c) a else f()!`) or a cancel
            // in a branch must not release it, as for `!else`.
            c.varStack.items[res_local.id].type = .dead;
            // Both branches can have an owner. A borrow result lives as long as the owner that goes out of scope first.
            var if_owner: ?sema.LocalId = null;
            const expr_created = c.alias_created.items.len;
            const expr_vals = c.alias_branch_vals.items.len;
            // The borrows of the branches start here, after those of the condition.
            var branch_created = expr_created;

            // The branches move outer locals like the ones of an `if` statement (`semaIfStmt`), and the condition
            // always runs.
            var branches: std.ArrayListUnmanaged(sema_stmt.IfBranch) = .empty;
            defer branches.deinit(c.alloc);
            var kept: std.ArrayListUnmanaged(sema.LocalId) = .empty;
            defer kept.deinit(c.alloc);
            // The branches set their number in a field of a `_branch` local (`sema_alias.BranchCond`, N-220).
            var tag = cy.sema_alias.beginBranchTag(c, 2, if (cstr.join_hint) null else cstr.target_t);
            const outer = try sema_local.pushBlock(c, node);
            c.semaBlocks.items[outer].move_branch = .if_cond;
            const outer_start = c.semaBlocks.items[outer].varStart;
            {
                const cond = try c.semaExprCstr(if_expr.cond, c.sema.bool_t);
                c.semaBlocks.items[outer].move_branch = .if_outer;
                const moves_start = c.branch_moves.items.len;
                const created_start = c.alias_created.items.len;
                branch_created = created_start;

                var target_t: *cy.Type = undefined;
                _ = try sema_local.pushBlock(c, node);
                c.block().move_branch = .branch;
                var body_end_reachable = true;
                const body_vals = c.alias_branch_vals.items.len;
                {
                    var body: sema.ExprResult = undefined;
                    if (cstr.target_t != null and !cstr.join_hint) {
                        const cstr_target_t = cstr.target_t.?;
                        body = try semaExprCstrOptSoft(c, if_expr.body, cstr_target_t, cstr.soft_fits, cstr.soft_exact);
                        target_t = cstr_target_t;
                    } else if (cstr.join_hint) {
                        body = try semaJoinBranch(c, if_expr.body, cstr.target_t.?);
                        target_t = body.type;
                        c.varStack.items[res_local.id].inner.local.declIrStart.cast(.declare_local).decl_t = target_t;
                        c.varStack.items[res_local.id].decl_t = target_t;
                    } else {
                        body = try c.semaExpr(if_expr.body, .{});
                        // `if (c) x else none` gives `?T`: the first branch is wrapped.
                        if (try noneDefaultOption(c, body.type, if_expr.else_expr)) |opt_t| {
                            body = try sema_init.semaWrapSome(c, opt_t.cast(.option), body, if_expr.body);
                        }
                        target_t = body.type;
                        c.varStack.items[res_local.id].inner.local.declIrStart.cast(.declare_local).decl_t = target_t;
                        c.varStack.items[res_local.id].decl_t = target_t;
                    }
                    if_owner = try sema_borrow.joinBranchBodyOwner(c, if_owner, body, c.block().varStart, if_expr.body);
                    body = try sema_move.semaOwn(c, body, if_expr.body);
                    _ = try c.ir.pushStmt(.set_local, if_expr.body, .{
                        .id = @intCast(res_local.ir_id),
                        .right = body.ir,
                    });
                    body_end_reachable = c.block().endReachable;
                    try cy.sema_alias.endBranchTag(c, &tag, 1, target_t, created_start, body_vals, if_expr.body);
                    try sema_stmt.semaBreakTo(c, outer, if_expr.body);
                }
                const if_stmts = try sema_local.popBlock2(c, false);
                const if_stmt = try c.ir.pushStmt(.if_block, node, .{
                    .cond_expr = cond.ir,
                    .body_head = if_stmts.first,
                });
                try sema_stmt.endIfBranch(c, &branches, &kept, &if_stmt.cast(.if_block).body_head, body_end_reachable, moves_start,
                    outer_start, outer_start);

                // Else.
                var sibling = try cy.sema_alias.saveSiblingLater(c, created_start);
                defer cy.sema_alias.restoreSiblingLater(c, &sibling);
                const else_created = c.alias_created.items.len;
                const else_vals = c.alias_branch_vals.items.len;
                const else_moves_start = c.branch_moves.items.len;
                c.semaBlocks.items[outer].move_branch = .branch;
                c.semaBlocks.items[outer].moves_start = @intCast(else_moves_start);
                // Without a target type, the type is the one of the first branch and the other must have it.
                const else_fits = if (cstr.target_t != null) cstr.soft_fits else null;
                var else_body = if ((cstr.target_t == null or cstr.join_hint) and isErrorOrResult(target_t))
                    try semaElseJoin(c, if_expr.else_expr, &target_t, res_local.id)
                else if ((cstr.target_t == null or cstr.join_hint) and target_t.id() == bt.Never) b: {
                    // `if (c) panic('x') else 1`: the first branch gives no value, so the type is the one of the other.
                    const res = if (cstr.join_hint)
                        try semaJoinBranch(c, if_expr.else_expr, cstr.target_t.?)
                    else
                        try c.semaExpr(if_expr.else_expr, .{});
                    target_t = res.type;
                    c.varStack.items[res_local.id].inner.local.declIrStart.cast(.declare_local).decl_t = target_t;
                    c.varStack.items[res_local.id].decl_t = target_t;
                    break :b res;
                } else
                    try semaExprCstrOptSoft(c, if_expr.else_expr, target_t, else_fits, false);
                if_owner = try sema_borrow.joinBranchBodyOwner(c, if_owner, else_body, outer_start, if_expr.else_expr);
                else_body = try sema_move.semaOwn(c, else_body, if_expr.else_expr);
                _ = try c.ir.pushStmt(.set_local, if_expr.else_expr, .{
                    .id = @intCast(res_local.ir_id),
                    .right = else_body.ir,
                });
                try cy.sema_alias.endBranchTag(c, &tag, 2, target_t, else_created, else_vals, if_expr.else_expr);
                c.semaBlocks.items[outer].move_branch = .if_outer;
                try sema_stmt.endIfBranch(c, &branches, &kept, null, c.block().endReachable, else_moves_start, outer_start,
                    c.varStack.items.len);
                if (kept.items.len > 0) {
                    try sema_stmt.joinBranchMoves(c, node, outer, branches.items, kept.items, true);
                }
                // The move of a local that belongs to a block further out is a move of the enclosing branch. The block
                // around the expression can be one that passes its moves on (the condition of an `if` statement, the
                // left of an `and`).
                c.branch_moves.items.len = moves_start;
                const parent_start = c.semaBlocks.items[sema_move.moveBlockFrom(c, outer - 1)].varStart;
                for (kept.items) |id| {
                    if (id < parent_start) try c.branch_moves.append(c.alloc, id);
                }
            }
            const stmts = try sema_local.popBlock(c);
            _ = try c.ir.pushStmt(.block, node, .{
                .bodyHead = stmts.first,
            });

            const res = try takeHiddenResult(c, res_local.id, node);
            try cy.sema_alias.noteBranchResult2(c, expr_created, branch_created, expr_vals, res);
            var if_res = sema.ExprResult.initOwned(res);
            if_res.data.value.parent_local = if_owner;
            return if_res;
        },
        .as_expr => {
            const as_expr = node.cast(.as_expr);
            var target_t: *cy.Type = undefined;
            if (as_expr.target) |target| {
                target_t = try cte.eval_type2(c, true, target);
            } else {
                target_t = cstr.target_t orelse {
                    return c.reportError("Cannot tell the target type of `as`. Write it: `as[T] x`.", node);
                };
                if (target_t.kind() == .option) {
                    target_t = target_t.cast(.option).child_t;
                } else if (target_t.kind() == .result) {
                    target_t = target_t.cast(.result).child_t;
                }
            }

            const child = try c.semaExprTarget(as_expr.expr, target_t);

            // NOTE: Allow casting to the same type since casting also has the purpose of inferring a literal's type.

            // Compile-time cast.
            if (cy.types.isTypeCompat(c.compiler, child.type, target_t)) {
                return child;
            } else {
                // Casting between distinct types.
                if (child.type.eqUnderlyingType(target_t)) {
                    const child_owned = child.owned;
                    var res = try semaBitcast(c, child, target_t, node);
                    res.owned = child_owned;
                    return res;
                }

                // Pointer cast.
                if (target_t.isPointer()) {
                    if (child.type.isPointer()) {
                        // From another pointer.
                        return semaBitcast(c, child, target_t, node);
                    }
                    if (child.type.isRefPointer()) {
                        // From ref.
                        return semaBitcast(c, child, target_t, node);
                    }
                    if (child.type.kind() == .borrow) {
                        // From borrow.
                        return semaBitcast(c, child, target_t, node);
                    }
                    if (child.type.kind() == .int) {
                        if (child.type.size() == target_t.size()) {
                            // From reinterpreted address.
                            // i64 -> Ptr[T], 64bit
                            // i32 -> Ptr[T], 32bit
                            return sema_bitcast_nocheck(c, child, target_t, node);
                        }
                        if (child.type.size() > target_t.size()) {
                            const sym = try c.getResolvedSymOrFail(&target_t.sym().head, "@init", node);
                            const init_sym = try sema_call.requireFuncSym(c, sym, node);
                            return c.semaCallFuncSym1(init_sym, as_expr.expr, child, node);
                        }
                    }
                    if (child.type.kind() == .raw) {
                        if (child.type.size() == target_t.size()) {
                            // From reinterpreted address.
                            // r64 -> Ptr[T], 64bit
                            // r32 -> Ptr[T], 32bit
                            return sema_bitcast_nocheck(c, child, target_t, node);
                        }
                        if (child.type.size() > target_t.size()) {
                            const sym = try c.getResolvedSymOrFail(&target_t.sym().head, "@init", node);
                            const init_sym = try sema_call.requireFuncSym(c, sym, node);
                            return c.semaCallFuncSym1(init_sym, as_expr.expr, child, node);
                        }
                    }

                    if (child.type.kind() == .option) {
                        const option = child.type.cast(.option);
                        if (option.zero_union and option.child_t.isPointer()) {
                            // ?Ptr[S] -> Ptr[T]
                            return semaBitcast(c, child, target_t, node);
                        }
                    }
                }

                if (target_t.kind() == .borrow) {
                    if (child.type.isPointer()) {
                        // Ptr[T] -> &S
                        return semaBitcast(c, child, target_t, node);
                    }
                }

                // Ref cast.
                if (target_t.isRefPointer()) {
                    if (child.type.isPointer()) {
                        var res = try semaBitcast(c, child, target_t, node);
                        // Mark owned to avoid incrementing the ref count on the receiving end.
                        res.owned = true;
                        return res;
                    }
                }

                if (target_t.kind() == .func_ptr) {
                    const target_func_ptr = target_t.cast(.func_ptr);
                    if (target_func_ptr.sig.extern_ and child.type.kind() == .func_ptr and child.type.cast(.func_ptr).sig.extern_) {
                        // @extern fn() -> @extern fn()
                        return semaBitcast(c, child, target_t, node);
                    }
                }

                // Cast to int.
                if (target_t.kind() == .int) {
                    const cast_int_t = target_t.cast(.int);
                    if (cast_int_t.bits == 64) {
                        // Ptr[T] -> i64
                        if (child.type.kind() == .pointer) {
                            if (!child.type.cast(.pointer).ref) {
                                if (target_t.size() > child.type.size()) {
                                    return sema_lit.semaZext(c, target_t, @intCast(child.type.size() * 8), child, node);
                                }
                                return semaBitcast(c, child, target_t, node);
                            }
                        }
                        if (child.type.kind() == .func_ptr) {
                            return semaBitcast(c, child, target_t, node);
                        }
                        if (child.type.kind() == .enum_t) {
                            return semaBitcast(c, child, target_t, node);
                        }
                        // The id of a `symbol` or an `error`, which does not convert by itself (`sema_lit.semaFitTarget`).
                        if (cy.types.isNameType(child.type) and child.type.cast(.raw).bits == 64) {
                            return semaBitcast(c, child, target_t, node);
                        }
                    }

                    if (child.type.kind() == .int) {
                        // Int[] -> Int[]
                        const sym = try c.getResolvedSymOrFail(&target_t.sym().head, "@init", node);
                        const init_sym = try sema_call.requireFuncSym(c, sym, node);
                        return c.semaCallFuncSym1(init_sym, as_expr.expr, child, node);
                    }

                    if (child.type.kind() == .float) {
                        // f32/f64 -> Int[]
                        const sym = try c.getResolvedSymOrFail(&target_t.sym().head, "@init", node);
                        const init_sym = try sema_call.requireFuncSym(c, sym, node);
                        return c.semaCallFuncSym1(init_sym, as_expr.expr, child, node);
                    }

                    // Cast to 8-bit int.
                    if (cast_int_t.bits == 8) {
                        if (child.type.id() == bt.Bool) {
                            return semaBitcast(c, child, target_t, node);
                        }
                    }

                    // // Narrow cast integer.
                    // if (child.type.kind() == .int) {
                    //     const child_int = child.type.cast(.int);
                    //     if (cast_int_t.bits < child_int.bits) {
                    //         const loc = try c.ir.newExpr(.trunc, target_t, node, .{
                    //             .expr = child.ir, .from_bits = @intCast(child_int.bits), .to_bits = @intCast(cast_int_t.bits),
                    //         });
                    //         return ExprResult.init(loc, target_t);
                    //     }
                    // }
                }

                // Cast to raw.
                if (target_t.kind() == .raw) {
                    const target_raw_t = target_t.cast(.raw);
                    if (target_raw_t.bits == 64) {
                        if (child.type.isPointer()) {
                            if (target_t.size() > child.type.size()) {
                                return sema_lit.semaZext(c, target_t, @intCast(child.type.size() * 8), child, node);
                            }
                            return semaBitcast(c, child, target_t, node);
                        }
                        if (child.type.kind() == .func_ptr) {
                            return semaBitcast(c, child, target_t, node);
                        }
                        if (child.type.kind() == .enum_t) {
                            return semaBitcast(c, child, target_t, node);
                        }
                    }

                    if (child.type.kind() == .int) {
                        const int_t = child.type.cast(.int);
                        // Int[] -> Raw[]
                        if (target_raw_t.bits == int_t.bits) {
                            return semaBitcast(c, child, target_t, node);
                        }
                        if (target_raw_t.bits > int_t.bits) {
                            return sema_lit.semaZext(c, target_t, int_t.bits, child, node);
                        }
                        const sym = try c.getResolvedSymOrFail(&target_t.sym().head, "@init", node);
                        const init_sym = try sema_call.requireFuncSym(c, sym, node);
                        return c.semaCallFuncSym1(init_sym, as_expr.expr, child, node);
                    }
                }

                // Cast to float.
                if (target_t.kind() == .float) {
                    if (child.type.kind() == .int) {
                        // Int[]/UInt[] -> f64
                        const sym = try c.getResolvedSymOrFail(&target_t.sym().head, "@init", node);
                        const init_sym = try sema_call.requireFuncSym(c, sym, node);
                        return c.semaCallFuncSym1(init_sym, as_expr.expr, child, node);
                    }

                    if (child.type.kind() == .float) {
                        // f64/f32 -> f64
                        const sym = try c.getResolvedSymOrFail(&target_t.sym().head, "@init", node);
                        const init_sym = try sema_call.requireFuncSym(c, sym, node);
                        return c.semaCallFuncSym1(init_sym, as_expr.expr, child, node);
                    }
                }

                if (target_t.kind() == .struct_t) {
                    if (target_t.isInstanceOf(c.sema.ptr_span_tmpl)) {
                        if (child.type.kind() == .struct_t) {
                            if (child.type.isInstanceOf(c.sema.span_tmpl)) {
                                if (target_t.sym().instance.?.params[0].asPtr(*cy.Type).id() == child.type.sym().instance.?.params[0].asPtr(*cy.Type).id()) {
                                    // [&]T -> PtrSlice[T]
                                    const eff_child = try sema_move.semaOwn(c, child, node);
                                    return semaBitcast(c, eff_child, target_t, node);
                                }
                            }
                        }
                    } else if (target_t.isInstanceOf(c.sema.span_tmpl)) {
                        if (child.type.kind() == .struct_t) {
                            if (child.type.isInstanceOf(c.sema.ptr_span_tmpl)) {
                                if (target_t.sym().instance.?.params[0].asPtr(*cy.Type).id() == child.type.sym().instance.?.params[0].asPtr(*cy.Type).id()) {
                                    // PtrSlice[T] -> [&]T
                                    const eff_child = try sema_move.semaOwn(c, child, node);
                                    return semaBitcast(c, eff_child, target_t, node);
                                }
                            }
                        }
                    }
                }
            }

            if (child.type.kind() == .struct_t) {
                return c.reportErrorFmt("Cannot cast a struct type.", &.{}, as_expr.expr);
            }

            // if (child.type.isObject()) {
                // if (target_t.isObjectLike()) {
                //     // Cast `Object` to ref type.
                //     const loc = try c.ir.newExpr(.cast, target_t, node, .{
                //         .type = target_t, .isRtCast = true, .expr = child.ir,
                //     });
                //     return ExprResult.init(loc, target_t);
                // } else {
                //     // Cast `Object` to ref of target type followed by a dereference to unbox.
                //     const final_child = try semaManage(c, child, node);
                //     const ptr_t = try getPtrType(c, target_t);
                //     const loc = try c.ir.newExpr(.cast, ptr_t, node, .{
                //         .type = ptr_t, .isRtCast = true, .expr = final_child.ir,
                //     });
                //     var res = ExprResult.init(loc, ptr_t);
                //     res = try semaDeref(c, res, node);
                //     return res;
                // }
            // } else {
                // Check if it's a down cast (deferred to runtime).
                if (!cy.types.isTypeCompat(c.compiler, target_t, child.type)) {
                    const actTypeName = try c.sema.allocTypeName(child.type);
                    defer c.alloc.free(actTypeName);
                    const expTypeName = try c.sema.allocTypeName(target_t);
                    defer c.alloc.free(expTypeName);
                    const hint = try sema_hint.funcValueHint(c, target_t, child.type, as_expr.expr, .value);
                    return c.reportErrorFmt("Cannot cast `{}` to `{}`.{}", &.{v(actTypeName), v(expTypeName), v(hint)}, as_expr.expr);
                }
                const loc = try c.ir.newExpr(.cast, target_t, node, .{
                    .type = target_t, .isRtCast = true, .expr = child.ir,
                });
                return sema.ExprResult.init(loc, target_t);
            // }
        },
        .callExpr => {
            const call = node.cast(.callExpr);
            if (call.callee.type() == .dot_lit and cstr.return_infer_error) {
                // The argument of an overload whose parameter type has no such case or function: the call tries
                // the next one, as for `.case` without a call.
                const opt_target = cstr.target_t orelse return sema.ExprResult.initInferError(error.DotLitTarget);
                const target_t = if (opt_target.kind() == .option) opt_target.cast(.option).child_t else opt_target;
                const name = call.callee.cast(.dot_lit).as_dot_infer_name();
                if ((try c.getResolvedSym(&target_t.sym().head, name, call.callee)) == null) {
                    return sema.ExprResult.initInferError(error.DotLitTarget);
                }
            }
            const res = try c.semaCallExpr(node, cstr.target_t);
            if (res.resType == .ct_value) {
                const ct_value = res.data.ct_value;
                defer c.heap.destructValue(ct_value);
                return ct_inline.value(c, ct_value, cstr.target_t, node);
            }
            return res;
        },
        .partial_vector_type => {
            const vector_t = node.cast(.partial_vector_type);
            const sym = try cy.template.expand_template_ast(c, c.sema.partial_vector_tmpl, &.{ vector_t.child, vector_t.n }, node);
            const type_ = sym.getStaticType().?;
            _ = type_;
            return c.reportError("A compile-time type cannot be used here. Use the `MetaType` initializer.", node);
        },
        .vector_type => {
            const vector_t = node.cast(.vector_type);
            const sym = try cy.template.expand_template_ast(c, c.sema.vector_tmpl, &.{ vector_t.child, vector_t.n }, node);
            const type_ = sym.getStaticType().?;
            _ = type_;
            return c.reportError("A compile-time type cannot be used here. Use the `MetaType` initializer.", node);
        },
        .slice_type => { 
            const slice_type = node.cast(.slice_type);
            const sym = try cy.template.expand_template_ast(c, c.sema.slice_tmpl, &.{slice_type.child}, node);
            const type_ = sym.getStaticType().?;
            _ = type_;
            return c.reportError("A compile-time type cannot be used here. Use the `MetaType` initializer.", node);
        },
        .option_type => { 
            const sym = try cy.template.expand_template_ast(c, c.sema.option_tmpl, &.{node.cast(.option_type).child}, node);
            const type_ = sym.getStaticType().?;
            _ = type_;
            return c.reportError("A compile-time type cannot be used here. Use the `MetaType` initializer.", node);
        },
        .fn_type => {
            const func_type = node.cast(.fn_type);
            const sig = try sema_type.resolveFuncType(c, func_type);
            const type_ = try sema.getFuncPtrType(c, sig);
            _ = type_;
            return c.reportError("A compile-time type cannot be used here. Use the `MetaType` initializer.", node);
        },
        .fnsym_type => {
            // `fnsym(...)` is parsed in an expression too (N-27). There it names a compile-time type, not a value.
            return c.reportError("A compile-time type cannot be used here. Use the `MetaType` initializer.", node);
        },
        .accessExpr => {
            return sema_access.semaAccessExpr(c, node.cast(.accessExpr), false, cstr.target_t);
        },
        .unwrap_choice => {
            const unwrap = node.cast(.unwrap_choice);
            var choice = try c.semaExpr(unwrap.left, .{});
            if (choice.type.kind() == .choice) {
                choice = try sema_move.semaEnsureAddressable(c, choice, unwrap.left);

                const choice_t = choice.type.cast(.choice);
                const name = unwrap.right.as_name();
                const case = choice_t.getCase(name) orelse {
                    return c.reportErrorFmt("The choice has no case `{}`.", &.{v(name)}, unwrap.right);
                };

                const choice_ptr_t = try sema.getPtrType(c, choice.type);
                const addr = try semaAddressOf(c, choice, choice_ptr_t, node);
                const ptr_t = try sema.getPtrType(c, case.payload_t);
                const loc = try c.ir.newExpr(.unwrap_addr, ptr_t, node, .{
                    .choice = addr.ir,
                    .tag = @intCast(case.val),
                });
                var ptr = sema.ExprResult.init(loc, ptr_t);
                ptr.addressable = choice.addressable;
                ptr.data.value.parent_local = choice.recParentLocal();
                return semaDeref(c, ptr, node);
            }
            if (choice.type.kind() == .pointer) {
                const pointer = choice.type.cast(.pointer);
                if (pointer.child_t.kind() == .choice) {
                    choice = try sema_move.semaManage(c, choice, unwrap.left);
                    const choice_t = pointer.child_t.cast(.choice);
                    const name = unwrap.right.as_name();
                    const case = choice_t.getCase(name) orelse {
                        return c.reportErrorFmt("The choice has no case `{}`.", &.{v(name)}, unwrap.right);
                    };
                    const ptr_t = try sema.getPtrType(c, case.payload_t);

                    const loc = try c.ir.newExpr(.unwrap_addr, ptr_t, node, .{
                        .choice = choice.ir,
                        .tag = @intCast(case.val),
                    });
                    var ptr = sema.ExprResult.init2(loc);
                    ptr.addressable = choice.addressable;
                    ptr.data.value.parent_local = choice.recParentLocal();
                    return semaDeref(c, ptr, node);
                }
            }
            return c.reportErrorFmt("Expected a choice type, found `{}`.", &.{v(choice.type.name())}, unwrap.left);
        },
        .unwrap => {
            const unwrap = node.cast(.unwrap);
            const opt = try c.sema_expr_cstr_template(unwrap.opt, c.sema.option_tmpl);
            return semaUnwrapOption(c, opt, unwrap.opt, node);
        },
        .opt_chain => {
            return semaOptChain(c, node.cast(.opt_chain), node);
        },
        .opt_chain_ref => {
            const frame = c.opt_chains.items[c.opt_chains.items.len - 1];
            var opt = try semaLocal(c, frame.id, node);
            if (frame.is_ptr) {
                // The option is read in place: the payload belongs to the local it was read from.
                opt = try semaDeref(c, opt, node);
                opt.data.value.parent_local = frame.owner;
            } else {
                // A new option: the payload moves out of the hidden local, like `make().?`.
                opt.owned = true;
            }
            return semaUnwrapOption(c, opt, node, node);
        },
        .unwrap_res => {
            const unwrap_res = node.cast(.unwrap_res);
            var res_expr = if (unwrap_res.outer_res)
                try semaLocal(c, c.else_stmt_results.items[c.else_stmt_results.items.len - 1], unwrap_res.res)
            else
                try c.sema_expr_cstr_template(unwrap_res.res, c.sema.result_tmpl);
            const owned = res_expr.owned;
            // A borrow payload of a new result (`f(&a)!`) borrows from the owner of the result, not from the temp that
            // holds it for the statement.
            const borrow_owner = if (res_expr.type.info.borrow_only) sema_borrow.borrowOwner(c, res_expr) else null;
            res_expr = try sema_move.semaEnsureAddressable(c, res_expr, unwrap_res.res);

            const borrow_t = try sema.getBorrowType(c, res_expr.type);
            const res_addr = try semaAddressOf(c, res_expr, borrow_t, unwrap_res.res);
            const res_local = try sema_local.declareHiddenLocal(c, "_res_addr", borrow_t, res_addr, node);
            const res = try semaLocal(c, res_local.id, node);
            if (res_expr.type.info.borrow_only) {
                // The payload is read through this local: what it borrows is found from here (`sema_alias.tempCallUnder`).
                try c.alias_temp_src.append(c.alloc, .{ .local = res.ir, .orig = res_addr.ir });
            }
            const cond = try c.semaIsError(res, node);

            // Push error branch.
            _ = try sema_local.pushBlock(c, node);
            {
                const err = try sema_access.semaUnwrapResultErrorNoCheck(c, res, node);
                try sema_stmt.semaPropagateError(c, err, node);
            }
            const block = try sema_local.popBlock2(c, false);
            _ = try c.ir.pushStmt(.if_block, node, .{
                .cond_expr = cond.ir,
                .body_head = block.first,
            });

            var unwrap = try sema_access.semaUnwrapResultNoCheck(c, res, node);
            unwrap.data.value_field.parent_local = res_expr.recParentLocal();
            if (owned) {
                // Move from Result container if initially owned.
                const owner = unwrap.data.value_field.parent_local.?;
                c.varStack.items[owner].type = .dead;
                unwrap.owned = true;
                // The payload is a new value, not a place: a borrow (`==`, `for`) must give it a temp to release.
                unwrap.addressable = false;
                if (res_expr.type.info.borrow_only) {
                    var payload = sema.ExprResult.initOwned(unwrap.ir);
                    payload.data.value.parent_local = borrow_owner;
                    return payload;
                }
            }
            return unwrap;
        },
        .unwrap_res_or => {
            const unwrap = node.cast(.unwrap_res_or);

            const created_start = c.alias_created.items.len;
            const vals_start = c.alias_branch_vals.items.len;
            const pending_start = c.alias_pending.items.len;
            var res = try c.sema_expr_cstr_template(unwrap.res, c.sema.result_tmpl);
            const sibling_start = cy.sema_alias.siblingStart(c, created_start, pending_start);
            const owned = res.owned;
            // A borrow payload lives as long as the owner of the result or of the default, whichever goes first.
            var owner = try sema_borrow.joinBranchOwner(c, null, res);
            res = try sema_move.semaEnsureAddressable(c, res, unwrap.res);

            const payload_t = res.type.cast(.result).child_t;
            // `x !else none` gives `?T`: the payload is wrapped.
            const opt_t = try noneDefaultOption(c, payload_t, unwrap.default);
            const dst_local = try sema_local.declareHiddenLocal(c, "_temp", opt_t orelse payload_t, null, node);
            // The local has no value until a branch sets it. A default that returns (`f() !else g()!`) must not release
            // it.
            c.varStack.items[dst_local.id].type = .dead;
            const cond = try c.semaIsError(res, node);
            // The field of a `_branch` local is 1 for the payload, then 2 once the default ran (`sema_alias.BranchCond`).
            const res_t = opt_t orelse payload_t;
            var tag = cy.sema_alias.beginBranchTag(c, 2, res_t);
            // The borrows of the result side are the value only when it has no error. Those that the result side kept in
            // a local (`f(&&b) !else ..`) stay whatever ran (`siblingStart`).
            cy.sema_alias.markUntaggedBetween(c, created_start, sibling_start);
            try cy.sema_alias.endBranchTag(c, &tag, 1, res_t, sibling_start, vals_start, node);

            const outer = try sema_local.pushBlock(c, node);
            {
                // Push error branch.
                _ = try sema_local.pushBlock(c, node);
                {
                    const def_created = c.alias_created.items.len;
                    const def_vals = c.alias_branch_vals.items.len;
                    var sibling = try cy.sema_alias.saveSiblingLater(c, sibling_start);
                    defer cy.sema_alias.restoreSiblingLater(c, &sibling);
                    try checkElseDefaultPrec(c, "!else", unwrap.default, payload_t);
                    var else_body = try c.semaExprCstr(unwrap.default, opt_t orelse payload_t);
                    owner = try sema_borrow.joinBranchBodyOwner(c, owner, else_body, c.block().varStart, unwrap.default);
                    // A local default (`f() !else data`) is copied, as for `?else`, or both own it.
                    else_body = try sema_move.semaOwn(c, else_body, unwrap.default);
                    _ = try c.ir.pushStmt(.set_local, unwrap.default, .{
                        .id = @intCast(dst_local.ir_id),
                        .right = else_body.ir,
                    });
                    try cy.sema_alias.endBranchTag(c, &tag, 2, res_t, def_created, def_vals, unwrap.default);
                    try sema_stmt.semaBreakTo(c, outer, unwrap.default);
                }
                const stmts = try sema_local.popBlock2(c, false);
                _ = try c.ir.pushStmt(.if_block, node, .{
                    .cond_expr = cond.ir,
                    .body_head = stmts.first,
                });

                // Else result branch.
                var unwrap_res = try sema_stmt.semaMoveOrCopyResultPayload(c, res, owned, node);
                if (opt_t) |t| unwrap_res = try sema_init.semaWrapSome(c, t.cast(.option), unwrap_res, unwrap.res);
                _ = try c.ir.pushStmt(.set_local, unwrap.res, .{
                    .id = @intCast(dst_local.ir_id),
                    .right = unwrap_res.ir,
                });
            }
            const stmts = try sema_local.popBlock(c);
            _ = try c.ir.pushStmt(.block, node, .{
                .bodyHead = stmts.first,
            });

            const ret = try takeHiddenResult(c, dst_local.id, node);
            try cy.sema_alias.noteBranchResult(c, created_start, vals_start, ret);
            var unwrap_ret = sema.ExprResult.initOwned(ret);
            unwrap_ret.data.value.parent_local = owner;
            return unwrap_ret;
        },
        .unwrap_res_or_block => {
            const unwrap = node.cast(.unwrap_res_or_block);
            const created_start = c.alias_created.items.len;
            const vals_start = c.alias_branch_vals.items.len;
            const res = try c.sema_expr_cstr_template(unwrap.res, c.sema.result_tmpl);
            const ret = try semaUnwrapResElse(c, res, unwrap.res, unwrap.capture, unwrap.else_stmts, .must_not_end, node);
            try cy.sema_alias.noteBranchResult(c, created_start, vals_start, ret.ir);
            return ret;
        },
        .unwrap_or => {
            const unwrap = node.cast(.unwrap_or);

            const created_start = c.alias_created.items.len;
            const vals_start = c.alias_branch_vals.items.len;
            const pending_start = c.alias_pending.items.len;
            var opt = try semaElseOption(c, unwrap.opt, unwrap.default);
            const sibling_start = cy.sema_alias.siblingStart(c, created_start, pending_start);
            // A borrow payload lives as long as the owner of the option or of the default, whichever goes first.
            var owner = try sema_borrow.joinBranchOwner(c, null, opt);
            opt = try sema_stmt.semaElseOptionOwner(c, opt, unwrap.opt);

            const payload_t = opt.type.cast(.option).child_t;
            const res_local = try sema_local.declareHiddenLocal(c, "_temp", payload_t, null, node);

            // NOTE: Prevent else block from releasing a uninited local.
            c.varStack.items[res_local.id].type = .dead;
            // The field of a `_branch` local is 1 for the payload, then 2 once the default ran (`sema_alias.BranchCond`).
            var tag = cy.sema_alias.beginBranchTag(c, 2, payload_t);
            // The borrows of the option side are the value only when it has a payload. Those that the option side kept in
            // a local stay whatever ran (`siblingStart`).
            cy.sema_alias.markUntaggedBetween(c, created_start, sibling_start);
            try cy.sema_alias.endBranchTag(c, &tag, 1, payload_t, sibling_start, vals_start, node);

            const outer = try sema_local.pushBlock(c, node);
            {
                try sema_stmt.semaUnwrapOrStmt(c, opt, res_local.ir_id, outer, unwrap.opt);

                // Else.
                const def_created = c.alias_created.items.len;
                const def_vals = c.alias_branch_vals.items.len;
                var sibling = try cy.sema_alias.saveSiblingLater(c, sibling_start);
                defer cy.sema_alias.restoreSiblingLater(c, &sibling);
                try checkElseDefaultPrec(c, "?else", unwrap.default, payload_t);
                var else_body = try c.semaExprCstr(unwrap.default, payload_t);
                owner = try sema_borrow.joinBranchBodyOwner(c, owner, else_body, c.semaBlocks.items[outer].varStart, unwrap.default);
                else_body = try sema_move.semaOwn(c, else_body, unwrap.default);
                _ = try c.ir.pushStmt(.set_local, unwrap.default, .{
                    .id = @intCast(res_local.ir_id),
                    .right = else_body.ir,
                });
                try cy.sema_alias.endBranchTag(c, &tag, 2, payload_t, def_created, def_vals, unwrap.default);
            }
            const block = try sema_local.popBlock(c);
            _ = try c.ir.pushStmt(.block, node, .{
                .bodyHead = block.first,
            });

            c.varStack.items[res_local.id].type = .local;
            const expr = try takeHiddenResult(c, res_local.id, node);
            try cy.sema_alias.noteBranchResult(c, created_start, vals_start, expr);
            var unwrap_ret = sema.ExprResult.initOwned(expr);
            unwrap_ret.data.value.parent_local = owner;
            return unwrap_ret;
        },
        .unwrap_or_block => {
            const unwrap = node.cast(.unwrap_or_block);

            const created_start = c.alias_created.items.len;
            const vals_start = c.alias_branch_vals.items.len;
            var opt = try semaElseOption(c, unwrap.opt, null);
            const owner = try sema_borrow.joinBranchOwner(c, null, opt);
            opt = try sema_stmt.semaElseOptionOwner(c, opt, unwrap.opt);

            const payload_t = opt.type.cast(.option).child_t;
            const res_local = try sema_local.declareHiddenLocal(c, "_unwrap_res", payload_t, null, node);

            // NOTE: Prevent else block from releasing a uninited local.
            c.varStack.items[res_local.id].type = .dead;

            const outer = try sema_local.pushBlock(c, node);
            {
                try sema_stmt.semaUnwrapOrStmt(c, opt, res_local.ir_id, outer, unwrap.opt);

                // Else. The block leaves the statement, so its calls do not come after any borrow that the statement
                // keeps.
                var sibling = try cy.sema_alias.saveSiblingLater(c, c.alias_stmt_created);
                defer cy.sema_alias.restoreSiblingLater(c, &sibling);
                try sema_stmt.semaStmts(c, unwrap.else_stmts);
                if (c.block().endReachable) {
                    return sema_stmt.reportElseBlockEnd(c, .option, node);
                }
            }
            const block = try sema_local.popBlock(c);
            _ = try c.ir.pushStmt(.block, node, .{
                .bodyHead = block.first,
            });

            const res = try takeHiddenResult(c, res_local.id, node);
            try cy.sema_alias.noteBranchResult(c, created_start, vals_start, res);
            var unwrap_ret = sema.ExprResult.initOwned(res);
            unwrap_ret.data.value.parent_local = owner;
            return unwrap_ret;
        },
        .expand_lit => {
            const expand_lit = node.cast(.expand_lit);
            const val = try cte.eval(c, expand_lit.child);
            defer c.heap.destructValue(val);
            return ct_inline.value(c, val, cstr.target_t, expand_lit.child);
        },
        .range => {
            const range = node.cast(.range);
            if (isRangeIndex(c, node)) return semaRangeIndex(c, range, node);
            // `a..`, `..b` and `..` are only slice bounds.
            const end = range.end orelse {
                return c.reportError("Expected an end for the range. Only the range of a slice index can leave it out.", node);
            };
            const start = range.start orelse {
                return c.reportError("Expected a start for the range. Only the range of a slice index can leave it out.", node);
            };

            if (!range.inc) {
                return c.reportError("A decreasing range is only allowed in a `for` loop.", node);
            }

            var b: sema_init.InitBuilder = .{ .c = c };
            try b.begin(c.sema.range_t, 2, node);

            // The start is evaluated before a statement that the end adds (`seqFlush`).
            var start_res = try c.semaExprCstr(start, c.sema.i64_t);
            const seq_start = c.seq_pending.items.len;
            errdefer sema_move.seqPop(c, seq_start);
            try sema_move.seqPushValue(c, &start_res, &.{end}, start);
            // `Range` is `[start, end)`, so `a..=b` holds `b + 1`.
            const end_res = if (range.end_inclusive)
                try sema_access.semaRangeEndPlusOne(c, end)
            else
                try c.semaExprCstr(end, c.sema.i64_t);
            try sema_move.seqSettle(c, seq_start);
            sema_move.seqPop(c, seq_start);
            try b.pushArg(start_res, start);
            try b.pushArg(end_res, end);

            const loc = b.end();
            return sema.ExprResult.init(loc, c.sema.range_t);
        },
        .binExpr => {
            const bin_expr = node.cast(.binExpr);
            return try c.semaBinExpr(cstr, bin_expr.left, bin_expr.op, bin_expr.right, node);
        },
        .unary_expr => {
            return try c.semaUnExpr(node.cast(.unary_expr), cstr);
        },
        .borrow => {
            return try c.semaBorrowOrType(node, cstr);
        },
        .ex_borrow => {
            return try sema_ex_borrow_or_type(c, node, cstr);
        },
        .ref => {
            return try c.semaRefOrType(node, cstr);
        },
        .ptr => {
            return try c.semaPtrOrType(node, cstr);
        },
        .deref => {
            const deref = node.cast(.deref);

            var left = try c.semaExpr(deref.left, .{});
            left = try sema_move.semaManage(c, left, deref.left);

            var child_t: *cy.Type = undefined;
            if (left.type.kind() == .pointer) {
                child_t = left.type.cast(.pointer).child_t;
            } else if (left.type.kind() == .borrow) {
                child_t = left.type.cast(.borrow).child_t;
            } else if (left.type.kind() == .ex_borrow) {
                child_t = left.type.cast(.ex_borrow).child_t;
            } else {
                const name = try c.sema.allocTypeName(left.type);
                defer c.alloc.free(name);
                return c.reportErrorFmt("Expected a reference type, found `{}`.", &.{v(name)}, node);
            }
            return semaDeref(c, left, node);
        },
        .init_lit => {
            if (cstr.target_t) |target_t| {
                const init_lit = node.cast(.init_lit);

                if (!cstr.reqTypeCstr and !cstr.fit_target) {
                    // The target is only a hint: the left operand of `{0} ** 3` gets `[3]int`, `?[3]int` or `![3]int`.
                    // A hint does not fix the length, and the literal is a vector of its own elements. A target that
                    // the value must fit (a declared type, an element of a vector) keeps its length, and a wrong count
                    // is an error.
                    if (hintVectorType(target_t)) |vec_t| {
                        if (vec_t.n != init_lit.args.len) {
                            const lit_t = try sema.getVectorType(c, vec_t.elem_t, @intCast(init_lit.args.len));
                            return sema_init.semaInitLitTarget(c, init_lit, lit_t, cstr.return_infer_error, cstr.assign_to_local);
                        }
                    }
                }

                if (target_t.kind() == .option) {
                    const option = target_t.cast(.option);
                    const payload = try sema_init.semaInitLitTarget(c, init_lit, option.child_t, cstr.return_infer_error, cstr.assign_to_local);
                    if (payload.resType == .infer_error) {
                        // Only with `return_infer_error`: there is no payload to wrap.
                        return payload;
                    }
                    const tag = try c.semaConst(1, c.sema.i64_t, node);
                    var wrapped = try sema_init.semaInit2(c, target_t, tag, payload, node);
                    if (payload.resType == .value and payload.data.value.has_aux_local and wrapped.resType == .value) {
                        // `var o ?[&]int = {1, 2}` keeps the vector of the literal like `[&]int` does.
                        wrapped.data.value.has_aux_local = true;
                    }
                    return wrapped;
                } else {
                    return sema_init.semaInitLitTarget(c, init_lit, target_t, cstr.return_infer_error, cstr.assign_to_local);
                }
            }

            const init_lit = node.cast(.init_lit);
            if (!init_lit.array_like) {
                return c.reportError("Expected a target type for a key value initializer, such as `Map[str, int]{a: 1}`.", node);
            }
            if (init_lit.args.len == 0) {
                return c.reportError("Expected a target type or at least one element.", node);
            }
            return sema_init.semaInferSliceLit(c, init_lit);
        },
        .stringt => {
            const template = node.cast(.stringt);
            return semaStringTemplate(c, template);
        },
        .stringt_multi => {
            const template = node.cast(.stringt_multi);
            return semaStringTemplate(c, template);
        },
        .group => {
            const child = node.cast(.group).child;
            return c.semaExpr(child, cstr);
        },
        .lambda_expr => {
            const lambda = node.cast(.lambda_expr);

            var mismatch = false;
            const opt_sig = try inferLambdaSig(c, lambda.sig_t, lambda.params, cstr, &mismatch, node);
            if (mismatch) {
                return sema.ExprResult.initInferError(error.LambdaTarget);
            }
            if (opt_sig) |sig| {
                const mark = sema_local.LambdaMark.take(c);
                const func = try c.addUserLambda(@ptrCast(c.sym), @ptrCast(lambda));
                _ = try sema_local.pushLambdaProc(c, func);
                try sema_local.setLambdaCtx(c, node, sig, sema_local.declared_form);

                // Generate function body.
                try c.resolveUserLambda(func, sig);
                try sema_local.appendFuncParamVars(c, lambda.params, sig.params());

                // As the argument of an overload, a body whose type is not the result type is a mismatch of
                // the overload and not an error: the call tries the next one (`sema_func.matchFuncSym`).
                var fits = true;
                if (cstr.return_infer_error) {
                    // For a `!` in the body that the result type cannot pass on.
                    c.proc().soft_ret_fits = &fits;
                }
                _ = try sema_stmt.semaReturnExprStmt2(c, lambda.expr, func.sig.ret, if (cstr.return_infer_error) &fits else null, lambda.expr);
                if (!fits) {
                    try sema_local.dropLambdaProc(c, mark);
                    return sema.ExprResult.initInferError(error.LambdaResult);
                }

                return sema_local.popLambdaProc(c);
            } else {
                const start = c.func_param_stack.items.len;
                defer c.func_param_stack.items.len = start;
                try sema_resolve.pushLambdaFuncParams(c, lambda.params);

                if (lambda.ret == null) {
                    // The body is checked before the signature is made, and a lambda in it moves the stack.
                    const params = try c.alloc.dupe(sema.FuncParam, c.func_param_stack.items[start..]);
                    defer c.alloc.free(params);
                    return semaLambdaInferRetBody(c, lambda, params, .plain);
                }
                const params = c.func_param_stack.items[start..];

                const func = try c.addUserLambda(@ptrCast(c.sym), @ptrCast(lambda));
                _ = try sema_local.pushLambdaProc(c, func);

                // Generate function body. The signature is set before the body: a `!` in the body returns the
                // error as the declared type.
                try sema_local.appendFuncParamVars(c, lambda.params, params);
                const func_ret_t = try sema_type.resolveReturnType(c, lambda.ret);
                const sig = try c.sema.ensureFuncSig(@ptrCast(params), func_ret_t);
                try sema_local.setLambdaCtx(c, node, sig, sema_local.declared_form);
                try c.resolveUserLambda(func, sig);
                _ = try sema_stmt.semaReturnExprStmt(c, lambda.expr, func_ret_t, lambda.expr);

                return sema_local.popLambdaProc(c);
            }
        },
        .lambda_cont => {
            const lambda = node.cast(.lambda_cont);
            const cont_expr = c.cur_cont_expr orelse {
                return c.reportError("Expected a body for the lambda.", node);
            };
            // The statements of the block clear `cur_cont_expr`. The lambda is checked again when the call tries
            // another overload.
            defer c.cur_cont_expr = cont_expr;
            return semaLambdaMulti(c, lambda, cont_expr.stmts, cstr);
        },
        .lambda_multi => {
            const lambda = node.cast(.lambda_multi);
            return semaLambdaMulti(c, lambda, lambda.stmts, cstr);
        },
        .init_expr => {
            return c.semaInitExpr(node.cast(.init_expr), cstr);
        },
        .index_expr => {
            // The overload that `spawn f(..)` chose for `f` (`sema_call.pickEntryOverload`). `f[i]` is not syntax.
            if (c.entry_pick_node == node) return sema_call.sema_func_sym(c, c.entry_pick_func.?, false, null, node);
            const index_expr = node.cast(.index_expr);
            var left = try c.semaExprSkipSym(index_expr.left, .{});
            if (left.resType == .sym) {
                if (left.data.sym.type == .template) {
                    const template = left.data.sym.cast(.template);
                    const final_sym = try cy.template.expand_template_ast(c, template, index_expr.args.slice(), node);
                    return symbol(c, final_sym, false, node);
                } else if (left.data.sym.type == .func_template) {
                    const template = left.data.sym.cast(.func_template);
                    const func_res = try cy.template.expandTemplateFuncForArgs(c, template, index_expr.args.slice(), node);
                    const typeId = try cy.sema.getFuncPtrType(c, func_res.sig);
                    try sema_call.checkCallee(c, func_res, node);
                    func_res.info.escaped = true;
                    const loc = try c.ir.newExpr(.func_ptr, typeId, node, .{ .func = func_res });
                    return sema.ExprResult.initCustom(loc, .func, typeId, .{ .func = func_res });
                } else {
                    left = try symbol(c, left.data.sym, false, node);
                }
            }
            return sema_access.semaIndexExpr(c, index_expr.left, left, cstr, node);
        },
        .switchExpr => { 
            return sema_switch.semaSwitchExpr(c, node.cast(.switchExpr), .{
                .target_t = cstr.target_t,
                .reqTypeCstr = cstr.reqTypeCstr,
                .soft_fits = if (cstr.target_t != null) cstr.soft_fits else null,
                .soft_exact = cstr.soft_exact,
            });
        },
        .fiber_expr => {
            return sema_call.semaFiberExpr(c, node);
        },
        .spawn_expr => {
            return sema_call.semaSpawnExpr(c, node);
        },
        .move_expr => {
            const child = node.cast(.move_expr).expr;
            const res = try semaExpr(c, child, .{});
            const moved = try sema_move.semaMove(c, res, child);
            const owner = c.temp_access_path.var_id;
            if (c.varStack.items[owner].type == .local and sema_move.isPersistedMainLocal(c, owner)) {
                // The moved state of a member is not carried over to the next input, which reads the whole local.
                const name = c.varStack.items[owner].name();
                return c.reportErrorFmt("Cannot move a member of the top level variable `{}` of the REPL: later inputs read `{}`. Move the whole variable with `move {}`, or do it inside a function.", &.{v(name), v(name), v(name)}, child);
            }
            return moved;
        },
        .dot => {
            return c.reportError("Expected a name after `.`, such as `.name` for a case of the target type. A struct literal takes no `.`: `{a: 1}`.", node);
        },
        else => {
            return c.reportErrorFmt("Unsupported node: {}", &.{v(node.type())}, node);
        },
    }
}

/// Expr or construct binExpr from opAssignStmt.
pub fn semaExprOrOpAssignBinExpr(c: *cy.Chunk, node: *ast.Node, cstr: sema.Cstr, opAssignBinExpr: bool) !sema.ExprResult {
    if (!opAssignBinExpr) {
        return try c.semaExpr(node, cstr);
    } else {
        const stmt = node.cast(.op_assign_stmt);
        const res = try c.semaBinExpr(cstr, stmt.left, stmt.op, stmt.right, node);
        // `x op= y` is `x = x op y`. Check the result like a plain assignment does. Without this, `^[]T += v`
        // stored the `[]T` that `+` returns into the `^[]T` local and corrupted memory.
        if (cstr.target_t) |target_t| {
            if (target_t != res.type and cstr.reqTypeCstr) {
                if (target_t.getRefLikeChild() == res.type) {
                    const name = try c.sema.allocTypeName(target_t);
                    defer c.alloc.free(name);
                    const op = try c.sema.allocTypeName(res.type);
                    defer c.alloc.free(op);
                    return c.reportErrorFmt("Expected type `{}`, found `{}`. To change the value that `{}` points to, write `{}.* {}= ...`.", &.{
                        v(name), v(op), v(c.nodeString(stmt.left)), v(c.nodeString(stmt.left)), v(stmt.op.name()),
                    }, node);
                }
            }
        }
        return checkExprCstr(c, res, cstr, node);
    }
}

pub fn semaIsError(c: *cy.Chunk, rec: sema.ExprResult, node: *ast.Node) !sema.ExprResult {
    const loc = try c.ir.newExpr(.field, c.sema.i64_t, node, .{
        .idx = 0,
        .rec = rec.ir,
    });
    const field = sema.ExprResult.init2(loc);
    return semaIsZero(c, field, node);
}

/// `opt?.body`: the value of the body as an option when `opt` is not `none`, and `none` otherwise.
/// - A body that is already an option is not wrapped again (`a?.checked_add(1)` is a `?int`).
/// - A `void` body makes a `void` statement (`f?.close()`).
/// - `opt` is evaluated once. A hidden local holds it, or its address when it is read in place.
/// - A borrow of an option (`o &?str`, `for xs |&o|`) is read in place through the borrow.
/// - The body is evaluated conditionally, so it cannot move an outer local, like the default of `?else`.
fn semaOptChain(c: *cy.Chunk, chain: *ast.OptChain, node: *ast.Node) !sema.ExprResult {
    const chain_created = c.alias_created.items.len;
    const chain_vals = c.alias_branch_vals.items.len;
    var opt = try c.semaExpr(chain.opt, .{});
    const borrows_opt = switch (opt.type.kind()) {
        .borrow, .ex_borrow => opt.type.getRefLikeChild().?.kind() == .option,
        else => false,
    };
    if (opt.type.kind() != .option and !borrows_opt) {
        const type_name = try c.sema.allocTypeName(opt.type);
        defer c.alloc.free(type_name);
        if (opt.type.kind() == .result) {
            return c.reportErrorFmt("Expected an option before `?.`, found `{}`. Unwrap a result with `!` (`f()!.x`), or give it a default with `!else`.", &.{v(type_name)}, chain.opt);
        }
        if (opt.type.id() != bt.Never) {
            return c.reportErrorFmt("Expected an option before `?.`, found `{}`. The value is never `none`, so use `.`.", &.{v(type_name)}, chain.opt);
        }
    }

    const res_local = try sema_local.declareHiddenLocal(c, "_chain", c.sema.void_t, null, node);
    // NOTE: The `none` branch sets it after the body.
    c.varStack.items[res_local.id].type = .dead;
    var res_t: *cy.Type = c.sema.void_t;
    var owner: ?sema.LocalId = null;

    const outer = try sema_local.pushBlock(c, node);
    // Locals from here on (the held option) end with the chain.
    const chain_var_start = c.varStack.items.len;
    {
        var frame: cy.chunk.OptChainFrame = undefined;
        if (borrows_opt) {
            const held = try sema_local.declareHiddenLocal(c, "_chain_ptr", opt.type, opt, chain.opt);
            frame = .{ .opt = chain.opt, .id = held.id, .is_ptr = true, .owner = opt.recParentLocal() };
        } else if (opt.owned) {
            const held = try sema_local.declareHiddenLocal(c, "_chain_opt", opt.type, opt, chain.opt);
            frame = .{ .opt = chain.opt, .id = held.id, .is_ptr = false, .owner = held.id };
        } else {
            opt = try sema_move.semaEnsureAddressable(c, opt, chain.opt);
            const ptr_t = try sema.getPtrType(c, opt.type);
            const addr = try semaAddressOf(c, opt, ptr_t, chain.opt);
            const held = try sema_local.declareHiddenLocal(c, "_chain_ptr", ptr_t, addr, chain.opt);
            frame = .{ .opt = chain.opt, .id = held.id, .is_ptr = true, .owner = opt.recParentLocal() };
        }
        var get_opt = try semaLocal(c, frame.id, chain.opt);
        if (frame.is_ptr) {
            get_opt = try semaDeref(c, get_opt, chain.opt);
        }

        // if !isNone(opt)
        var cond = try c.semaIsNone(get_opt, chain.opt);
        cond.ir = try c.ir.newExpr(.unary_op, c.sema.bool_t, chain.opt, .{
            .childT = c.sema.bool_t, .op = .lnot, .expr = cond.ir,
        });

        _ = try sema_local.pushBlock(c, node);
        {
            try c.opt_chains.append(c.alloc, frame);
            var body = body: {
                defer c.opt_chains.items.len -= 1;
                break :body try c.semaExpr(chain.body, .{});
            };
            if (body.type.id() == bt.Void) {
                try sema_local.sema_discard(c, body, chain.body);
            } else {
                if (body.type.info.borrow_only) {
                    if (sema_borrow.borrowOwner(c, body)) |body_owner| {
                        if (body_owner >= chain_var_start) {
                            return c.reportError("The result of `?.` cannot borrow from a temporary option. Keep the option in a local first (`o := f()`, then `o?.x`).", node);
                        }
                    }
                }
                owner = try sema_borrow.joinBranchOwner(c, null, body);
                body = try sema_move.semaOwn(c, body, chain.body);
                if (body.type.kind() == .option) {
                    res_t = body.type;
                } else {
                    res_t = try sema.getOptionType(c, body.type);
                    body = try sema_init.semaWrapSome(c, res_t.cast(.option), body, chain.body);
                }
                c.varStack.items[res_local.id].inner.local.declIrStart.cast(.declare_local).decl_t = res_t;
                c.varStack.items[res_local.id].decl_t = res_t;
                _ = try c.ir.pushStmt(.set_local, chain.body, .{
                    .id = @intCast(res_local.ir_id),
                    .right = body.ir,
                });
            }
            try sema_stmt.semaBreakTo(c, outer, chain.body);
        }
        const block = try sema_local.popBlock2(c, false);
        _ = try c.ir.pushStmt(.if_block, node, .{
            .cond_expr = cond.ir,
            .body_head = block.first,
        });

        if (res_t.id() != bt.Void) {
            const none = try semaNone(c, res_t, node);
            _ = try c.ir.pushStmt(.set_local, node, .{
                .id = @intCast(res_local.ir_id),
                .right = none.ir,
            });
        }
    }
    const stmts = try sema_local.popBlock(c);
    _ = try c.ir.pushStmt(.block, node, .{
        .bodyHead = stmts.first,
    });

    if (res_t.id() == bt.Void) {
        return c.semaVoid(node);
    }
    c.varStack.items[res_local.id].type = .local;
    const res = try takeHiddenResult(c, res_local.id, node);
    try cy.sema_alias.noteChainResult(c, chain_created, chain_vals, res);
    var chain_res = sema.ExprResult.initOwned(res);
    chain_res.data.value.parent_local = owner;
    return chain_res;
}

/// `opt.?` without the check: the payload of `opt`, which is not `none`.
fn semaUnwrapOption(c: *cy.Chunk, opt_: sema.ExprResult, opt_n: *ast.Node, node: *ast.Node) !sema.ExprResult {
    var opt = opt_;
    const owned = opt.owned;
    opt = try sema_move.semaEnsureAddressable(c, opt, opt_n);
    const payload_t = opt.type.cast(.option).child_t;

    if (opt.type.cast(.option).zero_union) {
        const expr = try c.ir.newExpr(.unwrap_nz, payload_t, node, .{
            .option = opt.ir,
        });
        var res = sema.ExprResult.init2(expr);
        res.addressable = opt.addressable;
        // A borrow of a place behind the payload (`&h.next.?.xs[0]`) borrows the option's owner, like the other
        // branch.
        res.data.value.parent_local = opt.recParentLocal();
        return res;
    } else {
        const opt_ptr_t = try sema.getPtrType(c, opt.type);
        const addr = try semaAddressOf(c, opt, opt_ptr_t, node);

        const ptr_t = try sema.getPtrType(c, payload_t);
        const loc = try c.ir.newExpr(.unwrap_addr, ptr_t, node, .{
            .choice = addr.ir,
            .tag = 1,
        });
        var ptr = sema.ExprResult.init2(loc);
        ptr.addressable = opt.addressable;
        ptr.data.value.parent_local = opt.recParentLocal();

        var res = try semaDeref(c, ptr, node);
        if (owned) {
            // Consume from option container.
            const owner = res.data.value.parent_local.?;
            c.varStack.items[owner].type = .dead;
            res.owned = true;
            // The payload is a new value, not a place: a borrow (`==`, `for`) must give it a temp to release.
            res.addressable = false;
        }
        return res;
    }
}

pub fn semaIsNone(c: *cy.Chunk, rec: sema.ExprResult, node: *ast.Node) !sema.ExprResult {
    if (rec.type.kind() == .option) {
        if (rec.type.cast(.option).zero_union) {
            return semaIsZero(c, rec, node);
        } else {
            const loc = try c.ir.newExpr(.field, c.sema.i64_t, node, .{
                .idx = 0,
                .rec = rec.ir,
            });
            const field = sema.ExprResult.init(loc, c.sema.i64_t);
            return semaIsZero(c, field, node);
        }
    }
    if (rec.type.getRefLikeChild()) |child| {
        if (child.kind() == .option) {
            if (child.cast(.option).zero_union) {
                const ptr_cast = try c.ir.newExpr(.bitcast, c.sema.ptr_int_t, node, .{
                    .expr = rec.ir,
                });
                const loc = try c.ir.newExpr(.deref, c.sema.rsize_t, node, .{
                    .expr = ptr_cast,
                });
                const rec_deref = sema.ExprResult.init(loc, child);
                return semaIsZero(c, rec_deref, node);
            } else {
                const loc = try c.ir.newExpr(.field, c.sema.i64_t, node, .{
                    .idx = 0,
                    .rec = rec.ir,
                });
                const field = sema.ExprResult.init(loc, c.sema.i64_t);
                return semaIsZero(c, field, node);
            }
        }
    }
    return c.reportError("Expected an `Option` type.", node);
}

pub fn semaIsZero(c: *cy.Chunk, child: sema.ExprResult, node: *ast.Node) !sema.ExprResult {
    const irIdx = try c.ir.newExpr(.is_zero, c.sema.bool_t, node, .{ .child = child.ir });
    return sema.ExprResult.init(irIdx, c.sema.bool_t);
}

pub fn semaNone(c: *cy.Chunk, prefer_t: *cy.Type, node: *ast.Node) !sema.ExprResult {
    if (prefer_t.kind() == .option) {
        const option_t = prefer_t.cast(.option);
        if (option_t.zero_union) {
            var res = try c.semaConst(0, prefer_t, node);
            res.owned = true;
            return res;
        } else {
            // Generate IR to wrap value into optional.
            var b: sema_init.InitBuilder = .{ .c = c };
            try b.begin(prefer_t, 2, node);
            const tag = try c.semaConst(0, c.sema.i64_t, node);
            try b.pushArg(tag, node);
            const payload = try c.semaVoid(node);
            try b.pushArg2(payload, c.sema.void_t, node);
            const loc = b.end();

            return sema.ExprResult.initOwned(loc);
        }
    } else if (prefer_t.kind() == .result) {
        const result_t = prefer_t.cast(.result);
        if (result_t.child_t.kind() == .option) {
            const option = try semaNone(c, result_t.child_t, node);
            return sema_init.semaInitChoice(c, prefer_t, 1, 1, option, node);
        }
    } else if (prefer_t.kind() == .pointer) {
        const pointer = prefer_t.cast(.pointer);
        if (!pointer.ref) {
            return sema_lit.semaConst(c, 0, prefer_t, node);
        }
    } else if (prefer_t.kind() == .func_ptr) {
        const func_ptr = prefer_t.cast(.func_ptr);
        if (func_ptr.sig.extern_) {
            // @extern fn()
            return sema_lit.semaConst(c, 0, prefer_t, node);
        }
    }
    return c.reportErrorFmt("`none` needs a `?T` type here, found `{}`.", &.{v(prefer_t.name())}, node);
}

pub fn semaRefOrType(c: *cy.Chunk, node: *ast.Node, cstr: sema.Cstr) !sema.ExprResult {
    const ref = node.cast(.ref);
    var child_cstr = sema.Cstr{};
    if (cstr.target_t) |target_t| {
        if (target_t.isRefPointer()) {
            child_cstr.target_t = target_t.cast(.pointer).child_t;
        }
    }
    const child = try c.semaExprSkipSym(ref.child, child_cstr);
    if (child.resType == .sym) {
        return c.reportError("A compile-time type cannot be used here. Expand it with `#{expr}`, or use it in a compile-time context.", node);
    }
    if (child.resType == .func) {
        return c.reportError("A function symbol cannot be lifted. Assign it to a variable first.", ref.child);
    }
    return sema_move.semaLift(c, child, node);
}

pub fn sema_ex_borrow_or_type(c: *cy.Chunk, node: *ast.Node, cstr: sema.Cstr) !sema.ExprResult {
    const borrow = node.cast(.ex_borrow);
    var child_cstr = sema.Cstr{};
    if (cstr.target_t) |target_t| {
        if (target_t.kind() == .ex_borrow) {
            child_cstr.target_t = target_t.cast(.ex_borrow).child_t;
        }
    }

    // var extended_temp: LocalId = undefined;
    // if (cstr.assign_to_local) {
    //     // Reserve local ahead of any temps in case the borrow extends the rvalue's lifetime.
    //     extended_temp = try reserveLocalName(c, "_temp", c.sema.void_t, true, true, borrow.child);
    //     c.varStack.items[extended_temp].type = .dead;
    // }

    child_cstr.use_as_borrow = true;
    child_cstr.fit_target = true;
    var child = try c.semaExprSkipSym(borrow.child, child_cstr);
    if ((child.resType == .sym and child.data.sym.type == .func) or child.resType == .func) {
        // A function name is already a value (N-29).
        const name = c.nodeString(borrow.child);
        return c.reportErrorFmt("Cannot exclusively borrow the function `{}`. A function is already a value: `f := {}`.", &.{v(name), v(name)}, borrow.child);
    }
    if (child.resType == .sym) {
        if (!cstr.allow_ct_sym) {
            return c.reportError("Expected a value, found a compile-time symbol.", borrow.child);
        } 
        const borrow_t = try sema.getBorrowType(c, child.data.sym.getStaticType().?);
        return sema.ExprResult.initCustom(undefined, .sym, c.sema.type_t, .{ .sym = &borrow_t.sym().head });
    }

    try sema_borrow.checkExBorrowConst(c, child, borrow.child);
    if (cstr.assign_to_local and !child.addressable) {
        // try semaInitLocal(c, extended_temp, child, borrow.child);
        // child = try semaLocal(c, extended_temp, node);
        // var res = try sema_ex_borrow(c, child, node);
        // res.data.value.has_aux_local = true;
        // return res;
        return c.reportError("Cannot exclusively borrow a temporary value.", borrow.child);
    } else {
        const res = try sema_borrow.sema_ex_borrow(c, child, node);
        try cy.sema_alias.noteBorrowExpr(c, res);
        return res;
    }
}

pub fn semaBorrowOrType(c: *cy.Chunk, node: *ast.Node, cstr: sema.Cstr) !sema.ExprResult {
    const borrow = node.cast(.borrow);
    var child_cstr = sema.Cstr{};
    if (cstr.target_t) |target_t| {
        if (target_t.kind() == .borrow) {
            child_cstr.target_t = target_t.cast(.borrow).child_t;
        }
    }

    // var extended_temp: LocalId = undefined;
    // if (cstr.assign_to_local) {
    //     // Reserve local ahead of any temps in case the borrow extends the rvalue's lifetime.
    //     extended_temp = try reserveLocalName(c, "_temp", c.sema.void_t, true, true, borrow.child);
    //     c.varStack.items[extended_temp].type = .dead;
    // }

    child_cstr.use_as_borrow = true;
    child_cstr.fit_target = true;
    const child = try c.semaExprSkipSym(borrow.child, child_cstr);
    if ((child.resType == .sym and child.data.sym.type == .func) or child.resType == .func) {
        // A function name is already a value, and a borrow of a function has no place to point to (N-29).
        const name = c.nodeString(borrow.child);
        return c.reportErrorFmt("Cannot borrow the function `{}`. A function is already a value: `f := {}`.", &.{v(name), v(name)}, borrow.child);
    }
    if (child.resType == .sym) {
        if (!cstr.allow_ct_sym) {
            return c.reportError("Expected a value, found a compile-time symbol.", borrow.child);
        } 
        const borrow_t = try sema.getBorrowType(c, child.data.sym.getStaticType().?);
        return sema.ExprResult.initCustom(undefined, .sym, c.sema.type_t, .{ .sym = &borrow_t.sym().head });
    }

    if (cstr.assign_to_local and !child.addressable) {
        // try semaInitLocal(c, extended_temp, child, borrow.child);
        // child = try semaLocal(c, extended_temp, node);
        // var res = try semaBorrow(c, child, node);
        // res.data.value.has_aux_local = true;
        // return res;
        return c.reportError("Cannot borrow a temporary value.", borrow.child);
    } else {
        // The source writes this borrow (`&n`). It is not the borrow of a copy that a call makes itself (`apply(g)` of
        // a `&OpaqueFunc` parameter).
        try sema_move.checkSharedCaptureBorrow(c, child, node);
        const res = try sema_borrow.semaBorrow(c, child, node);
        try cy.sema_alias.noteBorrowExpr(c, res);
        return res;
    }
}

pub fn semaInitLocal(c: *cy.Chunk, id: sema.LocalId, init: sema.ExprResult, node: *ast.Node) !void {
    const local = &c.varStack.items[id];
    const loc = try c.ir.pushStmt(.declare_local, node, .{
        .name_ptr = local.namePtr,
        .name_len = @as(u16, @intCast(local.nameLen)),
        .decl_t = init.type,
        .id = local.inner.local.id,
        .init = init.ir,
    });
    local.inner.local.declIrStart = loc;
    local.decl_t = init.type;
    local.type = .local;
    if (c.compiler.record_refs) cy.refs.recordLocalType(c, local);
}

/// The name at the root of the place that `*x` takes the address of (`Chunk.ptr_of_root`): `x` of `x`, `x.a`, `x[i]`,
/// `(x)` and `meta.access(x, f)`. Not a name inside an index or an argument.
fn ptrOfRoot(node: *ast.Node) ?*ast.Node {
    return switch (node.type()) {
        .ident => node,
        .group => ptrOfRoot(node.cast(.group).child),
        .accessExpr => ptrOfRoot(node.cast(.accessExpr).left),
        .index_expr => ptrOfRoot(node.cast(.index_expr).left),
        .callExpr => {
            const call = node.cast(.callExpr);
            if (call.callee.type() != .accessExpr or call.args.len == 0) return null;
            const right = call.callee.cast(.accessExpr).right;
            if (right.type() != .ident or !std.mem.eql(u8, right.cast(.ident).name.slice(), "access")) return null;
            return ptrOfRoot(call.args.ptr[0]);
        },
        else => null,
    };
}

pub fn semaPtrOrType(c: *cy.Chunk, node: *ast.Node, cstr: sema.Cstr) !sema.ExprResult {
    _ = cstr;
    const ptr = node.cast(.ptr);
    const saved_root = c.ptr_of_root;
    c.ptr_of_root = ptrOfRoot(ptr.child);
    var child = c.semaExprSkipSym(ptr.child, .{}) catch |err| {
        c.ptr_of_root = saved_root;
        return err;
    };
    c.ptr_of_root = saved_root;
    if (child.resType == .sym) {
        return c.reportErrorFmt("This is not supported.", &.{}, ptr.child);
    }
    if (child.resType == .func) {
        return c.reportError("Cannot take the address of a function symbol. Assign it to a variable first.", ptr.child);
    }
    // if (!child.addressable) {
    //     return c.reportErrorFmt("Cannot take the address of a temporary value.", &.{}, node.child);
    // }
    try sema_move.checkSharedCaptureBorrow(c, child, node);
    child = try sema_move.semaEnsureAddressable(c, child, node);

    const ptr_t = try sema.getPtrType(c, child.type);
    const loc = try c.ir.newExpr(.address_of, ptr_t, node, .{
        .expr = child.ir,
    });
    return sema.ExprResult.init2(loc);
}

pub fn semaUnExpr(c: *cy.Chunk, unary: *ast.Unary, expr: sema.Cstr) !sema.ExprResult {
    const node = @as(*ast.Node, @ptrCast(unary));
    switch (unary.op) {
        .minus => {
            var child: sema.ExprResult = undefined;
            // `return -x` in a function that returns `?T` or `!T` negates a `T` and wraps it after.
            const neg_target_t = unaryOperandTarget(expr.target_t);
            if (unary.child.type() == .decLit) {
                const literal = unary.child.cast(.decLit).value.slice();
                if (neg_target_t) |target_t| {
                    if (target_t == c.sema.f64_t) {
                        const val = try std.fmt.parseFloat(f64, literal);
                        return c.semaConst(@bitCast(-val), c.sema.f64_t, node);
                    } else if (target_t == c.sema.f32_t) {
                        const val = try std.fmt.parseFloat(f32, literal);
                        return c.semaConst32(@bitCast(-val), c.sema.f32_t, node);
                    } else if (target_t == c.sema.i32_t) {
                        var val: u64 = try std.fmt.parseInt(u64, literal, 10);
                        const abs_min = 1 << 31;
                        if (val > abs_min) {
                            return c.reportError("The number literal is out of range.", @ptrCast(unary.child));
                        }
                        if (val > 0) {
                            val = (abs_min - val) | abs_min;
                        }
                        return c.semaConst32(@truncate(val), c.sema.i32_t, node);
                    } else if (target_t == c.sema.i16_t) {
                        var val: u64 = try std.fmt.parseInt(u64, literal, 10);
                        const abs_min = 1 << 15;
                        if (val > abs_min) {
                            return c.reportError("The number literal is out of range.", @ptrCast(unary.child));
                        }
                        if (val > 0) {
                            val = (abs_min - val) | abs_min;
                        }
                        return c.semaConst16(@truncate(val), c.sema.i16_t, node);
                    } else if (target_t == c.sema.i8_t) {
                        var val: u64 = try std.fmt.parseInt(u64, literal, 10);
                        const abs_min = 1 << 7;
                        if (val > abs_min) {
                            return c.reportError("The number literal is out of range.", @ptrCast(unary.child));
                        }
                        if (val > 0) {
                            val = (abs_min - val) | abs_min;
                        }
                        return c.semaConst8(@truncate(val), c.sema.i8_t, node);
                    }
                }
                var val: i64 = @bitCast(try sema_lit.semaParseInt(c, u64, literal, 10, @ptrCast(unary.child)));
                if (val != std.math.minInt(i64)) {
                    if (val < 0) {
                        return c.reportError("The integer literal does not fit the target type.", @ptrCast(unary.child));
                    } else {
                        val = -val;
                    }
                }
                return c.semaConst(@bitCast(val), c.sema.i64_t, node);
            } else {
                // In the exact pass of an overloaded call (`return_infer_error` without `fit_target`), the operand is
                // not fit to the parameter either: `h(-x)` with an `int` `x` is not an exact match for `fn h(a float)`
                // (N-282). Elsewhere the target fits the operand (`var i int = -x32 * 1000000000` widens `x32`).
                const fit = expr.fit_target or !expr.return_infer_error;
                child = try c.semaExpr(unary.child, .{
                    .target_t = neg_target_t,
                    .reqTypeCstr = false,
                    .fit_target = fit,
                    // `- -x` keeps the exact pass for the inner `-`.
                    .return_infer_error = !fit and isUnaryMinus(unary.child),
                });
                if (!fit and child.type.kind() == .raw) {
                    // A `byte` has no `-`: it is negated as the number of the target, as without the exact pass.
                    if (neg_target_t) |target_t| {
                        if (try sema_lit.semaFitTarget(c, child, target_t, unary.child)) |fitted| child = fitted;
                    }
                }
            }

            try checkNeverOperand(c, child.type, "-", unary.child);
            if (fieldOpOf(child.type, .minus)) |struct_t| {
                // `-a` of a newtype that takes `-` from its field: `T{-a.0}`.
                const field_t = struct_t.fields()[0].type;
                child = (try derefFieldOpOperand(c, child, struct_t, unary.child)).?;
                const f = try sema_access.semaField(c, child, unary.child, 0, field_t, node);
                const neg = switch (field_t.kind()) {
                    .float => try c.ir.newExpr(.fneg, field_t, node, .{ .expr = f.ir }),
                    .int => try c.ir.newExpr(.neg, field_t, node, .{ .expr = f.ir }),
                    else => {
                        const type_name = try c.sema.allocTypeName(field_t);
                        defer c.alloc.free(type_name);
                        return c.reportErrorFmt("`{}` has no unary `-`.", &.{v(type_name)}, node);
                    },
                };
                return semaNewtypeOf(c, struct_t, sema.ExprResult.init2(neg), node);
            }

            switch (child.type.id()) {
                bt.F32,
                bt.F64 => {
                    const op = try c.ir.newExpr(.fneg, child.type, node, .{
                        .expr = child.ir,
                    });
                    return sema.ExprResult.init2(op);
                },
                bt.I8,
                bt.I16,
                bt.I32,
                bt.I64 => {
                    const op = try c.ir.newExpr(.neg, child.type, node, .{
                        .expr = child.ir,
                    });
                    return sema.ExprResult.init2(op);
                },
                else => {},
            }

            // Look for sym under child type's module, or under the type that a borrow or a reference points to.
            try checkRefUnaryOperand(c, child.type, unary, node);
            const sym = try c.accessResolvedSymOrFail(child.type, unary.op.name(), node);
            const func_sym = try sema_call.requireFuncSym(c, sym, node);
            return c.semaCallFuncSymRec(func_sym, unary.child, child, &.{}, false, node);
        },
        .lnot => {
            // `var a ?bool = !b` negates a `bool` and wraps it after. With the `?bool` target the operand was
            // wrapped first and `not` found a `?bool`.
            const child = try c.semaExprTarget(unary.child, unaryOperandTarget(expr.target_t));
            try checkNeverOperand(c, child.type, "!", unary.child);
            switch (child.type.id()) {
                bt.Bool => {
                    const op = try c.ir.newExpr(.unary_op, c.sema.bool_t, node, .{
                        .childT = child.type,
                        .op = .lnot,
                        .expr = child.ir,
                    });
                    return sema.ExprResult.init2(op);
                },
                else => {},
            }

            // Look for sym under child type's module, or under the type that a borrow or a reference points to.
            try checkRefUnaryOperand(c, child.type, unary, node);
            const sym = (try c.accessResolvedSym(child.type, unary.op.name(), node)) orelse {
                const type_name = try c.sema.allocTypeName(child.type);
                defer c.alloc.free(type_name);
                const hint: []const u8 = switch (child.type.kind()) {
                    .option => if (child.type.cast(.option).child_t.id() == bt.Bool)
                        " For an option, compare with `none` (`x == none`), unwrap it with `if x |v|:`, or give a default in parentheses: `not (x ?else y)`."
                    else
                        " For an option, compare with `none` (`x == none`) or unwrap it with `if x |v|:`.",
                    .result => if (child.type.cast(.result).child_t.id() == bt.Bool)
                        " Unwrap the result with `!` first, or handle the error with `not (x !else y)` or `try`."
                    else
                        " Unwrap the result with `!` first, or handle the error with `!else` or `try`.",
                    else => "",
                };
                return c.reportErrorFmt("`not` takes a `bool`, found `{}`.{}", &.{v(type_name), v(hint)}, node);
            };
            const func_sym = try sema_call.requireFuncSym(c, sym, node);
            return c.semaCallFuncSymRec(func_sym, unary.child, child, &.{}, false, node);
        },
        .bitwiseNot => {
            // Only an int or raw target reaches the operand. Another target (float) would convert
            // the operand to a type that has no `~`.
            // A `?T` or `!T` target gives its `T`, so that `var a ?byte = ~1` reads the literal as a `byte`.
            var child_target: ?*cy.Type = null;
            if (unaryOperandTarget(expr.target_t)) |target_t| {
                if (target_t.kind() == .int or target_t.kind() == .raw) {
                    child_target = target_t;
                }
            }
            const child = try c.semaExprTarget(unary.child, child_target);
            try checkNeverOperand(c, child.type, "~", unary.child);

            switch (child.type.id()) {
                bt.R8,
                bt.R16,
                bt.R32,
                bt.R64,
                bt.I8,
                bt.I16,
                bt.I32,
                bt.I64 => {
                    const op = try c.ir.newExpr(.not, child.type, node, .{
                        .expr = child.ir,
                    });
                    return fold_const_int(c, sema.ExprResult.init(op, child.type));
                },
                else => {},
            }

            // Look for sym under child type's module, or under the type that a borrow or a reference points to.
            try checkRefUnaryOperand(c, child.type, unary, node);
            const sym = try c.accessResolvedSymOrFail(child.type, unary.op.name(), node);
            const func_sym = try sema_call.requireFuncSym(c, sym, node);
            return c.semaCallFuncSymRec(func_sym, unary.child, child, &.{}, false, node);
        },
        else => return c.reportErrorFmt("This unary operator is not supported: {}.", &.{v(unary.op)}, node),
    }
}

/// The target type for the operand of a unary operator. A `?T` or `!T` target gives `T`: the operator works on
/// a `T` and its result is wrapped after. Passing the target as is wraps the operand before the operator sees it.
fn isUnaryMinus(node: *ast.Node) bool {
    return switch (node.type()) {
        .group => isUnaryMinus(node.cast(.group).child),
        .unary_expr => node.cast(.unary_expr).op == .minus,
        else => false,
    };
}

pub fn unaryOperandTarget(target_opt: ?*cy.Type) ?*cy.Type {
    var target_t = target_opt orelse return null;
    while (true) {
        switch (target_t.kind()) {
            .option => target_t = target_t.cast(.option).child_t,
            .result => target_t = target_t.cast(.result).child_t,
            else => return target_t,
        }
    }
}

/// Reports `-n` or `not b` where `n` is a `&int` or `b` is a `^bool`. The operator is on the value that the operand
/// points to, so the operand must be dereferenced first, as for a binary operator (`checkRefOperand`). Without this
/// check the lookup finds the reserved `int.-`.
fn checkRefUnaryOperand(c: *cy.Chunk, child_t: *cy.Type, unary: *ast.Unary, node: *ast.Node) !void {
    if (child_t.kind() == .pointer and !child_t.isRefPointer()) return;
    const pointee_t = child_t.getRefLikeChild() orelse return;
    switch (pointee_t.kind()) {
        .int, .raw, .float => {},
        else => if (pointee_t.id() != bt.Bool) return,
    }
    const name = try c.sema.allocTypeName(child_t);
    defer c.alloc.free(name);
    const child_s = c.nodeString(unary.child);
    const op_s: []const u8 = if (unary.op == .lnot) "not" else unary.op.name();
    const sep: []const u8 = if (unary.op == .lnot) " " else "";
    return c.reportErrorFmt("Cannot use `{}` on `{}`. Dereference it first: `{}{}{}.*`.", &.{
        v(op_s), v(name), v(op_s), v(sep), v(child_s),
    }, node);
}

pub fn sema_bin_expr3(c: *cy.Chunk, left: sema.ExprResult, left_n: *ast.Node, right: sema.ExprResult, right_n: *ast.Node, op: cy.BinaryExprOp, node: *ast.Node) !sema.ExprResult {
    switch (left.type.id()) {
        bt.R8,
        bt.R16,
        bt.R32,
        bt.R64 => {
            const cond: ir.Condition = switch (op) {
                .greater => .ugt,
                .greater_equal => .uge,
                .less => .ult,
                .less_equal => .ule,
                else => {
                    @panic("unexpected");
                },
            };
            const expr = try c.ir.newExpr(.cmp, c.sema.bool_t, node, .{
                .left = left.ir,
                .right = right.ir,
                .cond = cond,
            });
            return cy.sema.ExprResult.init2(expr);
        },
        bt.F64,
        bt.F32,
        bt.I8,
        bt.I16,
        bt.I32,
        bt.I64 => {
            const cond: ir.Condition = switch (op) {
                .greater => .gt,
                .greater_equal => .ge,
                .less => .lt,
                .less_equal => .le,
                else => {
                    @panic("unexpected");
                },
            };
            const expr = try c.ir.newExpr(.cmp, c.sema.bool_t, node, .{
                .left = left.ir,
                .right = right.ir,
                .cond = cond,
            });
            return cy.sema.ExprResult.init2(expr);
        },
        else => {
            const leftTypeSym = left.type.sym();
            const sym = try c.getResolvedSymOrFail(@ptrCast(leftTypeSym), op.name(), node);
            const func_sym = try sema_call.requireFuncSym(c, sym, node);
            const args = [_]sema_func.Argument{
                sema_func.Argument.initReceiver(left_n, left),
                sema_func.Argument.initPreResolved(right_n, right),
            };
            return c.semaCallFuncSymRec2(func_sym, &args, node);
        },
    }
}

/// Folds a 64-bit integer op whose operands are all `const64` into one `const64`. The result matches the VM:
/// - `r64` add/sub/mul wrap.
/// - An `int` result that does not fit is not folded, so that the instruction panics.
/// - A shift amount of 64 or more gives 0.
fn fold_const_int(c: *cy.Chunk, res: sema.ExprResult) !sema.ExprResult {
    const expr = res.ir;
    switch (expr.type.id()) {
        bt.I64, bt.R64 => {},
        else => return res,
    }
    const val: u64 = switch (expr.code) {
        .not => b: {
            const child = expr.cast(.not).expr;
            if (child.code != .const64) return res;
            break :b ~child.cast(.const64).val;
        },
        .add, .sub, .mul, .imul, .and_op, .or_op, .xor, .lsl, .lsr => b: {
            const bin: *ir.BinOp2 = @ptrCast(@alignCast(expr));
            if (bin.left.code != .const64 or bin.right.code != .const64) return res;
            const l = bin.left.cast(.const64).val;
            const r = bin.right.cast(.const64).val;
            if (expr.type.id() == bt.I64) {
                const sl: i64 = @bitCast(l);
                const sr: i64 = @bitCast(r);
                const checked = switch (expr.code) {
                    .add => @addWithOverflow(sl, sr),
                    .sub => @subWithOverflow(sl, sr),
                    .imul => @mulWithOverflow(sl, sr),
                    else => null,
                };
                if (checked) |res_ovf| {
                    if (res_ovf[1] != 0) return res;
                    break :b @as(u64, @bitCast(res_ovf[0]));
                }
            }
            break :b switch (expr.code) {
                .add => l +% r,
                .sub => l -% r,
                .mul, .imul => l *% r,
                .and_op => l & r,
                .or_op => l | r,
                .xor => l ^ r,
                .lsl => if (r < 64) l << @intCast(r) else 0,
                .lsr => if (r < 64) l >> @intCast(r) else 0,
                else => unreachable,
            };
        },
        else => return res,
    };
    return c.semaConst(val, expr.type, expr.node);
}

fn sema_bin_expr2(c: *cy.Chunk, left: sema.ExprResult, left_n: *ast.Node, right: sema.ExprResult, right_n: *ast.Node, op: cy.BinaryExprOp, node: *ast.Node) !sema.ExprResult {
    switch (left.type.id()) {
        bt.R8,
        bt.R16,
        bt.R32,
        bt.R64 => b: {
            switch (op) {
                .plus => {
                    const expr = try c.ir.newExpr(.add, left.type, node, .{
                        .left = left.ir,
                        .right = right.ir,
                    });
                    return cy.sema.ExprResult.init2(expr);
                },
                .minus => {
                    const expr = try c.ir.newExpr(.sub, left.type, node, .{
                        .left = left.ir,
                        .right = right.ir,
                    });
                    return cy.sema.ExprResult.init2(expr);
                },
                .star => {
                    const expr = try c.ir.newExpr(.mul, left.type, node, .{
                        .left = left.ir,
                        .right = right.ir,
                    });
                    return cy.sema.ExprResult.init2(expr);
                },
                .slash => {
                    const expr = try c.ir.newExpr(.div, left.type, node, .{
                        .left = left.ir,
                        .right = right.ir,
                    });
                    return cy.sema.ExprResult.init2(expr);
                },
                .percent => {
                    const expr = try c.ir.newExpr(.mod, left.type, node, .{
                        .left = left.ir,
                        .right = right.ir,
                    });
                    return cy.sema.ExprResult.init2(expr);
                },
                .bitwiseAnd => {
                    const expr = try c.ir.newExpr(.and_op, left.type, node, .{
                        .left = left.ir,
                        .right = right.ir,
                    });
                    return cy.sema.ExprResult.init2(expr);
                },
                .bitwiseOr => {
                    const expr = try c.ir.newExpr(.or_op, left.type, node, .{
                        .left = left.ir,
                        .right = right.ir,
                    });
                    return cy.sema.ExprResult.init2(expr);
                },
                .bitwiseXor => {
                    const expr = try c.ir.newExpr(.xor, left.type, node, .{
                        .left = left.ir,
                        .right = right.ir,
                    });
                    return cy.sema.ExprResult.init2(expr);
                },
                .bitwiseLeftShift => {
                    const expr = try c.ir.newExpr(.lsl, left.type, node, .{
                        .left = left.ir,
                        .right = right.ir,
                    });
                    return cy.sema.ExprResult.init2(expr);
                },
                .bitwiseRightShift => {
                    const expr = try c.ir.newExpr(.lsr, left.type, node, .{
                        .left = left.ir,
                        .right = right.ir,
                    });
                    return cy.sema.ExprResult.init2(expr);
                },
                else => {
                    break :b;
                },
            }
        },
        bt.I8,
        bt.I16,
        bt.I32,
        bt.I64 => b: {
            const ir_code: ir.ExprCode = switch (op) {
                .plus => {
                    const expr = try c.ir.newExpr(.add, left.type, node, .{
                        .left = left.ir,
                        .right = right.ir,
                    });
                    return cy.sema.ExprResult.init2(expr);
                },
                .minus => {
                    const expr = try c.ir.newExpr(.sub, left.type, node, .{
                        .left = left.ir,
                        .right = right.ir,
                    });
                    return cy.sema.ExprResult.init2(expr);
                },
                .star => {
                    const expr = try c.ir.newExpr(.imul, left.type, node, .{
                        .left = left.ir,
                        .right = right.ir,
                    });
                    return cy.sema.ExprResult.init2(expr);
                },
                .slash => {
                    const expr = try c.ir.newExpr(.idiv, left.type, node, .{
                        .left = left.ir,
                        .right = right.ir,
                    });
                    return cy.sema.ExprResult.init2(expr);
                },
                .percent => {
                    const expr = try c.ir.newExpr(.imod, left.type, node, .{
                        .left = left.ir,
                        .right = right.ir,
                    });
                    return cy.sema.ExprResult.init2(expr);
                },
                .bitwiseAnd => {
                    const expr = try c.ir.newExpr(.and_op, left.type, node, .{
                        .left = left.ir,
                        .right = right.ir,
                    });
                    return cy.sema.ExprResult.init2(expr);
                },
                .bitwiseOr => {
                    const expr = try c.ir.newExpr(.or_op, left.type, node, .{
                        .left = left.ir,
                        .right = right.ir,
                    });
                    return cy.sema.ExprResult.init2(expr);
                },
                .bitwiseXor => {
                    const expr = try c.ir.newExpr(.xor, left.type, node, .{
                        .left = left.ir,
                        .right = right.ir,
                    });
                    return cy.sema.ExprResult.init2(expr);
                },
                .bitwiseLeftShift => {
                    const expr = try c.ir.newExpr(.lsl, left.type, node, .{
                        .left = left.ir,
                        .right = right.ir,
                    });
                    return cy.sema.ExprResult.init2(expr);
                },
                .bitwiseRightShift => {
                    const expr = try c.ir.newExpr(.lsr, left.type, node, .{
                        .left = left.ir,
                        .right = right.ir,
                    });
                    return cy.sema.ExprResult.init2(expr);
                },
                else => {
                    break :b;
                },
            };
            const expr = try c.ir.newExpr(ir_code, left.type, node, .{
                .left = left.ir,
                .right = right.ir,
            });
            return cy.sema.ExprResult.init2(expr);
        },
        bt.F32,
        bt.F64 => b: {
            switch (op) {
                .plus => {
                    const expr = try c.ir.newExpr(.fadd, left.type, node, .{
                        .left = left.ir,
                        .right = right.ir,
                    });
                    return sema.ExprResult.init2(expr);
                },
                .minus => {
                    const expr = try c.ir.newExpr(.fsub, left.type, node, .{
                        .left = left.ir,
                        .right = right.ir,
                    });
                    return sema.ExprResult.init2(expr);
                },
                .star => {
                    const expr = try c.ir.newExpr(.fmul, left.type, node, .{
                        .left = left.ir,
                        .right = right.ir,
                    });
                    return sema.ExprResult.init2(expr);
                },
                .slash => {
                    const expr = try c.ir.newExpr(.fdiv, left.type, node, .{
                        .left = left.ir,
                        .right = right.ir,
                    });
                    return sema.ExprResult.init2(expr);
                },
                .percent => {
                    const expr = try c.ir.newExpr(.fmod, left.type, node, .{
                        .left = left.ir,
                        .right = right.ir,
                    });
                    return sema.ExprResult.init2(expr);
                },
                else => {
                    break :b;
                },
            }
        },
        else => {},
    }
    const leftTypeSym = left.type.sym();
    const sym = try c.getResolvedSymOrFail(@ptrCast(leftTypeSym), op.name(), node);
    const func_sym = try sema_call.requireFuncSym(c, sym, node);
    const args = [_]sema_func.Argument{
        sema_func.Argument.initReceiver(left_n, left),
        sema_func.Argument.initPreResolved(right_n, right),
    };
    return c.semaCallFuncSymRec2(func_sym, &args, node);
}

/// Reports `n + 1` where `n` is a `^int` or `&float`. The operator is on the value that `n` points to, so `n` must be
/// dereferenced first. Without this check the lookup finds the reserved `int.+` and reports ``Cannot invoke the
/// reserved function `int.+`.``.
fn checkRefOperand(c: *cy.Chunk, left_t: *cy.Type, op: cy.BinaryExprOp, left_n: *ast.Node, node: *ast.Node) !void {
    // Raw `Ptr[T]` keeps pointer arithmetic.
    if (left_t.kind() == .pointer and !left_t.isRefPointer()) return;
    const child_t = left_t.getRefLikeChild() orelse return;
    switch (child_t.kind()) {
        .int, .raw, .float => {},
        else => return,
    }
    const name = try c.sema.allocTypeName(left_t);
    defer c.alloc.free(name);
    const left_s = c.nodeString(left_n);
    if (node.type() == .op_assign_stmt) {
        return c.reportErrorFmt("Cannot use `{}` on `{}`. To change the value that `{}` points to, write `{}.* {}= ...`.", &.{
            v(op.name()), v(name), v(left_s), v(left_s), v(op.name()),
        }, node);
    }
    return c.reportErrorFmt("Cannot use `{}` on `{}`. Dereference it first: `{}.* {} ...`.", &.{
        v(op.name()), v(name), v(left_s), v(op.name()),
    }, node);
}

pub fn semaBinExpr(c: *cy.Chunk, expr: sema.Cstr, left_n: *ast.Node, op: cy.BinaryExprOp, right_n: *ast.Node, node: *ast.Node) !sema.ExprResult {
    switch (op) {
        .and_op => {
            return semaLogicAnd(c, left_n, right_n, node);
        },
        .or_op => {
            return semaLogicOr(c, left_n, right_n, node);
        },
        .greater,
        .greater_equal,
        .less,
        .less_equal => {
            var left = try c.semaExpr(left_n, .{});
            try checkRefOperand(c, left.type, op, left_n, node);
            try checkNeverOperand(c, left.type, op.name(), left_n);
            switch (left.type.kind()) {
                .int,
                .raw,
                .float => {
                    const right = try semaComparedOperand(c, &left, left_n, right_n);
                    return sema_bin_expr3(c, left, left_n, right, right_n, op, node);
                },
                else => {},
            }
            if (fieldOpOf(left.type, op)) |struct_t| {
                return semaFieldOp(c, struct_t, left_n, left, op, right_n, node);
            }
            if (try opMethodSym(c, left.type, op, true, node)) |func_sym| {
                return semaOpMethod(c, func_sym, left_n, &left, right_n, node);
            }
            const leftTypeSym = left.type.sym();
            _ = try c.getResolvedSymOrFail(@ptrCast(leftTypeSym), op.name(), node);
            unreachable;
        },
        .bitwiseAnd,
        .bitwiseOr,
        .bitwiseXor,
        .bitwiseLeftShift,
        .bitwiseRightShift,
        .star,
        .slash,
        .percent,
        .pow,
        .plus,
        .minus => {
            const target_t = sema_lit.operandTarget(c, node, op, expr.target_t);
            switch (left_n.type()) {
                .binLit,
                .octLit,
                .hexLit,
                .decLit => {
                    // Infer type from right.
                    const right = try fitLitOperand(c, try c.semaExprHint(right_n, target_t), target_t, right_n);
                    try checkNeverOperand(c, right.type, op.name(), right_n);
                    if (!isNumberType(right.type)) {
                        // `2 * v`: the operator comes from the type of `v`, and the literal takes the type of its
                        // parameter like any call argument.
                        if (try semaFreeOp(c, op, left_n, null, right_n, right, node)) |res| return res;
                    }
                    const left = try c.semaExprCstr(left_n, right.type);
                    return fold_const_int(c, try sema_bin_expr2(c, left, left_n, right, right_n, op, node));
                },
                else => {},
            }
            const left = try fitLitOperand(c, try semaArithLeft(c, target_t, left_n), target_t, left_n);
            return semaArithOp(c, left, left_n, op, right_n, node);
        },
        .bang_equal => {
            var by_method = false;
            const res = try semaEq(c, left_n, right_n, node, &by_method);
            if (by_method) return res;
            if (res.type.id() != bt.Bool and res.type.id() != bt.Never) {
                // `!=` negates `==`. An `==` that returns another type (an element-wise mask) needs its own `!=`.
                const type_name = try c.sema.allocTypeName(res.type);
                defer c.alloc.free(type_name);
                return c.reportErrorFmt("`!=` negates `==`, which returns `{}` here, not `bool`. Declare a `!=` method for the type of the left operand.", &.{v(type_name)}, node);
            }
            const not = try c.ir.newExpr(.unary_op, c.sema.bool_t, node, .{
                .childT = c.sema.bool_t, .op = .lnot, .expr = res.ir,
            });
            return sema.ExprResult.init2(not);
        },
        .equal_equal => {
            return semaEq(c, left_n, right_n, node, null);
        },
        else => return c.reportErrorFmt("This binary operator is not supported: {}.", &.{v(op)}, node),
    }
}

/// Converts an integer operand of a number literal expression that is computed as a float (`sema_lit.operandTarget`).
/// Such an integer is the result of a bitwise operator, as in `(1 << 3) / 3`.
fn fitLitOperand(c: *cy.Chunk, res: sema.ExprResult, target_t: ?*cy.Type, node: *ast.Node) !sema.ExprResult {
    const float_t = target_t orelse return res;
    if (float_t.kind() != .float or !isNumberType(res.type)) return res;
    return (try sema_lit.semaFitTarget(c, res, float_t, node)) orelse res;
}

/// The left operand of a number operator, converted to the float type of the right one. A number literal expression is
/// analyzed again and computed as that type (`7 / 2 + f` is `f + 7 / 2`). The expression has no effects, so analyzing
/// it again is safe.
fn semaLeftToFloat(c: *cy.Chunk, left: sema.ExprResult, left_n: *ast.Node, float_t: *cy.Type) !?sema.ExprResult {
    if (sema_lit.numberLit(left_n) != null) return try c.semaExprCstr(left_n, float_t);
    return sema_lit.semaFitTarget(c, left, float_t, left_n);
}

/// Gives an integer literal expression on the left the integer type of the right operand (`2 * 8 + b` of `b byte`), as
/// on the right side (`b + 2 * 8`). `right` was analyzed without converting it to `int`.
fn fitIntLitLeft(c: *cy.Chunk, left: *sema.ExprResult, left_n: *ast.Node, right: *sema.ExprResult, right_n: *ast.Node) !void {
    if (sema_lit.isLitTarget(right.type)) {
        left.* = try c.semaExprCstr(left_n, right.type);
    } else if (!isNumberType(right.type) and right.type.id() != bt.Never) {
        if (try sema_lit.semaFitTarget(c, right.*, left.type, right_n)) |new| right.* = new;
    }
}

/// Whether `node` is an integer literal expression beside an operand that is not a literal.
fn isIntLitBeside(node: *ast.Node, other: *ast.Node) bool {
    return sema_lit.numberLit(node) == .int and sema_lit.numberLit(other) == null;
}

/// Gives a number literal expression with a float literal on the left (`0.5 * x`) the float type of the right operand,
/// as on the right side (`x * 0.5` of `x f32`). A right operand of another type converts to the type of the left. The
/// right operand was analyzed without that conversion, which would widen an `f32`.
fn fitFloatLitLeft(c: *cy.Chunk, left: *sema.ExprResult, left_n: *ast.Node, right: *sema.ExprResult, right_n: *ast.Node) !void {
    if (left.type.id() == right.type.id()) return;
    if (right.type.kind() == .float) {
        left.* = (try semaLeftToFloat(c, left.*, left_n, right.type)) orelse return;
    } else if (try sema_lit.semaFitTarget(c, right.*, left.type, right_n)) |new| {
        right.* = new;
    }
}

/// The operators of the arithmetic branch of `semaBinExpr`: bitwise, `+`, `-`, `*`, `/`, `%` and `**`.
pub fn isChainOp(op: cy.BinaryExprOp) bool {
    return switch (op) {
        .bitwiseAnd, .bitwiseOr, .bitwiseXor, .bitwiseLeftShift, .bitwiseRightShift,
        .star, .slash, .percent, .pow, .plus, .minus => true,
        else => false,
    };
}

/// Whether `semaArithLeft` analyzes `node` as one level of a chain: an arithmetic operator, with two exceptions.
/// - Its left operand is a number literal, which is analyzed after the right operand.
/// - It is a place that `semaPlaceSubst` substitutes.
fn isArithChainLevel(c: *cy.Chunk, node: *ast.Node) bool {
    if (node.type() != .binExpr) return false;
    const bin = node.cast(.binExpr);
    if (!isChainOp(bin.op)) return false;
    switch (bin.left.type()) {
        .binLit, .octLit, .hexLit, .decLit => return false,
        else => {},
    }
    for (c.place_subst.items) |e| {
        if (e.node == node) return false;
    }
    return true;
}

/// The left operand of an arithmetic operator. `a + b + c ...` nests to the left one level for each operator, and
/// a recursion over the levels would stop at `sema.max_nest`. The chain is analyzed in a loop instead, from the
/// innermost operator out, each level the way `semaExprHint` analyzes it: the same hint and the same checks.
fn semaArithLeft(c: *cy.Chunk, target_t: ?*cy.Type, left_n: *ast.Node) !sema.ExprResult {
    if (!isArithChainLevel(c, left_n)) {
        return c.semaExprHint(left_n, target_t);
    }
    var levels: std.ArrayListUnmanaged(*ast.Node) = .empty;
    defer levels.deinit(c.alloc);
    var inner = left_n;
    // In a number literal expression that is computed as a float, a bitwise operator computes integers.
    const to_float = target_t != null and target_t.?.kind() == .float;
    while (isArithChainLevel(c, inner)) {
        if (to_float and sema_lit.isBitwiseOp(inner.cast(.binExpr).op)) break;
        try levels.append(c.alloc, inner);
        inner = inner.cast(.binExpr).left;
    }
    if (!to_float and sema_lit.numberLit(inner) != null) {
        // The first levels can be a number literal expression with a float literal, which is computed as a whole
        // (`(7 / 2) / 2 * 1.0 + x`).
        var has_float = sema_lit.numberLit(inner).? == .float;
        var last_float: ?usize = null;
        var i = levels.items.len;
        while (i > 0) {
            i -= 1;
            const lit = sema_lit.numberLit(levels.items[i].cast(.binExpr).right) orelse break;
            if (lit == .float) has_float = true;
            if (has_float) last_float = i;
        }
        if (last_float) |idx| {
            inner = levels.items[idx];
            levels.items.len = idx;
        }
    }
    var res = try fitLitOperand(c, try c.semaExprHint(inner, target_t), if (to_float) target_t else null, inner);
    const cstr: sema.Cstr = .{ .target_t = target_t, .fit_target = false, .reqTypeCstr = false };
    var i = levels.items.len;
    while (i > 0) {
        i -= 1;
        const node = levels.items[i];
        const bin = node.cast(.binExpr);
        c.curNode = node;
        res = try semaArithOp(c, res, bin.left, bin.op, bin.right, node);
        res = try checkExprCstr(c, try finishExpr(c, node, res), cstr, node);
    }
    return res;
}

/// Reports an operand of type `never` (`panic('x') + 1`), which has no value for the operator (N-103).
pub fn checkNeverOperand(c: *cy.Chunk, type_: *cy.Type, op_name: []const u8, node: *ast.Node) !void {
    if (type_.id() != bt.Never) return;
    return c.reportErrorFmt("This operand of `{}` has the type `never`, which has no value. Write an expression that does not return as a statement of its own.", &.{v(op_name)}, node);
}

/// Analyzes an arithmetic operator whose left operand is already analyzed.
fn semaArithOp(c: *cy.Chunk, left_: sema.ExprResult, left_n: *ast.Node, op: cy.BinaryExprOp, right_n: *ast.Node, node: *ast.Node) !sema.ExprResult {
    var left = left_;
    try checkRefOperand(c, left.type, op, left_n, node);
    try checkNeverOperand(c, left.type, op.name(), left_n);
    if (left.type.kind() == .int or left.type.kind() == .raw) {
        const lit_left = left.type.id() == bt.I64 and isIntLitBeside(left_n, right_n);
        var right = try semaRightOperand(c, &left, left_n, right_n, .{ .target_t = left.type, .reqTypeCstr = false, .fit_target = !lit_left });
        if (lit_left) try fitIntLitLeft(c, &left, left_n, &right, right_n);
        try checkNeverOperand(c, right.type, op.name(), right_n);
        if (!isNumberType(right.type)) {
            if (try semaFreeOp(c, op, left_n, freeOpLeft(left_n, left), right_n, right, node)) |res| return res;
        }
        if (right.type.kind() == .float and isArithmeticOp(op) and isNumberType(left.type)) {
            // `int op float` is `float op int`: the integer converts, whichever side it is on.
            left = (try semaLeftToFloat(c, left, left_n, right.type)) orelse {
                return reportOperandType(c, left.type, right.type, right_n);
            };
            return sema_bin_expr2(c, left, left_n, right, right_n, op, node);
        }
        if (left.type.id() != right.type.id()) {
            // Target biggest int width.
            var left_bits: u32 = undefined;
            if (left.type.kind() == .int) {
                left_bits = left.type.cast(.int).bits;
            } else {
                left_bits = left.type.cast(.raw).bits;
            }
            var right_bits: u32 = undefined;
            if (right.type.kind() == .int) {
                right_bits = right.type.cast(.int).bits;
            } else if (right.type.kind() == .raw) {
                right_bits = right.type.cast(.raw).bits;
            } else {
                return reportOperandType(c, left.type, right.type, right_n);
            }
            if (left_bits < right_bits) {
                left = (try sema_lit.semaFitTarget(c, left, right.type, left_n)) orelse {
                    return c.reportError("Cannot widen the integer on the left.", left_n);
                };
            } else {
                right = (try sema_lit.semaFitTarget(c, right, left.type, right_n)) orelse {
                    return c.reportError("Cannot widen the integer on the right.", right_n);
                };
            }
        }
        return fold_const_int(c, try sema_bin_expr2(c, left, left_n, right, right_n, op, node));
    } else if (left.type.kind() == .float) {
        const lit_left = sema_lit.numberLit(left_n) != null;
        var right = try semaRightOperand(c, &left, left_n, right_n, .{ .target_t = left.type, .reqTypeCstr = false, .fit_target = !lit_left });
        if (lit_left) try fitFloatLitLeft(c, &left, left_n, &right, right_n);
        try checkNeverOperand(c, right.type, op.name(), right_n);
        if (!isNumberType(right.type)) {
            if (try semaFreeOp(c, op, left_n, freeOpLeft(left_n, left), right_n, right, node)) |res| return res;
        }
        if (left.type.id() != right.type.id() and right.type.id() != bt.Never) {
            // The right operand did not convert to the type of the left one. `f32 op float` widens the left
            // operand. Any other type is an error: the float instructions would read its bits as a float.
            const wider = if (right.type.kind() == .float) try sema_lit.semaFitTarget(c, left, right.type, left_n) else null;
            left = wider orelse return reportOperandType(c, left.type, right.type, right_n);
        }
        return fold_const_int(c, try sema_bin_expr2(c, left, left_n, right, right_n, op, node));
    }

    if (fieldOpOf(left.type, op)) |struct_t| {
        return semaFieldOp(c, struct_t, left_n, left, op, right_n, node);
    }
    // Look for a method of the left type, then for a free operator function of either operand type.
    if (try opMethodSym(c, left.type, op, false, node)) |func_sym| {
        return semaOpMethod(c, func_sym, left_n, &left, right_n, node);
    }
    if (isNumberLitNode(right_n)) {
        // `c * 2`: only the module of the left type can declare the operator, and the literal takes the type
        // of its parameter like any call argument.
        if (try semaFreeOp(c, op, left_n, left, right_n, null, node)) |res| return res;
    } else if (freeOpOwnerType(left.type) != null) {
        // The function can be in the module of the right type too, so its type is needed.
        const right = try semaRightOperand(c, &left, left_n, right_n, .{ .reqTypeCstr = false });
        if (try semaFreeOp(c, op, left_n, left, right_n, right, node)) |res| return res;
    }
    _ = try c.accessResolvedSymOrFail(left.type, op.name(), node);
    unreachable;
}

/// Whether `node` is a range among the indexes of `c.range_index_expr` (`0..2` of `m[0..2, j]`, `1..` of `t[1..] = v`).
fn isRangeIndex(c: *cy.Chunk, node: *ast.Node) bool {
    const index_expr = c.range_index_expr orelse return false;
    for (index_expr.args.slice()) |arg| {
        if (arg == node) return true;
    }
    return false;
}

/// A range among several indexes (`m[0..2, j]`) as a `Range` value. A missing start is `0` and a missing end is
/// `int.max`, so `m[.., j]` passes `0..int.max`. `Range.within(n)` puts the end at the length that the type knows.
fn semaRangeIndex(c: *cy.Chunk, range: *ast.Range, node: *ast.Node) !sema.ExprResult {
    if (!range.inc) {
        return c.reportError("A decreasing range cannot be an index.", node);
    }
    var b: sema_init.InitBuilder = .{ .c = c };
    try b.begin(c.sema.range_t, 2, node);
    // The start is evaluated before a statement that the end adds (`seqFlush`).
    var start_res = if (range.start) |start|
        try c.semaExprCstr(start, c.sema.i64_t)
    else
        try c.semaConst(0, c.sema.i64_t, node);
    const start_n = range.start orelse node;
    const seq_start = c.seq_pending.items.len;
    errdefer sema_move.seqPop(c, seq_start);
    try sema_move.seqPushValue(c, &start_res, if (range.end) |end| &.{end} else &.{}, start_n);
    const end_n = range.end orelse node;
    const end_res = if (range.end) |end| b: {
        // `Range` is `[start, end)`, so `a..=b` holds `b + 1`.
        if (range.end_inclusive) break :b try sema_access.semaRangeEndPlusOne(c, end);
        break :b try c.semaExprCstr(end, c.sema.i64_t);
    } else try c.semaConst(std.math.maxInt(i64), c.sema.i64_t, node);
    try sema_move.seqSettle(c, seq_start);
    sema_move.seqPop(c, seq_start);
    try b.pushArg(start_res, start_n);
    try b.pushArg(end_res, end_n);
    return sema.ExprResult.init(b.end(), c.sema.range_t);
}

/// `a == b`. Two error values or two results of error sets are compared as the wider of their types, in either
/// order (`A` and `A || B`, a set and `error`). A literal `error.X` on either side must be a name of the set of the
/// other side.
///
/// For `a != b`, `ne` is set: an `!=` method of the left type is then called instead of `==`, and `ne.*` becomes
/// `true` so the caller does not negate the result.
fn semaEq(c: *cy.Chunk, left_n: *ast.Node, right_n: *ast.Node, node: *ast.Node, ne: ?*bool) !sema.ExprResult {
    if (isErrorLitNode(left_n) and !isErrorLitNode(right_n)) {
        // The literal is a constant, so the other side is checked first and gives the literal its type.
        const right = try c.semaExpr(right_n, .{});
        if (!isErrorOrResult(right.type)) {
            if (right.type.kind() == .option) {
                // `error.X == opt`: the literal is wrapped like on the right side.
                const left = try c.semaExprCstr(left_n, right.type);
                return semaCompare(c, left_n, left, right_n, right, node);
            }
            return sema_lit.reportExpectedType(c, c.sema.error_t, right.type, right_n);
        }
        try cy.sema_err.checkCompareLit(c, right.type, left_n);
        const left = try c.semaExprCstr(left_n, right.type);
        return semaCompare(c, left_n, left, right_n, right, node);
    }
    var left = try c.semaExpr(left_n, .{});
    if (left.type.id() == bt.Never) {
        const op_name = if (ne != null) "!=" else "==";
        if (ungroup(right_n).type() == .noneLit) try checkNeverOperand(c, left.type, op_name, left_n);
        const right = try semaRightOperand(c, &left, left_n, right_n, .{});
        // `panic('a') == panic('b')` compiles: the first one ends the program.
        if (right.type.id() != bt.Never) try checkNeverOperand(c, left.type, op_name, left_n);
        return semaCompare(c, left_n, left, right_n, right, node);
    }
    // `==` borrows a place on the left after the right side is analyzed, so the right side cannot move it
    // (`p == re(move p)`).
    const held_start = c.call_arg_borrows.items.len;
    defer c.call_arg_borrows.items.len = @min(c.call_arg_borrows.items.len, held_start);
    if (left.addressable and !left.owned and left.type.isManaged()) {
        try sema_borrow.holdBorrow(c, left, null, false, left_n);
    }
    try checkNoneCompare(c, left.type, left_n, right_n);
    if (ungroup(right_n).type() == .noneLit and left.type.kind() == .option) {
        // `opt == none` reads the tag, so the payload needs no `==`: `?^Dyn[Shape]`, `?Map[K, V]`.
        left = try sema_move.semaManage(c, left, left_n);
        return semaIsNone(c, left, node);
    }
    try cy.sema_err.checkCompareLit(c, left.type, right_n);
    if (isErrorOrResult(left.type) and !isErrorLitNode(right_n)) {
        var right = try semaRightOperand(c, &left, left_n, right_n, .{ .target_t = left.type, .fit_target = false, .reqTypeCstr = false });
        if (right.type != left.type and right.type.id() != bt.Never) {
            if (try cy.sema_err.joinTypes(c, left.type, right.type, node)) |wide_t| {
                if (left.type != wide_t) left = (try cy.sema_err.fitTarget(c, left, wide_t, left_n)) orelse left;
                if (right.type != wide_t) right = (try cy.sema_err.fitTarget(c, right, wide_t, right_n)) orelse right;
            } else if (try sema_lit.semaFitTarget(c, right, left.type, right_n)) |new| {
                right = new;
            } else {
                return sema_lit.reportExpectedType(c, left.type, right.type, right_n);
            }
        }
        return semaCompare(c, left_n, left, right_n, right, node);
    }
    if (ne) |by_method| {
        if (try neMethodSym(c, left.type, node)) |func_sym| {
            by_method.* = true;
            return semaOpMethod(c, func_sym, left_n, &left, right_n, node);
        }
    }
    if (try eqMethodSym(c, left.type, node)) |func_sym| {
        return semaOpMethod(c, func_sym, left_n, &left, right_n, node);
    }
    const right = try semaComparedOperand(c, &left, left_n, right_n);
    return semaCompare(c, left_n, left, right_n, right, node);
}

/// Analyzes the `else` branch of an `if` expression that has no target type and whose first branch is an error value or
/// a result. Both branches take the wider type (`A` and `A || B`, `A!T` and `!T`), and the result local is retyped.
fn semaElseJoin(c: *cy.Chunk, else_n: *ast.Node, target_t: **cy.Type, res_local: sema.LocalId) !sema.ExprResult {
    // An `else if` takes the first branch's type as a join hint: its branches convert to it or join with it.
    // `else (if ...)` joins like `else if`.
    const inner_n = ungroup(else_n);
    var res = if (inner_n.type() == .if_expr)
        try c.semaExpr(inner_n, .{ .target_t = target_t.*, .join_hint = true })
    else
        try semaExprHint(c, else_n, target_t.*);
    if (res.type == target_t.* or res.type.id() == bt.Never) return res;
    if (try cy.sema_err.joinTypes(c, target_t.*, res.type, else_n)) |wide_t| {
        if (res.type != wide_t) res = (try cy.sema_err.fitTarget(c, res, wide_t, else_n)) orelse res;
        if (wide_t != target_t.*) {
            // The first branch has the same layout: only the type of the local changes.
            target_t.* = wide_t;
            c.varStack.items[res_local].inner.local.declIrStart.cast(.declare_local).decl_t = wide_t;
            c.varStack.items[res_local].decl_t = wide_t;
        }
        return res;
    }
    if (try sema_lit.semaFitTarget(c, res, target_t.*, else_n)) |new| return new;
    return sema_lit.reportExpectedType(c, target_t.*, res.type, else_n);
}

/// Analyzes the first branch of an `if` expression under a join hint (`Cstr.join_hint`). The type of the result is:
/// - the type of the hint, when the branch has that type or converts to it
/// - the wider type, when the branch is an error value or a result that joins with the hint
/// - the branch's own type otherwise
fn semaJoinBranch(c: *cy.Chunk, node: *ast.Node, hint_t: *cy.Type) !sema.ExprResult {
    const inner_n = ungroup(node);
    var res = if (inner_n.type() == .if_expr)
        try c.semaExpr(inner_n, .{ .target_t = hint_t, .join_hint = true })
    else
        try semaExprHint(c, node, hint_t);
    if (res.type == hint_t or res.type.id() == bt.Never) return res;
    if (try cy.sema_err.joinTypes(c, hint_t, res.type, node)) |wide_t| {
        if (res.type != wide_t) res = (try cy.sema_err.fitTarget(c, res, wide_t, node)) orelse res;
        return res;
    }
    if (try sema_lit.semaFitTarget(c, res, hint_t, node)) |new| return new;
    return res;
}

fn isErrorOrResult(type_: *cy.Type) bool {
    return cy.types.isErrorValueType(type_) or type_.kind() == .result;
}

fn isErrorLitNode(node_: *ast.Node) bool {
    return ungroup(node_).type() == .error_lit;
}

fn ungroup(node_: *ast.Node) *ast.Node {
    var node = node_;
    while (node.type() == .group) node = node.cast(.group).child;
    return node;
}

/// The newtype that takes `op` from its field (`with Ops[...]`), when `left_t` is such a newtype or a borrow of one
/// (`&Meters`). The operator then works like an operator method that the newtype declares.
fn fieldOpOf(left_t: *cy.Type, op: cy.BinaryExprOp) ?*cy.types.Struct {
    const t = switch (left_t.kind()) {
        .borrow => left_t.cast(.borrow).child_t,
        .ex_borrow => left_t.cast(.ex_borrow).child_t,
        else => left_t,
    };
    if (t.kind() != .struct_t) return null;
    const struct_t = t.cast(.struct_t);
    if (!struct_t.takesOp(op)) return null;
    return struct_t;
}

/// The value of a newtype operand of `with Ops`, which can be a borrow (`&Meters`). The field is a number, so the value
/// is copied out of the borrow.
fn derefFieldOpOperand(c: *cy.Chunk, val: sema.ExprResult, struct_t: *cy.types.Struct, node: *ast.Node) !?sema.ExprResult {
    if (val.type == &struct_t.base) return val;
    switch (val.type.kind()) {
        .borrow => if (val.type.cast(.borrow).child_t == &struct_t.base) return try semaDeref(c, val, node),
        .ex_borrow => if (val.type.cast(.ex_borrow).child_t == &struct_t.base) return try semaDeref(c, val, node),
        else => {},
    }
    return null;
}

/// `a op b` of a newtype that takes `op` from its field: `T{a.0 op b.0}`, or `a.0 op b.0` for a comparison. The right
/// operand is of the newtype or a borrow of it, so another newtype or a bare number is an error. The count of a shift
/// is of the field type.
fn semaFieldOp(c: *cy.Chunk, struct_t: *cy.types.Struct, left_n: *ast.Node, left_: sema.ExprResult, op: cy.BinaryExprOp,
    right_n: *ast.Node, node: *ast.Node) !sema.ExprResult {
    const field_t = struct_t.fields()[0].type;
    const left = (try derefFieldOpOperand(c, left_, struct_t, left_n)).?;
    var left_f = try sema_access.semaField(c, left, left_n, 0, field_t, node);
    // The left operand is evaluated before the right one (`semaRightOperand`).
    const seq_start = c.seq_pending.items.len;
    defer sema_move.seqPop(c, seq_start);
    try sema_move.seqPushValue(c, &left_f, &.{right_n}, left_n);
    const right_f = switch (op) {
        .bitwiseLeftShift, .bitwiseRightShift => try c.semaExprCstr(right_n, field_t),
        else => b: {
            var fits = true;
            var right = try semaExprCstrSoft(c, right_n, &struct_t.base, &fits);
            if (!fits) {
                right = try derefFieldOpOperand(c, right, struct_t, right_n) orelse {
                    if (right.type.id() == bt.Void) {
                        // A literal that cannot be made for the newtype: report it as the literal would.
                        _ = try c.semaExprCstr(right_n, &struct_t.base);
                    }
                    return sema_lit.reportExpectedType(c, &struct_t.base, right.type, right_n);
                };
            }
            break :b try sema_access.semaField(c, right, right_n, 0, field_t, node);
        },
    };
    try sema_move.seqSettle(c, seq_start);
    switch (op) {
        .less, .less_equal, .greater, .greater_equal => {
            return sema_bin_expr3(c, left_f, left_n, right_f, right_n, op, node);
        },
        else => {
            const res = try sema_bin_expr2(c, left_f, left_n, right_f, right_n, op, node);
            return semaNewtypeOf(c, struct_t, res, node);
        },
    }
}

/// The newtype `struct_t` holding `val`.
fn semaNewtypeOf(c: *cy.Chunk, struct_t: *cy.types.Struct, val: sema.ExprResult, node: *ast.Node) !sema.ExprResult {
    const args = try c.ir.allocArray(*ir.Expr, 1);
    args[0] = val.ir;
    const init = try c.ir.newExpr(.init, &struct_t.base, node, .{ .nargs = 1, .args = args.ptr });
    return sema.ExprResult.initOwned(init);
}

/// The operator method `op` of `left_t`. A comparison of a borrow (`&R`, `&&R`) finds a method of the borrowed type
/// only when the method takes `self` by borrow (`` fn (&R) `<`(o &R) ``): a method that takes `self` by value would
/// need a copy of the borrowed value.
fn opMethodSym(c: *cy.Chunk, left_t: *cy.Type, op: cy.BinaryExprOp, compare: bool, node: *ast.Node) !?*cy.sym.FuncSym {
    const sym = (try c.accessResolvedSym(left_t, op.name(), node)) orelse return null;
    const borrowed = left_t.kind() == .borrow or left_t.kind() == .ex_borrow;
    if (!compare or !borrowed) return try sema_call.requireFuncSym(c, sym, node);
    if (sym.type != .func) return null;
    var func: ?*cy.Func = sym.cast(.func).first;
    while (func) |f| : (func = f.next) {
        const params = f.sig.params();
        if (params.len != 2) continue;
        switch (params[0].get_type().kind()) {
            .borrow, .ex_borrow => return sym.cast(.func),
            else => {},
        }
    }
    return null;
}

/// The `==` method of the type of the left operand (`` fn (&Slice[]) `==`(o &Self) ``), also used by `!=`. A type
/// without one compares by `@eq`, field by field.
fn eqMethodSym(c: *cy.Chunk, left_t: *cy.Type, node: *ast.Node) !?*cy.sym.FuncSym {
    switch (left_t.kind()) {
        .int, .raw, .float, .pointer, .enum_t, .option, .result, .choice => return null,
        else => {},
    }
    return opMethodSym(c, left_t, .equal_equal, true, node);
}

/// The `!=` method of `left_t`. A type declares it when its `==` returns something other than `bool`.
fn neMethodSym(c: *cy.Chunk, left_t: *cy.Type, node: *ast.Node) !?*cy.sym.FuncSym {
    switch (left_t.kind()) {
        .int, .raw, .float, .pointer, .enum_t, .option, .result, .choice => return null,
        else => {},
    }
    return opMethodSym(c, left_t, .bang_equal, true, node);
}

/// Whether an overload of the operator method `sym` takes the right operand by borrow (`` fn (&R) `<`(o &R) ``).
fn takesRightByBorrow(sym: *cy.sym.FuncSym) bool {
    if (!sym.isResolved()) return false;
    var func: ?*cy.Func = sym.first;
    while (func) |f| : (func = f.next) {
        const params = f.sig.params();
        if (params.len == 2 and params[1].get_type().kind() == .borrow) return true;
    }
    return false;
}

/// `a op b` with the operator method `sym` of the type of `a`. When the method takes the right operand by borrow, `b`
/// is borrowed like the receiver, so `a < b` works for a type that cannot be copied.
fn semaOpMethod(c: *cy.Chunk, sym: *cy.sym.FuncSym, left_n: *ast.Node, left: *sema.ExprResult, right_n: *ast.Node,
    node: *ast.Node) !sema.ExprResult {
    if (takesRightByBorrow(sym)) {
        // The left type is a hint for a literal on the right (`xs == {1, 2}`, `m == {a: 1}`). An overload can take
        // another type, so it is not required.
        const left_t = switch (left.type.kind()) {
            .borrow => left.type.cast(.borrow).child_t,
            .ex_borrow => left.type.cast(.ex_borrow).child_t,
            else => left.type,
        };
        const right = try semaRightOperand(c, left, left_n, right_n, .{ .target_t = left_t, .reqTypeCstr = false, .fit_target = true });
        try checkNeverOperand(c, right.type, sym.head.name(), right_n);
        return sema_call.semaCallFuncSymRec2(c, sym, &.{
            Argument.initReceiver(left_n, left.*), Argument.initReceiver(right_n, right),
        }, node);
    }
    try sema_move.seqHoldOperatorLeft(c, left, right_n, left_n);
    return c.semaCallFuncSymRec(sym, left_n, left.*, &.{ right_n }, false, node);
}

/// The type whose declaring module can hold a free operator function for `type_`: borrows look at their child.
/// Number types have no such module: their operators are built in.
fn freeOpOwnerType(type_: *cy.Type) ?*cy.Type {
    const t = switch (type_.kind()) {
        .borrow => type_.cast(.borrow).child_t,
        .ex_borrow => type_.cast(.ex_borrow).child_t,
        else => type_,
    };
    if (isNumberType(t) or t.id() == bt.Never) return null;
    return t;
}

/// The free operator function `op` declared in the module that declares `type_`.
fn freeOpSym(c: *cy.Chunk, op: cy.BinaryExprOp, type_: *cy.Type) ?*cy.sym.FuncSym {
    const owner_t = freeOpOwnerType(type_) orelse return null;
    const mod_chunk = owner_t.sym().head.getRootChunk();
    if (mod_chunk == c.compiler.builtins_chunk) return null;
    const sym = mod_chunk.sym.getMod().getSym(op.name()) orelse return null;
    if (sym.type != .func) return null;
    return sym.cast(.func);
}

/// The left operand for `semaFreeOp`. It is null for a number literal such as `-2` or `2.5`: the literal takes the type
/// of the parameter, like `2` does, and not the `int` or `float` that it was analyzed as.
fn freeOpLeft(left_n: *ast.Node, left: sema.ExprResult) ?sema.ExprResult {
    return if (isNumberLitNode(left_n)) null else left;
}

/// Whether `node` is a number literal expression (`-2`, `7 / 2`). The type of such an expression comes from where it
/// goes.
fn isNumberLitNode(node: *ast.Node) bool {
    return sema_lit.numberLit(node) != null;
}

/// Whether one of the overloads of `sym` takes a second parameter of the type of `right_t` (or a borrow of it).
fn takesRight(sym: *cy.sym.FuncSym, right_t: *cy.Type) bool {
    if (!sym.isResolved()) return false;
    const want = freeOpOwnerType(right_t) orelse right_t;
    var func: ?*cy.Func = sym.first;
    while (func) |f| : (func = f.next) {
        const params = f.sig.params();
        if (params.len != 2) continue;
        const param_t = freeOpOwnerType(params[1].get_type()) orelse params[1].get_type();
        if (param_t.id() == want.id()) return true;
    }
    return false;
}

/// `a op b` with a free operator function `` fn `op`(a A, b B) `` from the module that declares the type of `a` or
/// of `b`. Null when neither module declares `op`. When both do, the module of the left type is used if one of its
/// overloads takes the right type, and the module of the right type otherwise.
/// A null `left` or `right` is a number literal, analyzed as an argument of the chosen function.
fn semaFreeOp(c: *cy.Chunk, op: cy.BinaryExprOp, left_n: *ast.Node, left: ?sema.ExprResult, right_n: *ast.Node,
    right: ?sema.ExprResult, node: *ast.Node) !?sema.ExprResult {
    const left_sym = if (left) |l| freeOpSym(c, op, l.type) else null;
    var right_sym = if (right) |r| freeOpSym(c, op, r.type) else null;
    if (right_sym == left_sym) right_sym = null;
    const func_sym = blk: {
        if (left_sym) |sym| {
            if (right_sym == null or takesRight(sym, right.?.type)) break :blk sym;
        }
        break :blk right_sym orelse return null;
    };
    const left_arg = if (left) |l| Argument.initReceiver(left_n, l) else Argument.init(left_n);
    const right_arg = if (right) |r| Argument.initReceiver(right_n, r) else Argument.init(right_n);
    return try sema_call.semaCallFuncSymRec2(c, func_sym, &.{ left_arg, right_arg }, node);
}

/// Reports `x == none` where `x` cannot hold `none`. `semaNone` would only say that it expected `?T`.
fn checkNoneCompare(c: *cy.Chunk, left_t: *cy.Type, left_n: *ast.Node, right_n: *ast.Node) !void {
    if (right_n.type() != .noneLit) return;
    if (noneFits(left_t)) return;
    if (left_t.id() == bt.Never) return;
    const type_name = try c.sema.allocTypeName(left_t);
    defer c.alloc.free(type_name);
    const left_src = c.nodeString(left_n);
    const short = left_src.len <= 40 and std.mem.indexOfScalar(u8, left_src, '\n') == null;
    var example: []const u8 = "";
    if (left_t.id() == bt.Str and short) {
        example = std.fmt.bufPrint(&sema_hint.suggest_buf, ", for example `{s}.len() == 0`", .{left_src}) catch "";
    }
    if (short) {
        return c.reportErrorFmt("`{}` is `{}`, which is never `none`. Compare with a value of the same type{}.", &.{v(left_src), v(type_name), v(example)}, right_n);
    }
    return c.reportErrorFmt("This value is `{}`, which is never `none`. Compare with a value of the same type{}.", &.{v(type_name), v(example)}, right_n);
}

/// Whether `semaNone` can make a `none` value of the type `type_`.
fn noneFits(type_: *cy.Type) bool {
    return switch (type_.kind()) {
        .option => true,
        .result => type_.cast(.result).child_t.kind() == .option,
        .pointer => !type_.cast(.pointer).ref,
        .func_ptr => type_.cast(.func_ptr).sig.extern_,
        else => false,
    };
}

pub fn isArithmeticOp(op: cy.BinaryExprOp) bool {
    return switch (op) {
        .plus, .minus, .star, .slash, .percent, .pow => true,
        else => false,
    };
}

/// An integer, a raw integer or a float. `symbol` and `error` are raw types too, but they are names, not numbers:
/// they do not convert to the type of the other operand.
fn isNumberType(type_: *cy.Type) bool {
    return switch (type_.kind()) {
        .int, .float => true,
        .raw => !type_.cast(.raw).distinct,
        else => false,
    };
}

fn reportOperandType(c: *cy.Chunk, exp_t: *cy.Type, act_t: *cy.Type, node: *ast.Node) anyerror {
    const exp_name = try c.sema.allocTypeName(exp_t);
    defer c.alloc.free(exp_name);
    const act_name = try c.sema.allocTypeName(act_t);
    defer c.alloc.free(act_name);
    return c.reportErrorFmt("Expected `{}`, found `{}`.", &.{v(exp_name), v(act_name)}, node);
}

/// The right operand of a comparison. It is analyzed with the type of `left` as its target, so it converts to
/// that type when an implicit cast allows it. When both operands are numbers and the right one does not convert,
/// `left` converts to the type of the right one instead: `i < f`, `i == f` and `f32 < float` compare the same
/// values as `f > i`, `f == i` and `float > f32`. Any other mismatch is the type error of the right operand.
fn semaComparedOperand(c: *cy.Chunk, left: *sema.ExprResult, left_n: *ast.Node, right_n: *ast.Node) !sema.ExprResult {
    const numeric = isNumberType(left.type);
    const lit_left = left.type.kind() == .float and sema_lit.numberLit(left_n) != null;
    const int_lit_left = left.type.id() == bt.I64 and isIntLitBeside(left_n, right_n);
    var right = try semaRightOperand(c, left, left_n, right_n, .{ .target_t = left.type, .reqTypeCstr = !numeric, .fit_target = !lit_left and !int_lit_left });
    if (lit_left) try fitFloatLitLeft(c, left, left_n, &right, right_n);
    if (int_lit_left) try fitIntLitLeft(c, left, left_n, &right, right_n);
    if (!numeric or left.type.id() == right.type.id() or right.type.id() == bt.Never) {
        return right;
    }
    // A signed integer does not convert to a raw one here: the cast is a zero extension, which turns a negative
    // value into a large one, and `-1 < r` would be false.
    const signed_to_raw = left.type.kind() == .int and right.type.kind() == .raw;
    if (isNumberType(right.type) and !signed_to_raw) {
        const new_left = if (right.type.kind() == .float)
            try semaLeftToFloat(c, left.*, left_n, right.type)
        else
            try sema_lit.semaFitTarget(c, left.*, right.type, left_n);
        if (new_left) |new| {
            left.* = new;
            return right;
        }
    }
    return sema_lit.reportExpectedType(c, left.type, right.type, right_n);
}

/// Analyzes the right operand of a binary expression. `left` is evaluated before a statement that the right
/// operand adds (`seqFlush`).
fn semaRightOperand(c: *cy.Chunk, left: *sema.ExprResult, left_n: *ast.Node, right_n: *ast.Node, cstr: sema.Cstr) !sema.ExprResult {
    const seq_start = c.seq_pending.items.len;
    defer sema_move.seqPop(c, seq_start);
    try sema_move.seqPushValue(c, left, &.{right_n}, left_n);
    const right = try c.semaExpr(right_n, cstr);
    try sema_move.seqSettle(c, seq_start);
    return right;
}

/// Assumes first arg contains the the args count.
pub fn semaPartialVector(c: *cy.Chunk, arr_t: *cy.Type, args: []*ir.Expr, node: *ast.Node) !sema.ExprResult {
    if (args.len > 255) {
        return c.reportError("The vector has too many elements.", node);
    }
    const loc = try c.ir.newExpr(.init, arr_t, node, .{
        .nargs = @intCast(args.len), .args = args.ptr,
    });
    return sema.ExprResult.initOwned(loc);
}

pub fn semaVector(c: *cy.Chunk, arr_t: *cy.Type, args: []*ir.Expr, node: *ast.Node) !sema.ExprResult {
    if (args.len > 255) {
        return c.reportError("The vector has too many elements.", node);
    }
    const loc = try c.ir.newExpr(.init, arr_t, node, .{
        .nargs = @intCast(args.len), .args = args.ptr,
    });
    return sema.ExprResult.initOwned(loc);
}

pub fn semaCompare(c: *cy.Chunk, left_n: *ast.Node, left: sema.ExprResult, right_n: *ast.Node, right: sema.ExprResult, node: *ast.Node) !sema.ExprResult {
    var simple_cmp = true;
    switch (left.type.id()) {
        bt.R8,
        bt.I8,
        bt.I16,
        bt.I32,
        bt.I64,
        bt.F64,
        bt.Bool => {},
        else => {
            switch (left.type.kind()) {
                .pointer,
                .enum_t,
                .int => {},
                .option,
                .choice,
                .result,
                .struct_t => {
                    simple_cmp = false;
                },
                // No comparison of their own: a trait object, a borrow, a function, a C union (which case is held is
                // not known) or a `[..N]T` (`==` of its elements is not defined).
                .ref_trait, .borrow_trait, .borrow, .ex_borrow, .func, .func_sym, .c_union, .partial_vector => {
                    const name = try c.sema.allocTypeName(left.type);
                    defer c.alloc.free(name);
                    return c.reportErrorFmt("`{}` has no `==` operator.", &.{v(name)}, node);
                },
                else => {},
            }
        },
    }
    if (!simple_cmp) {
        // Compared by a call, which needs the value.
        const negated = node.type() == .binExpr and node.cast(.binExpr).op == .bang_equal;
        try checkNeverOperand(c, right.type, if (negated) "!=" else "==", right_n);
        const left_borrow = try sema_borrow.semaBorrow(c, left, left_n);
        const right_borrow = try sema_borrow.semaBorrow(c, right, right_n);
        const args = [_]sema_func.Argument{
            sema_func.Argument.initPreResolved(left_n, left_borrow),
            sema_func.Argument.initPreResolved(right_n, right_borrow),
        };
        const eq_func = try sema.getEqFunc(c, left.type, node);
        return c.semaCallFunc2(eq_func, &args, &.{}, node);
    } else {
        const new_left = try sema_move.semaManage(c, left, left_n);
        const new_right = try sema_move.semaManage(c, right, right_n);
        const loc = try c.ir.newExpr(.binary_op, c.sema.bool_t, node, .{
            .leftT = left.type,
            .rightT = right.type,
            .op = .equal_equal,
            .left = new_left.ir,
            .right = new_right.ir,
        });
        return sema.ExprResult.init2(loc);
    }
}

/// Analyzes an inferred lambda (`|x| expr`) whose parameter types are known and whose result type is not. The result
/// type is the type of the body. `sema_func` takes the parameter types from a function type that still has an infer
/// parameter in its return type (`f fn(T) -> %U`).
pub fn semaLambdaInferRet(c: *cy.Chunk, node: *ast.Node, params: []const sema.FuncParam, form: InferRetForm) !sema.ExprResult {
    return semaLambdaInferRetBody(c, node.cast(.lambda_expr), params, form);
}

/// The form of the result type that the function type of a parameter declares around its infer parameter
/// (`fn(T) -> !%U`, `fn(T) -> ?%U`). A lambda whose body gives a plain `U` gets the result type `!U` or `?U`, like a
/// lambda that declares it (`fn() -> !int => 3`).
pub const InferRetForm = enum {
    plain,
    result,
    option,

    /// The result type for a body of the type `ret_t`. `error` alone becomes `!void`, like a block that only returns
    /// errors. A `!T` for `?%U` stays as it is, and the call reports it.
    pub fn wrap(form: InferRetForm, c: *cy.Chunk, ret_t: *cy.Type) !*cy.Type {
        return switch (form) {
            .plain => ret_t,
            .result => {
                if (ret_t.kind() == .result) return ret_t;
                if (cy.types.isErrorValueType(ret_t)) return sema.getResultType(c, c.sema.void_t);
                return sema.getResultType(c, ret_t);
            },
            .option => {
                if (ret_t.kind() == .option or ret_t.kind() == .result or passesError(ret_t)) return ret_t;
                if (ret_t.id() == bt.Void or ret_t.id() == bt.Never) return ret_t;
                return sema.getOptionType(c, ret_t);
            },
        };
    }
};

/// Analyzes an expression lambda without a declared return type. The return type is the type `U` of the body. When a
/// `!` in the body leaves the lambda, the return type is `!U`, like the declared `fn(x T) -> !U => expr`. It stays `U`
/// when the body is a `!T` or an `error` already.
///
/// The body is checked without a signature first. A `!` or a `return` that would leave the lambda needs the return
/// type, so the first check only notes it (`sema_stmt.noteInferRetExit`). The lambda of that check is then dropped,
/// with the lambdas inside it, and the body is checked again with the signature.
///
/// The value of a `return` is not checked without a signature, so only the second check notes a `!` in that value. The
/// second check is then dropped the same way, and a third one uses `!U`.
///
/// The body is also checked again when `form` changes its type (a plain `U` for `fn(T) -> !%U`, `InferRetForm.wrap`).
/// A body that does not leave the lambda early and keeps its type is checked once.
fn semaLambdaInferRetBody(c: *cy.Chunk, lambda: *ast.LambdaExpr, params: []const sema.FuncParam, form: InferRetForm) !sema.ExprResult {
    const func = try c.addUserLambda(@ptrCast(c.sym), @ptrCast(lambda));
    // Taken after the lambda is added: the lambda is kept for the next check, and the lambdas inside it are dropped.
    const mark = sema_local.LambdaMark.take(c);
    const params_sig = try c.sema.ensureFuncSig(@ptrCast(params), c.sema.void_t);

    var ctx: u32 = 0;
    var ret_opt: ?*cy.Type = null;
    while (true) {
        _ = try sema_local.pushLambdaProc(c, func);
        if (ctx == 0) {
            try sema_local.setLambdaCtx(c, @ptrCast(lambda), params_sig, @intFromEnum(form));
            ctx = c.proc().lambda_ctx;
            // Checked in the same context before: the body has the same type.
            ret_opt = c.infer_ret_memo.get(ctx);
        } else {
            sema_local.restoreLambdaCtx(c, ctx);
        }
        if (ret_opt) |ret_t| {
            const sig = try c.sema.ensureFuncSig(@ptrCast(params), ret_t);
            try c.resolveUserLambda(func, sig);
            c.proc().infer_ret_open = !passesError(ret_t);
        }
        try sema_local.appendFuncParamVars(c, lambda.params, params);

        const body_t = try sema_stmt.semaReturnExprStmt(c, lambda.expr, ret_opt, lambda.expr);
        const proc = c.proc();
        const wrapped = ret_opt == null and try form.wrap(c, body_t) != body_t;
        if (!proc.infer_ret_bang and !proc.infer_ret_return and !wrapped) {
            if (ret_opt == null) {
                const sig = try c.sema.ensureFuncSig(@ptrCast(params), body_t);
                try c.resolveUserLambda(func, sig);
            }
            try c.infer_ret_memo.put(c.alloc, ctx, ret_opt orelse body_t);
            return sema_local.popLambdaProc(c);
        }

        var ret_t = ret_opt orelse body_t;
        if (proc.infer_ret_bang and !passesError(ret_t)) {
            ret_t = try sema.getResultType(c, ret_t);
        }
        ret_t = try form.wrap(c, ret_t);
        try sema_local.dropLambdaProc(c, mark);
        ret_opt = ret_t;
    }
}

/// Analyzes an inferred lambda with a block, for `f fn(T) -> %U`: its parameter types are known and its result type is
/// not. The lambda is `|x|:` and the statements, or `|x|` that continues in the block of the statement.
///
/// Like in `semaLambdaInferRetBody`, the body is checked without a signature first. Each `return` notes the type of its
/// value (`sema_stmt.noteInferRetValue`), and a `!` or a `return error.X` that leaves the lambda is noted too. The
/// result type is:
/// - the type of the first value
/// - `?U` when there is also a `return none`
/// - `!U` when an error can leave the lambda
/// - `void` without a value
///
/// The lambda of the first check is dropped, with the lambdas inside it, and the body is checked again with the
/// signature. The other `return` values must fit it, and a block that can reach its end must return a value.
///
/// With `soft` (the argument of an overload), a body that does not fit the result type is a mismatch of the
/// overload like in `semaLambdaMulti`: the lambda is dropped and the result is an infer error.
pub fn semaLambdaMultiInferRet(c: *cy.Chunk, node: *ast.Node, stmts: []const *ast.Node, params: []const sema.FuncParam, form: InferRetForm, soft: bool) !sema.ExprResult {
    const lambda: *ast.LambdaMulti = if (node.type() == .lambda_cont) node.cast(.lambda_cont) else node.cast(.lambda_multi);
    // Taken before the lambda is added: a mismatch drops the lambda too.
    const outer_mark = sema_local.LambdaMark.take(c);
    const func = try c.addUserLambda(@ptrCast(c.sym), @ptrCast(lambda));
    // Taken after the lambda is added: the lambda is kept for the next check, and the lambdas inside it are dropped.
    const mark = sema_local.LambdaMark.take(c);
    const params_sig = try c.sema.ensureFuncSig(@ptrCast(params), c.sema.void_t);

    var ctx: u32 = 0;
    var ret_opt: ?*cy.Type = null;
    var fits = true;
    while (true) {
        _ = try sema_local.pushLambdaProc(c, func);
        if (ctx == 0) {
            try sema_local.setLambdaCtx(c, node, params_sig, @intFromEnum(form));
            ctx = c.proc().lambda_ctx;
            // Checked in the same context before: the body has the same result type.
            ret_opt = c.infer_ret_memo.get(ctx);
        } else {
            sema_local.restoreLambdaCtx(c, ctx);
        }
        if (ret_opt) |ret_t| {
            const sig = try c.sema.ensureFuncSig(@ptrCast(params), ret_t);
            try c.resolveUserLambda(func, sig);
            c.proc().infer_ret_open = !passesError(ret_t);
            if (soft) c.proc().soft_ret_fits = &fits;
        } else {
            c.proc().infer_ret_block = true;
        }
        try sema_local.appendFuncParamVars(c, lambda.params, params);
        try sema_stmt.semaStmts(c, stmts);

        const proc = c.proc();
        if (ret_opt != null) {
            if (soft and fits and sema_local.missingReturn(c)) {
                fits = false;
            }
            if (!fits) {
                try sema_local.dropLambdaProc(c, outer_mark);
                return sema.ExprResult.initInferError(error.LambdaResult);
            }
            if (!proc.infer_ret_bang) {
                try c.infer_ret_memo.put(c.alloc, ctx, ret_opt.?);
                return sema_local.popLambdaProc(c);
            }
        }
        var ret_t = ret_opt orelse b: {
            if (proc.infer_ret_t) |t| {
                if (proc.infer_ret_none and t.kind() != .option) {
                    break :b try sema.getOptionType(c, t);
                }
                break :b t;
            }
            if (proc.infer_ret_none or proc.infer_ret_untyped) {
                if (soft) {
                    try sema_local.dropLambdaProc(c, outer_mark);
                    return sema.ExprResult.initInferError(error.LambdaResult);
                }
                return c.reportError("Cannot infer the result type of the lambda. Its `return` values (`none`, `{...}`, `.name`) need a target type. Declare the types of the lambda (`fn(x T) -> U:`).", node);
            }
            break :b c.sema.void_t;
        };
        if (proc.infer_ret_bang and !passesError(ret_t)) {
            ret_t = try sema.getResultType(c, ret_t);
        }
        ret_t = try form.wrap(c, ret_t);
        try sema_local.dropLambdaProc(c, mark);
        ret_opt = ret_t;
    }
}

/// Whether a function that returns `ret_t` can return the error of a failing `!` (`sema_stmt.semaPropagateError`).
fn passesError(ret_t: *cy.Type) bool {
    return ret_t.kind() == .result or cy.types.isErrorValueType(ret_t);
}

/// The signature that an inferred lambda (`|x| expr`, `|x|` with a block) takes from the target type
/// (`sema_resolve.inferLambdaFuncSig`), or `null` for a lambda that declares its types. The lambda must declare as many
/// parameters as the function type.
///
/// For the argument of an overload (`cstr.return_infer_error`), a target type that is not a function type or that has
/// another number of parameters is not an error. `mismatch` is set instead, and the call tries the next overload
/// (`sema_func.matchFuncSym`).
fn inferLambdaSig(c: *cy.Chunk, sig_t: ast.FuncSigType, ast_params: []const *ast.FuncParam, cstr: sema.Cstr, mismatch: *bool, node: *ast.Node) !?*sema.FuncSig {
    mismatch.* = false;
    if (sig_t != .infer) {
        return null;
    }
    if (cstr.return_infer_error and !isLambdaTarget(c, cstr.target_t)) {
        mismatch.* = true;
        return null;
    }
    const sig = (try sema_resolve.inferLambdaFuncSig(c, sig_t, cstr.target_t, node)) orelse return null;
    var nparams: usize = 0;
    for (ast_params) |param| {
        if (!param.template_param) nparams += 1;
    }
    if (nparams != sig.params().len) {
        // `|_|` is the lambda without parameters.
        if (sig.params().len == 0 and ast_params.len == 1 and nparams == 1 and std.mem.eql(u8, ast_params[0].name_type.as_name(), "_")) {
            return sig;
        }
        if (cstr.return_infer_error) {
            mismatch.* = true;
            return null;
        }
        const name = try c.sema.allocTypeName(cstr.target_t.?);
        defer c.alloc.free(name);
        const hint: []const u8 = if (sig.params().len == 0) " A lambda without parameters is written `|_| expr`." else "";
        return c.reportErrorFmt("Expected a lambda with `{}` parameter(s) for `{}`, found `{}`.{}", &.{v(sig.params().len), v(name), v(nparams), v(hint)}, node);
    }
    return sig;
}

/// Whether `sema_resolve.inferLambdaFuncSig` takes the target type for an inferred lambda without a report.
fn isLambdaTarget(c: *cy.Chunk, opt_target_t: ?*cy.Type) bool {
    const target_t = opt_target_t orelse return false;
    return switch (target_t.kind()) {
        .func_ptr, .func => true,
        .borrow => target_t.cast(.borrow).child_t.kind() == .func,
        else => target_t == c.sema.object_t,
    };
}

/// Use of body stmts is extracted so that `lamda_multi` and `lambda_cont` have the same behavior.
fn semaLambdaMulti(c: *cy.Chunk, lambda: *ast.LambdaMulti, stmts: []const *ast.Node, expr: sema.Cstr) !sema.ExprResult {
    const node: *ast.Node = @ptrCast(lambda);

    // try pushResolveContext(c, node);
    // defer popResolveContext(c);

    var mismatch = false;
    const opt_sig = try inferLambdaSig(c, lambda.sig_t, lambda.params, expr, &mismatch, node);
    if (mismatch) {
        return sema.ExprResult.initInferError(error.LambdaTarget);
    }
    if (opt_sig) |sig| {
        const mark = sema_local.LambdaMark.take(c);
        const func = try c.addUserLambda(@ptrCast(c.sym), @ptrCast(lambda));
        _ = try sema_local.pushLambdaProc(c, func);
        try sema_local.setLambdaCtx(c, node, sig, sema_local.declared_form);

        try c.resolveUserLambda(func, sig);
        try sema_local.appendFuncParamVars(c, lambda.params, @ptrCast(sig.params()));

        // As the argument of an overload, a `return` that does not have the result type is a mismatch of the
        // overload and not an error, like the body of an expression lambda. So is a block that needs a `return`
        // and has none. The rest of the block is still checked: another error in it is reported.
        var fits = true;
        if (expr.return_infer_error) {
            c.proc().soft_ret_fits = &fits;
        }

        // Generate function body.
        try sema_stmt.semaStmts(c, stmts);

        if (expr.return_infer_error) {
            if (fits and sema_local.missingReturn(c)) {
                fits = false;
            }
            if (!fits) {
                try sema_local.dropLambdaProc(c, mark);
                return sema.ExprResult.initInferError(error.LambdaResult);
            }
        }

        return sema_local.popLambdaProc(c);
    } else {
        const start = c.func_param_stack.items.len;
        defer c.func_param_stack.items.len = start;
        try sema_resolve.pushLambdaFuncParams(c, lambda.params);

        const func = try c.addUserLambda(@ptrCast(c.sym), @ptrCast(lambda));
        _ = try sema_local.pushLambdaProc(c, func);

        const func_ret_t = try sema_type.resolveReturnType(c, lambda.ret);
        const params = c.func_param_stack.items[start..];
        const sig = try c.sema.ensureFuncSig(@ptrCast(params), func_ret_t);
        try sema_local.setLambdaCtx(c, node, sig, sema_local.declared_form);
        try c.resolveUserLambda(func, sig);

        try sema_local.appendFuncParamVars(c, lambda.params, params);

        // Generate function body.
        try sema_stmt.semaStmts(c, stmts);

        return sema_local.popLambdaProc(c);
    }
}

pub fn semaTraceNopFmt(c: *cy.Chunk, comptime format: []const u8, args: anytype, node: *ast.Node) !void {
    if (cy.Trace) {
        try semaNopFmt(c, format, args, node);
    }
}

pub fn semaNopFmt(c: *cy.Chunk, comptime format: []const u8, args: anytype, node: *ast.Node) !void {
    const start = c.ir.buf.items.len;
    try stdx.listWriter(&c.ir.buf, c.alloc).print(format, args);
    const len = c.ir.buf.items.len - start;
    _ = try c.ir.pushStmt(.nop_label, node, .{ .label_idx = start, .label_len = len });
}

pub fn semaNop(c: *cy.Chunk, label: []const u8, node: *ast.Node) !void {
    const start = c.ir.buf.items.len;
    try c.ir.buf.appendSlice(c.alloc, label);
    _ = try c.ir.pushStmt(.nop_label, node, .{ .label_idx = start, .label_len = label.len });
}

fn getUnOpName(op: cy.UnaryOp) []const u8 {
    return switch (op) {
        .minus => "-",
        .bitwiseNot => "~",
        else => @panic("unsupported"),
    };
}

fn getBinOpName(op: cy.BinaryExprOp) []const u8 {
    return switch (op) {
        .index => "@index",
        .less => "<",
        .greater => ">",
        .less_equal => "<=",
        .greater_equal => ">=",
        .minus => "-",
        .plus => "+",
        .star => "*",
        .slash => "/",
        .percent => "%",
        .caret => "^",
        .bitwiseAnd => "&&",
        .bitwiseOr => "||",
        .bitwiseXor => "~",
        .bitwiseLeftShift => "<<",
        .bitwiseRightShift => ">>",
        else => @panic("unsupported"),
    };
}

/// Whether the chunk that holds `node` is one of the builtin modules (`core`, `meta`, ...). Only they declare
/// `@` functions other than the hooks and use the attributes that are reserved for the compiler.
pub fn isBuiltinModuleNode(c: *cy.Chunk, node: *ast.Node) bool {
    const src_id = node.src();
    if (src_id == cy.NullId) return true;
    return c.compiler.chunks.items[src_id].is_builtin;
}

/// Reports an intrinsic that a script names. The `@` functions of the builtin modules are the runtime's internals
/// (reference counts, object layout, VM instructions). `node` is the `@name` node.
pub fn checkIntrinsicUse(c: *cy.Chunk, node: *ast.Node) !void {
    if (isBuiltinModuleNode(c, node)) return;
    if (c.internal_callee == node) return;
    const name = node.cast(.at_lit).value.slice();
    return c.reportErrorFmt("`{}` is internal to the builtin modules and cannot be used in a script.", &.{v(name)}, node);
}

/// The `@` functions that a script can declare. The compiler calls them by name.
/// `@size` is not one of them: it gives the allocation size that `@freeObject` is called with.
pub const hook_names = std.StaticStringMap(void).initComptime(.{
    .{"@init"}, .{"@init_sequence"}, .{"@init_record"},
    .{"@deinit"}, .{"@copy"}, .{"@clone"},
    .{"@index"}, .{"@set_index"}, .{"@index_addr"}, .{"@slice"},
    .{"@get"}, .{"@set"},
    .{"@send"},
});

pub fn sema_at_symbol(c: *cy.Chunk, name: []const u8, node: *ast.Node) !sema.ExprResult {
    const id = try c.sema.ensureSymbol(name);
    return c.semaConst(@intCast(id), c.sema.symbol_t, node);
}

/// The option type `?T` of `x !else none` and `if (c) x else none` without a target type to give it, where `T` is
/// `payload_t`. Null when `default_n` is not `none`, or when `T` can be `none` on its own (an option, a raw pointer or
/// an `@extern` function pointer), or is a result, `never` or `void`.
fn noneDefaultOption(c: *cy.Chunk, payload_t: *cy.Type, default_n: *ast.Node) !?*cy.Type {
    if (ungroup(default_n).type() != .noneLit) return null;
    switch (payload_t.kind()) {
        .option, .result => return null,
        .pointer => if (!payload_t.cast(.pointer).ref) return null,
        .func_ptr => if (payload_t.cast(.func_ptr).sig.extern_) return null,
        else => {},
    }
    if (payload_t.id() == bt.Never or payload_t.id() == bt.Void) return null;
    return try cy.sema.getOptionType(c, payload_t);
}

/// Reports a comparison or a logical operation as the default of `op` (`?else`, `!else`) when the payload is not a
/// `bool`. `opt ?else '' == 'x'` parses as `opt ?else ('' == 'x')`, and the error says so instead of only
/// ``Expected type `str`, found `bool`.``.
fn checkElseDefaultPrec(c: *cy.Chunk, op: []const u8, default_n: *ast.Node, payload_t: *cy.Type) !void {
    if (default_n.type() != .binExpr or payload_t.id() == bt.Bool) return;
    const bin = default_n.cast(.binExpr);
    switch (bin.op) {
        .equal_equal, .bang_equal, .less, .less_equal, .greater, .greater_equal, .and_op, .or_op => {},
        else => return,
    }
    const name = try c.sema.allocTypeName(payload_t);
    defer c.alloc.free(name);
    const op_name = switch (bin.op) {
        .equal_equal => "==",
        .bang_equal => "!=",
        .and_op => "and",
        .or_op => "or",
        else => bin.op.name(),
    };
    return c.reportErrorFmt("Expected type `{}`, found `bool`. `{}` binds weaker than `{}`, so this is the default value. Put the unwrap in parentheses: `(x {} default) {} y`.", &.{
        v(name), v(op), v(op_name), v(op), v(op_name),
    }, default_n);
}

pub fn sema_expr_cstr_template(c: *cy.Chunk, node: *ast.Node, template: *cy.sym.Template) !sema.ExprResult {
    return semaExprTemplate(c, node, template, null);
}

/// The left side of `?else`. `default_n` is the default value, or null for an `?else` block.
fn semaElseOption(c: *cy.Chunk, node: *ast.Node, default_n: ?*ast.Node) !sema.ExprResult {
    return semaExprTemplate(c, node, c.sema.option_tmpl, .{ .default_n = default_n });
}

const ElseCtx = struct {
    default_n: ?*ast.Node,
};

fn semaExprTemplate(c: *cy.Chunk, node: *ast.Node, template: *cy.sym.Template, else_ctx: ?ElseCtx) !sema.ExprResult {
    const res = try c.semaExpr(node, .{});
    if (!res.type.isInstanceOf(template)) {
        const type_name = try c.sema.allocTypeName(res.type);
        defer c.alloc.free(type_name);
        // Say which operator fits the value. Models write `!` on a `str` or a `?int`.
        var hint: []const u8 = "";
        if (template == c.sema.result_tmpl) {
            if (res.type.kind() == .option) {
                hint = std.fmt.bufPrint(&sema_hint.suggest_buf, " `!`, `!else` and `try` handle a `!T`. For `{s}`, use `.?` or `?else`.", .{type_name}) catch "";
            } else if (res.type.id() != bt.Never) {
                hint = std.fmt.bufPrint(&sema_hint.suggest_buf, " `!`, `!else` and `try` handle a `!T`. `{s}` has no error case, so use the value as it is.", .{type_name}) catch "";
            }
        } else if (template == c.sema.option_tmpl and res.type.kind() == .result) {
            hint = std.fmt.bufPrint(&sema_hint.suggest_buf, " `.?` and `?else` handle a `?T`. For `{s}`, use `!` or `!else`.", .{type_name}) catch "";
        } else if (else_ctx != null and res.type.id() != bt.Never) {
            // `s.ends_with('a') ?else false`: the value cannot be `none`, so the default is never used.
            const default_src: []const u8 = if (else_ctx.?.default_n) |n| c.nodeString(n) else "";
            if (default_src.len > 0 and default_src.len <= 40 and std.mem.indexOfScalar(u8, default_src, '\n') == null) {
                hint = std.fmt.bufPrint(&sema_hint.suggest_buf, " This value is `{s}`, not an option. Remove `?else {s}`.", .{type_name, default_src}) catch "";
            } else if (else_ctx.?.default_n != null) {
                hint = std.fmt.bufPrint(&sema_hint.suggest_buf, " This value is `{s}`, not an option. Remove the `?else` default.", .{type_name}) catch "";
            } else {
                hint = std.fmt.bufPrint(&sema_hint.suggest_buf, " This value is `{s}`, not an option. Remove the `?else` block.", .{type_name}) catch "";
            }
        }
        return c.reportErrorFmt("Expected an instance of the template `{}`, found `{}`.{}", &.{v(template.head.name()), v(type_name), v(hint)}, node);
    }
    return res;
}

pub const ResElseEnd = enum {
    /// `x !else |err|: block`: the block must not reach its end.
    must_not_end,
    /// The `else |err|:` of `for`: the end of the block leaves the loop.
    break_loop,
};

/// Unwraps the result `res_init`, which comes from `res_n`. On an error, the error goes to `capture` and
/// `else_stmts` run (`x !else |err|: block`, the `else |err|:` of `for`).
pub fn semaUnwrapResElse(c: *cy.Chunk, res_init: sema.ExprResult, res_n: *ast.Node, capture_opt: ?*ast.Node, else_stmts: []const *ast.Node, end: ResElseEnd, node: *ast.Node) !sema.ExprResult {
    var res = res_init;
    const owned = res.owned;
    const owner = try sema_borrow.joinBranchOwner(c, null, res);
    res = try sema_move.semaEnsureAddressable(c, res, res_n);

    const payload_t = res.type.cast(.result).child_t;
    const dst_local = try sema_local.declareHiddenLocal(c, "_temp", payload_t, null, node);

    // NOTE: Prevent else block from releasing a uninited local.
    c.varStack.items[dst_local.id].type = .dead;
    const cond = try c.semaIsError(res, node);

    // Push error branch.
    _ = try sema_local.pushBlock(c, node);
    c.block().for_else = end == .break_loop;
    {
        // The block leaves the statement, so its calls do not come after any borrow that the statement keeps.
        var sibling = try cy.sema_alias.saveSiblingLater(c, c.alias_stmt_created);
        defer cy.sema_alias.restoreSiblingLater(c, &sibling);
        if (capture_opt) |capture| {
            var err_name: []const u8 = undefined;
            if (capture.type() == .ident) {
                err_name = capture.cast(.ident).name.slice();
            } else {
                return c.reportErrorFmt("The error variable must be a name, found {}.", &.{v(capture.type())}, capture);
            }

            var capture_init = try sema_access.semaUnwrapResultErrorNoCheck(c, res, capture);
            capture_init = try sema_copy(c, capture_init, capture);
            _ = try sema_local.declareLocalInit(c, err_name, capture_init.type, capture_init, capture);
        }
        try sema_stmt.semaStmts(c, else_stmts);
        if (c.block().endReachable) {
            switch (end) {
                .must_not_end => return sema_stmt.reportElseBlockEnd(c, .result, node),
                .break_loop => try sema_stmt.semaBreak(c, node),
            }
        }
    }
    const stmts = try sema_local.popBlock2(c, false);
    _ = try c.ir.pushStmt(.if_block, node, .{
        .cond_expr = cond.ir,
        .body_head = stmts.first,
    });

    // Push result branch.
    const unwrap_res = try sema_stmt.semaMoveOrCopyResultPayload(c, res, owned, node);
    _ = try c.ir.pushStmt(.set_local, res_n, .{
        .id = @intCast(dst_local.ir_id),
        .right = unwrap_res.ir,
    });

    c.varStack.items[dst_local.id].type = .local;
    const ret = try takeHiddenResult(c, dst_local.id, node);
    var unwrap_ret = sema.ExprResult.initOwned(ret);
    unwrap_ret.data.value.parent_local = owner;
    return unwrap_ret;
}

