const std = @import("std");
const cy = @import("cyber.zig");
const ir = cy.ir;
const bt = cy.types.BuiltinTypes;
const sema_func = cy.sema_func;
const Argument = cy.sema_func.Argument;
const cte = cy.cte;
const fmt = cy.fmt;
const v = fmt.v;
const ast = cy.ast;
const Sym = cy.Sym;
const TypeValue = cy.TypeValue;
const log = cy.log.scoped(.sema);
const sema = cy.sema;
const sema_stmt = cy.sema_stmt;
const sema_borrow = cy.sema_borrow;
const sema_type = cy.sema_type;
const sema_call = cy.sema_call;
const sema_expr = cy.sema_expr;
const sema_access = cy.sema_access;
const sema_resolve = cy.sema_resolve;
const sema_move = cy.sema_move;

pub fn popLocals(c: *cy.Chunk, var_start: usize, node: *ast.Node) !void {
    return popLocals2(c, var_start, true, node);
}

pub fn popLocals2(c: *cy.Chunk, var_start: usize, destruct: bool, node: *ast.Node) !void {
    if (c.varStack.items.len <= var_start) {
        return;
    }

    if (destruct and try cy.sema_alias.keepTemps(c, var_start, node)) return;

    // try semaTraceNopFmt(c, "pop locals destruct: {s}", .{@tagName(node.type())}, node);
    const saved_end = c.cancel_pad_var_end;
    const saved_proc = c.cancel_pad_var_proc;
    defer {
        c.cancel_pad_var_end = saved_end;
        c.cancel_pad_var_proc = saved_proc;
    }
    var i: usize = c.varStack.items.len;
    while (i > var_start) {
        i -= 1;
        const local = &c.varStack.items[i];
        // Like `semaDestructBlock3`: a fiber cancelled inside this destructor does not destruct this local or the
        // younger ones again.
        c.cancel_pad_var_end = i;
        c.cancel_pad_var_proc = c.semaProcs.items.len;

        // Release the borrow this local held.
        sema_borrow.unbindBorrowLocal(c, local);

        if (destruct) {
            if (local.type == .local) {
                try semaDestructLocal(c, local, node);
                continue;
            }
            if (local.type == .dead) {
                continue;
            }
            std.debug.panic("Unexpected {}", .{local.type});
        }
    }

    _ = try c.ir.pushStmt(.pop_locals, node, .{ .local_end = var_start - c.cur_sema_proc.varStart });
    c.varStack.items.len = var_start;
    cy.sema_alias.dropHolds(c, var_start);
}

pub fn semaMethodBody(c: *cy.Chunk, func: *cy.Func) !void {
    if (func.info.emitted) {
        return;
    }
    try sema_resolve.pushFuncResolveContext(c, func, null);
    defer sema_resolve.popResolveContext(c);
    try semaMethodBody2(c, func);
}

pub fn semaMethodBody2(c: *cy.Chunk, func: *cy.Func) !void {
    // Before anything reads the body (`lendParams`).
    try cy.compiler.ensureFuncBody(c.compiler, func.decl.?);
    // Object method.
    const blockId = try pushFuncProc(c, func);
    const parent_t = func.sig.params()[0].get_type();
    if (func.default_trait) |trait_t| {
        try pushDefaultMethodParamVars(c, parent_t, func, trait_t);
    } else {
        c.semaProcs.items[blockId].isMethodBlock = true;
        try pushMethodParamVars(c, parent_t, func);
    }
    try lendParams(c, func.sig.params());
    if (func.info.generator) {
        try semaGeneratorPrologue(c, func);
    }
    try sema_stmt.semaStmts(c, func.decl.?.cast(.funcDecl).stmts.slice());
    try procPrologue(c);
    try popFuncBlock(c);
}

/// Generates the start of a generator, after the parameters are declared. The call that creates the generator runs up
/// to `ret_gen`, which snapshots the frame and returns the generator. Methods need it as well as functions.
fn semaGeneratorPrologue(c: *cy.Chunk, func: *cy.Func) !void {
    const node = func.decl.?.cast(.funcDecl);
    const proc = c.proc();

    // Retain the params that the caller lends (a `^T`, a `Func`, a `str`). A generator releases them when it is done
    // (`semaDestructLocal`). Other params are already owned (N-111). An `OpaqueFunc` is a borrow type, which
    // `resolveGeneratorSig` rejects. A `sink` param is owned too.
    for (c.varStack.items[proc.varStart..], 0..) |param, i| {
        if (i < proc.numParams and param.decl_t.lentByCaller() and !func.sig.params()[i].sink) {
            var copy = try sema_expr.semaLocal(c, param.stack_idx, @ptrCast(node));
            copy = try sema_move.semaOwn(c, copy, @ptrCast(node));
            _ = try c.ir.pushStmt(.set_local, @ptrCast(node), .{
                .id = @intCast(param.inner.local.id),
                .right = copy.ir,
            });
        }
    }

    const gen_t = proc.func.?.sig.ret.cast(.pointer).child_t;
    const funcptr_t = gen_t.instanceOf(c.sema.generator_tmpl).?.params[0].asPtr(*cy.Type);
    const val_t = funcptr_t.cast(.func_ptr).sig.ret;
    const opt_t = try sema.getOptionType(c, val_t);

    try c.ir.pushStmtBlock(c.alloc);
    {
        const b = c.procBlock();
        try semaDestructBlock2(c, b);
        if (c.ir.stmtBlockStack.items[c.ir.stmtBlockStack.items.len-1].first != null) {
            _ = try c.ir.pushStmt(.yield, @ptrCast(node), .{
                .deinit_head = null,
                .ret_opt_t = opt_t,
                .end = true,
            });
        }
    }
    const block = c.ir.popStmtBlock();

    // Returns the generator.
    _ = try c.ir.pushStmt(.ret_gen, @ptrCast(node), .{
        .gen_t = func.sig.ret,
        .next_t = opt_t,
        .deinit_head = block.first,
    });
}

pub fn semaFuncBody(c: *cy.Chunk, func: *cy.Func) !void {
    if (func.info.emitted) {
        return;
    }
    try sema_resolve.pushFuncResolveContext(c, func, null);
    defer sema_resolve.popResolveContext(c);
    try semaFuncBody2(c, func);
}

pub fn semaFuncBody2(c: *cy.Chunk, func: *cy.Func) !void {
    // Before anything reads the body (`lendParams`).
    try cy.compiler.ensureFuncBody(c.compiler, func.decl.?);
    const node = func.decl.?.cast(.funcDecl);
    _ = try pushFuncProc(c, func);
    try appendFuncParamVars(c, node.params.slice(), @ptrCast(func.sig.params()));
    if (func.info.generator) {
        try semaGeneratorPrologue(c, func);
    }
    try sema_stmt.semaStmts(c, node.stmts.slice());
    try procPrologue(c);
    try popFuncBlock(c);
}

fn declareParam(c: *cy.Chunk, param: *ast.FuncParam, isSelf: bool, paramIdx: usize, declT: *cy.Type) !void {
    _ = paramIdx;
    var name: []const u8 = undefined;
    if (isSelf) {
        name = "self";
    } else {
        name = param.name_type.as_name();
    }

    const proc = c.proc();
    if (!isSelf) {
        if (proc.var_cache_entries.get(name)) |varInfo| {
            std.debug.assert(varInfo.type == .local);
            const data = varInfo.data.local;
            if (data.blockId == c.semaBlocks.items.len - 1) {
                return c.reportErrorFmt("The parameter `{}` is already declared.", &.{v(name)}, @ptrCast(param));
            }
        }
    }
    const local_id = c.varStack.items.len - proc.varStart;
    try checkLocalLimit(c, local_id, @ptrCast(param));

    const id = try pushLocalVar(c, .local, name, declT, false);
    var svar = &c.varStack.items[id];
    svar.inner = .{
        .local = .{
            .id = @intCast(local_id),
            .isParam = true,
            .hasInit = false,
            .declIrStart = undefined,
            .hidden = false,
        },
    };
    proc.numParams += 1;
}

pub const LocalResult = struct {
    id: u32, 
    ir_id: u32,
};

pub fn declareLocalInit(c: *cy.Chunk, name: []const u8, decl_t: *cy.Type, init: sema.ExprResult, node: *ast.Node) !LocalResult {
    const var_id = try declareLocalName(c, name, decl_t, false, true, node);
    const info = c.varStack.items[var_id].inner.local;
    info.declIrStart.cast(.declare_local).init = init.ir;
    return .{ .id = var_id, .ir_id = info.id };
}

pub fn declareHiddenLocal(c: *cy.Chunk, name: []const u8, decl_t: *cy.Type, init_opt: ?sema.ExprResult, node: *ast.Node) !LocalResult {
    const var_id = try declareLocalName(c, name, decl_t, true, init_opt != null, node);
    const info = c.varStack.items[var_id].inner.local;
    if (init_opt) |init| {
        info.declIrStart.cast(.declare_local).init = init.ir;
        // A capture or a read of the hidden local (`_opt` of `if hr.next.?.opt() |x|`) borrows what its value does.
        if (cy.sema_alias.valueDeep(c, init) != null) c.varStack.items[var_id].borrow_deep = true;
    }
    return .{ .id = var_id, .ir_id = info.id };
}

pub fn reserveLocalName(c: *cy.Chunk, name: []const u8, declType: *cy.Type, hidden: bool, hasInit: bool, node: *ast.Node) anyerror!sema.LocalId {
    // Pending operands get their locals first. A later flush would declare a local in the middle of this
    // declaration, and the statement of that local would come before this one with a later IR id.
    if (c.ir.seq_pending > 0) try sema_move.seqFlush(c);
    if (!hidden) {
        const proc = c.proc();
        if (proc.var_cache_entries.get(name)) |varInfo| {
            switch (varInfo.type) {
                .local => {
                    const data = varInfo.data.local;
                    if (data.blockId == c.semaBlocks.items.len - 1) {
                        const svar = &c.varStack.items[data.varId];
                        if (svar.type == .local) {
                            if (svar.inner.local.allow_redeclare) {
                                // Destruct before redeclaring.
                                try semaDestructLocal(c, svar, node);
                            } else {
                                return c.reportErrorFmt("The variable `{}` is already declared in the block.", &.{v(name)}, node);
                            }
                        }
                    } else {
                        // Create shadow entry for restoring the prev var.
                        try c.varShadowStack.append(c.alloc, .{
                            .namePtr = name.ptr,
                            .nameLen = @intCast(name.len),
                            .varId = data.varId,
                            .blockId = data.blockId,
                        });
                    }
                },
                .capture => {
                    return c.reportErrorFmt("The function already captures a variable named `{}`.", &.{v(name)}, node);
                },
            }
        }
    }

    const proc = c.proc();
    const local_id = c.varStack.items.len - proc.varStart;
    try checkLocalLimit(c, local_id, node);
    const id = try pushLocalVar(c, .local, name, declType, hidden);
    var svar = &c.varStack.items[id];

    log.tracev("reserve ir local: {s} {}", .{name, local_id});

    svar.inner = .{ .local = .{
        .id = @intCast(local_id),
        .isParam = false,
        .hasInit = hasInit,
        .hidden = hidden,
        .declIrStart = undefined,
    }};
    return id;
}

/// IR local ids are `u8` (`LocalVarS.id`, `ir.DeclareLocal.id`, `ir.FuncParam.reg`), so a proc can hold
/// at most 256 params, locals and hidden temporaries. Report a compile error instead of overflowing the cast.
pub const max_proc_locals = std.math.maxInt(u8) + 1;

fn checkLocalLimit(c: *cy.Chunk, local_id: usize, node: *ast.Node) !void {
    if (local_id >= max_proc_locals) {
        return c.reportErrorFmt("Too many local variables. A function can have at most {} locals, including hidden temporaries.", &.{v(@as(u32, max_proc_locals))}, node);
    }
}

/// `FuncSig.numParams`, `Proc.numParams` and the call IR `nargs` are `u8`, so a signature holds at most 255 params
/// and a call passes at most 255 args (C variadic calls can exceed the param count).
pub const max_func_params = std.math.maxInt(u8);

pub fn checkParamLimit(c: *cy.Chunk, nparams: usize, node: *ast.Node) !void {
    if (nparams > max_func_params) {
        return c.reportErrorFmt("Too many parameters. A function can have at most {} parameters.", &.{v(@as(u32, max_func_params))}, node);
    }
}

pub fn checkArgLimit(c: *cy.Chunk, nargs: usize, node: *ast.Node) !void {
    if (nargs > max_func_params) {
        return c.reportErrorFmt("Too many arguments. A call can have at most {} arguments.", &.{v(@as(u32, max_func_params))}, node);
    }
}

/// The struct init IR `nargs` and the field IR `idx` are `u8`.
pub const max_struct_fields = std.math.maxInt(u8);

pub fn checkFieldLimit(c: *cy.Chunk, nfields: usize, node: *ast.Node) !void {
    if (nfields > max_struct_fields) {
        return c.reportErrorFmt("Too many fields. A struct can have at most {} fields.", &.{v(@as(u32, max_struct_fields))}, node);
    }
}

fn declareLocalName(c: *cy.Chunk, name: []const u8, decl_t: *cy.Type, hidden: bool, hasInit: bool, node: *ast.Node) !sema.LocalId {
    const id = try reserveLocalName(c, name, decl_t, hidden, hasInit, node);
    const local = &c.varStack.items[id];
    try sema_expr.semaTraceNopFmt(c, "declare: {s} {}", .{name, id}, node);
    if (cy.Trace) {
        const type_name = try c.sema.allocTypeName(decl_t);
        defer c.alloc.free(type_name);
        log.tracev("push declare {s} {} {s}", .{name, local.inner.local.id, type_name});
    }
    const irIdx = try c.ir.pushStmt(.declare_local, node, .{
        .name_ptr = name.ptr,
        .name_len = @as(u16, @intCast(name.len)),
        .decl_t = decl_t,
        .id = local.inner.local.id,
        .init = null,
    });
    local.inner.local.declIrStart = irIdx;
    return id;
}

pub fn declareLocal(c: *cy.Chunk, ident: *ast.Node, declType: *cy.Type, hasInit: bool) !sema.LocalId {
    const name = ident.cast(.ident).name.slice();
    return declareLocalName(c, name, declType, false, hasInit, ident);
}

/// Reports `k := v(1)` and `const K = v(1)` for a function `v` without a result: the name would hold nothing (N-295).
/// A `void` that is written out (`var k void = v(1)`, `k := _`) is kept, and so is `r := f(x)` in an instance of a template, where
/// the type of the result can be a type argument.
pub fn reportNoValue(c: *cy.Chunk, name: []const u8, right: *ast.Node) anyerror {
    return c.reportErrorFmt("The expression has no value, so `{}` cannot be declared with it. Write the expression as a statement of its own.", &.{v(name)}, right);
}

/// Whether the body that is checked belongs to an instance of a template. A lambda belongs to the function around it.
fn inTemplateInstance(c: *cy.Chunk) bool {
    var i = c.semaProcs.items.len;
    while (i > 0) {
        i -= 1;
        const proc = c.semaProcs.items[i];
        if (proc.func) |func| {
            if (cy.compiler.ownerInstance(func) != null) return true;
        }
        if (proc.isStaticFuncBlock) return false;
    }
    return false;
}

pub fn localDecl(c: *cy.Chunk, node: *ast.VarDecl) !void {
    var var_t: *cy.Type = c.sema.void_t;
    var has_target_type = true;
    if (node.typeSpec == null) {
        has_target_type = false;
    } else {
        var_t = try cte.eval_type2(c, true, node.typeSpec.?);
        try sema_type.requireValueType(c, var_t, "the type of a variable", node.typeSpec.?);
    }

    var name: []const u8 = undefined;
    var var_idx: usize = undefined;
    if (node.name.type() == .void_lit) {
        // Hidden discard variable.
        name = "_";
        var_idx = try reserveLocalName(c, name, var_t, true, true, node.name);
    } else {
        name = node.name.cast(.ident).name.slice();
        var_idx = try reserveLocalName(c, name, var_t, false, true, node.name);
    }
    try sema_expr.semaTraceNopFmt(c, "declare: {s} {}", .{name, var_idx}, @ptrCast(node));

    var svar = &c.varStack.items[var_idx];
    svar.type = .dead;
    const declare = try c.ir.pushStmt(.declare_local, node.name, .{
        .name_ptr = name.ptr,
        .name_len = @as(u16, @intCast(name.len)),
        .decl_t = var_t,
        .id = svar.inner.local.id,
        .init = null,
    });
    svar.inner.local.declIrStart = declare;
    svar.inner.local.init_node = node.right;

    var var_start = c.varStack.items.len;
    var init_after_aux = false;

    // Infer rhs type and enforce constraint.
    // It shouldn't matter if an rvalue gets its lifetime extended `var x = &<rvalue>`
    // since that local and the one reserved will be destructed together.
    var right = try c.semaExpr(node.right, .{
        .target_t = if (has_target_type) var_t else null,
        .reqTypeCstr = has_target_type,
        .fit_target = has_target_type,
        .assign_to_local = true,
    });
    if (node.name.type() == .void_lit) {
        try sema_call.checkDroppedSliceResult(c, right.type, node.right);
    }
    try sema_call.checkSliceInPlaceResult(c, right.type, node.right, null, true);
    if (!has_target_type and node.name.type() != .void_lit and node.right.type() != .void_lit and !inTemplateInstance(c)) {
        const right_t = if (right.resType == .ct_value) right.data.ct_value.type else right.type;
        if (right_t.id() == bt.Void) return reportNoValue(c, name, node.right);
    }

    // A field read out of a temporary (`H{c: {1, 2}}.c`) is checked like the temporary itself. `_` ends with the
    // statement, so it can hold a borrow of a temporary.
    if (right.type.info.borrow_only and node.name.type() != .void_lit and (right.resType == .value or right.resType == .value_field)) {
        if (right.recParentLocal()) |parent_local| {
            if (c.varStack.items[parent_local].lifetime.kind == .temp) {
                return c.reportErrorFmt("Cannot assign to local `{}` a value that has a shorter lifetime.", &.{v(name)}, node.right);
            }
        }
    }
    if (right.type.info.borrow_only and right.resType == .value) {
        if (right.data.value.has_aux_local) {
            // The aux local (`_vec` of a `[&]T{...}` literal) outlives this statement, but its `declare_local`
            // was pushed after `declare`, so the init has to follow it as a `set_local`.
            var_start += 1;
            init_after_aux = true;
        }
    }

    right = try sema_move.semaOwn(c, right, node.right);
    if (right.type.info.borrow_only) try cy.sema_alias.holdElemIndexes(c, right.ir, node.right);
    if (!has_target_type) {
        var_t = right.type;
        c.varStack.items[var_idx].decl_t = right.type;
        declare.cast(.declare_local).decl_t = var_t;
        if (c.compiler.record_refs) cy.refs.recordLocalType(c, &c.varStack.items[var_idx]);
    }
    if (var_t.info.borrow_only and c.vm.config.persist_main and c.proc().func == null and c.semaBlocks.items.len == 1) {
        // Top level locals are carried over to the next eval by moving their values into new stack slots.
        // A borrow would keep pointing at the old slot, which is freed once the stack grows, and a `[&]T{...}`
        // literal borrows a hidden vector that is not carried over at all.
        const type_name = try c.sema.allocTypeName(var_t);
        defer c.alloc.free(type_name);
        return c.reportErrorFmt("A top level variable of the REPL cannot keep a borrow for later inputs: `{}` has the borrow type `{}`. Declare it inside a block, or use an owned type.", &.{v(name), v(type_name)}, node.right);
    }

    // Local now alive.
    svar = &c.varStack.items[var_idx];
    svar.type = .local;
    if (c.compiler.record_refs) cy.refs.recordDeclaredLocal(c, node.name, if (has_target_type) null else var_t);
    // A borrow assigned to `_` cannot be used again, so it ends with its statement (`_ = r.add(1)`, then `r.add(2)`).
    // A borrow container can have a destructor that reads the borrow when the block ends, so it is kept.
    if (node.name.type() != .void_lit or !sema_borrow.isBorrowLocal(c, @intCast(var_idx))) {
        try sema_borrow.checkBindBorrow(c, @intCast(var_idx), right, node.right);
        try sema_borrow.bindBorrowLocal(c, @intCast(var_idx), right);
        if (right.type.info.borrow_only) {
            try cy.sema_alias.keepLocalBorrow(c, @intCast(var_idx), c.varStack.items[var_idx].parent_local, right.ir);
        }
    }
    if (var_start == c.varStack.items.len and !init_after_aux and c.ir.isLastStmt(declare)) {
        declare.cast(.declare_local).init = right.ir;
    } else {
        _ = try c.ir.pushStmt(.set_local, @ptrCast(node), .{
            .id = @intCast(svar.inner.local.id),
            .right = right.ir,
        });
    }

    if (c.vm.config.persist_main) {
        if (c.proc().func == null and c.semaBlocks.items.len == 1) {
            // Main block.
            try semaTrackMainLocal(c, svar, @ptrCast(node));
        }
    }

    try popLocals(c, var_start, @ptrCast(node));

    if (isUndefLit(node.right) and var_t.isManaged()) {
        if (isMainPersisted(c)) {
            // The REPL carries a top level local over to the next eval and destructs it later.
            return c.reportErrorFmt("A top level variable of the REPL cannot be declared with `undef`: its type `{}` needs cleanup. Give it a value, or declare it inside a block.", &.{v(var_t.name())}, node.right);
        }
        // The local has no value yet. An assignment must not destruct the bytes that `undef` leaves (N-120), and the
        // end of the block does not destruct a local that never got a value.
        svar = &c.varStack.items[var_idx];
        svar.type = .dead;
        svar.undef_init = true;
        try c.moved_sites.put(c.alloc, @intCast(var_idx), node.right);
    }
    if (cy.Trace) {
        try sema_stmt.check_locals(c, var_start, @ptrCast(node));
    }
    if (node.name.type() != .void_lit) try cy.sema_alias.requestHoldSlot(c, @intCast(var_idx));
}

fn isUndefLit(node: *ast.Node) bool {
    return switch (node.type()) {
        .undef_lit => true,
        .group => isUndefLit(node.cast(.group).child),
        else => false,
    };
}

/// A top level local of the REPL, which is carried over to the next eval.
fn isMainPersisted(c: *cy.Chunk) bool {
    return c.vm.config.persist_main and c.proc().func == null and c.semaBlocks.items.len == 1;
}

/// Makes the last top level expression statement of the REPL (`persist_main`) the eval result (`CLEvalResult`).
/// The value moves into a hidden local that `@mainResult` reports to the VM. The VM copies it after the run
/// (`Compiler.main_res`). The function mirrors `localDecl` with an inferred type. An expression without a value keeps
/// the usual expression statement rules. See `docs/decisions/project_repl_result.md`.
pub fn semaMainResultStmt(c: *cy.Chunk, node: *ast.Node) !void {
    c.curNode = node;
    c.cur_cont_expr = null;
    const child = node.cast(.exprStmt).child;

    // Reserved before the expression so that its temporaries are popped without it.
    const name = "_main_res";
    const var_idx = try reserveLocalName(c, name, c.sema.void_t, true, true, node);
    try sema_expr.semaTraceNopFmt(c, "declare: {s} {}", .{name, var_idx}, node);
    var svar = &c.varStack.items[var_idx];
    svar.type = .dead;
    const declare = try c.ir.pushStmt(.declare_local, node, .{
        .name_ptr = name.ptr,
        .name_len = @as(u16, @intCast(name.len)),
        .decl_t = c.sema.void_t,
        .id = svar.inner.local.id,
        .init = null,
    });
    svar.inner.local.declIrStart = declare;

    var var_start = c.varStack.items.len;
    var init_after_aux = false;
    // `xs.removed(1)` on the last line is the eval result and shows the new list. It is not a dropped result.
    var right = try c.semaExpr(child, .{ .assign_to_local = true });
    const no_value = right.type.id() == bt.Void or right.type.id() == bt.Never or right.type.kind() == .result or
        (right.resType == .ct_value and right.data.ct_value.type.id() == bt.Void);
    if (no_value) {
        // The hidden local stays a void local without an init.
        return sema_stmt.semaExprStmtEnd(c, right, var_start, child);
    }

    if (right.resType == .value_local) {
        // An existing local is shown without copying it (its type may not be copyable). The VM only frees
        // its snapshot: the persisted local keeps owning the value.
        const local = &c.varStack.items[right.data.value_local];
        try semaMainResult(c, local.decl_t, local.stack_idx, true, node);
        try popLocals(c, var_start, node);
        return;
    }

    if (right.type.info.borrow_only and right.resType == .value) {
        if (right.data.value.parent_local) |parent_local| {
            if (c.varStack.items[parent_local].lifetime.kind == .temp) {
                return c.reportError("The result cannot borrow from a temporary value.", child);
            }
        }
        if (right.data.value.has_aux_local) {
            // See `localDecl`: the aux local's `declare_local` comes after `declare`.
            var_start += 1;
            init_after_aux = true;
        }
    }
    right = try sema_move.semaOwn(c, right, child);

    svar = &c.varStack.items[var_idx];
    svar.decl_t = right.type;
    declare.cast(.declare_local).decl_t = right.type;
    if (c.compiler.record_refs) cy.refs.recordLocalType(c, svar);
    svar.type = .local;
    if (var_start == c.varStack.items.len and !init_after_aux and c.ir.isLastStmt(declare)) {
        declare.cast(.declare_local).init = right.ir;
    } else {
        _ = try c.ir.pushStmt(.set_local, node, .{
            .id = @intCast(svar.inner.local.id),
            .right = right.ir,
        });
    }

    try semaMainResult(c, svar.decl_t, svar.stack_idx, false, node);

    try popLocals(c, var_start, node);
    if (cy.Trace) {
        try sema_stmt.check_locals(c, var_start, node);
    }
}

/// `@mainResult(type_id, addr, borrowed)`: tells the VM where the eval result lives.
pub fn semaMainResult(c: *cy.Chunk, val_t: *cy.Type, stack_idx: u32, borrowed: bool, node: *ast.Node) !void {
    const type_id = try c.semaConst(val_t.id(), c.sema.i64_t, node);
    const local_ref = try sema_expr.semaLocal(c, stack_idx, node);
    const addr = try sema_expr.semaAddressOf(c, local_ref, c.sema.ptr_void_t, node);
    const borrowed_v = try c.semaConst(@intFromBool(borrowed), c.sema.bool_t, node);
    const args = [_]sema_func.Argument{
        sema_func.Argument.initPreResolved(node, type_id),
        sema_func.Argument.initPreResolved(node, addr),
        sema_func.Argument.initPreResolved(node, borrowed_v),
    };
    const call = try c.semaCallFunc2(c.sema.main_result_fn, &args, &.{}, node);
    _ = try declareHiddenLocal(c, "@res", c.sema.void_t, call, node);
}

pub fn semaTrackMainLocal(c: *cy.Chunk, local: *sema.Local, node: *ast.Node) !void {
    const name = try c.semaRawString(local.name(), node);
    const type_id = try c.semaConst(local.decl_t.id(), c.sema.i64_t, node);
    const local_ref = try sema_expr.semaLocal(c, local.stack_idx, node);
    const addr = try sema_expr.semaAddressOf(c, local_ref, c.sema.ptr_void_t, node);
    const args = [_]sema_func.Argument{
        sema_func.Argument.initPreResolved(node, name),
        sema_func.Argument.initPreResolved(node, type_id),
        sema_func.Argument.initPreResolved(node, addr),
    };
    const call = try c.semaCallFunc2(c.sema.track_main_local_fn, &args, &.{}, node);
    _ = try declareHiddenLocal(c, "@res", c.sema.void_t, call, node);
}

pub fn popProc(self: *cy.Chunk) !cy.ir.StmtBlock {
    return popProc2(self, true);
}

pub fn popProc2(self: *cy.Chunk, destruct_locals: bool) !cy.ir.StmtBlock {
    const stmtBlock = try popBlock2(self, destruct_locals);
    if (self.ir.lent_write) |write| {
        return self.reportError("Internal error: a lent parameter is written.", write);
    }
    const proc = self.proc();
    const var_start = proc.varStart;
    sema_borrow.truncateBorrowLoans(self, var_start);
    restoreCaptureBorrows(self, proc);
    dropProcBorrows(self, proc);
    proc.deinit(self.alloc);
    self.semaProcs.items.len -= 1;
    if (self.semaProcs.items.len > 0) {
        self.cur_sema_proc = &self.semaProcs.items[self.semaProcs.items.len-1];
    }
    self.varStack.items.len = var_start;
    cy.sema_alias.dropHolds(self, var_start);
    return stmtBlock;
}

/// Drops the entries of `ir.Buffer.local_writes` and `borrow_roots` that `proc` added. The ids in them would name other
/// locals in the function around a lambda.
pub fn dropProcBorrows(c: *cy.Chunk, proc: *const sema.Proc) void {
    c.ir.local_writes.items.len = @min(c.ir.local_writes.items.len, proc.local_writes_start);
    c.ir.borrow_roots.items.len = @min(c.ir.borrow_roots.items.len, proc.borrow_roots_start);
    c.ir.lent = proc.saved_lent;
    c.ir.lent_write = proc.saved_lent_write;
}

/// Restores the borrow counts that `sema_expr.semaCaptured` set aside, for the locals that the lambda `proc` captured a
/// copy of. Called when the locals of the lambda are gone, however the lambda ends (`popLambdaProc`, `dropLambdaProc`,
/// `sema.StackMark.restore`). Every borrow of a copy ended with those locals, so the counts that the captured locals
/// have now are dropped. Otherwise a local of the lambda that is removed without `unbindBorrowLocal` (the function
/// block of a body that ends with `return`) would stay counted.
pub fn restoreCaptureBorrows(c: *cy.Chunk, proc: *sema.Proc) void {
    for (proc.captures.items) |*info| {
        if (!info.borrows_set_aside) continue;
        const outer = &c.varStack.items[info.parent_var_idx];
        outer.active_borrows = info.outer_borrows;
        outer.active_ex_borrows = info.outer_ex_borrows;
        info.borrows_set_aside = false;
    }
}

pub fn pushLambdaProc(c: *cy.Chunk, func: *cy.Func) !sema.ProcId {
    return pushFuncProc(c, func);
}

/// Sets the context of the lambda whose proc was just pushed (`Proc.lambda_ctx`).
///
/// The context of a lambda inside another lambda is the same for each check of the outer one. It is made of the parent
/// context, the lambda, its signature (for a lambda that infers its result type, the parameters with `void`) and the
/// form of the result type. The types in the lambda follow from these, so a result type that was inferred in the
/// context is the result type in the next check too (`Chunk.infer_ret_memo`).
///
/// These lambdas get a new context each time:
/// - A lambda that is not inside a lambda. The same node can be checked with other types (a template instance, the
///   field default of a template type).
/// - A lambda that is checked in another place than the outer lambda (`LambdaAt`). It is in the field default of a
///   template type that is initialized in the outer lambda (another resolve context), or in a `#for` or a compile-time
///   `switch` case, whose captures have other values each time. A `#if` adds no compile-time locals, and which block it
///   takes follows from the context.
///
/// `form` is `declared_form` for a lambda that declares its result type or takes it from the target type.
pub fn setLambdaCtx(c: *cy.Chunk, node: *ast.Node, sig: *sema.FuncSig, form: u8) !void {
    const at = LambdaAt.take(c);
    const procs = c.semaProcs.items;
    var parent: u32 = 0;
    if (procs.len > 1 and std.meta.eql(procs[procs.len - 2].lambda_at, at)) {
        parent = procs[procs.len - 2].lambda_ctx;
    }
    c.proc().lambda_ctx = try lambdaCtx(c, parent, node, sig, form);
    c.proc().lambda_at = at;
    c.proc().lambda_sig = sig;
    c.proc().lambda_form = form;
}

/// Sets the context `ctx` again for the next check of a lambda whose result type is inferred. The lambda keeps its
/// context across the checks.
pub fn restoreLambdaCtx(c: *cy.Chunk, ctx: u32) void {
    c.proc().lambda_ctx = ctx;
    c.proc().lambda_at = LambdaAt.take(c);
}

fn lambdaCtx(c: *cy.Chunk, parent: u32, node: *ast.Node, sig: *sema.FuncSig, form: u8) !u32 {
    if (parent == 0) {
        c.lambda_ctx_next += 1;
        return c.lambda_ctx_next;
    }
    const res = try c.lambda_ctxs.getOrPut(c.alloc, .{
        .parent = parent,
        .node = node,
        .sig = sig,
        .form = form,
    });
    if (!res.found_existing) {
        c.lambda_ctx_next += 1;
        res.value_ptr.* = c.lambda_ctx_next;
    }
    return res.value_ptr.*;
}

pub const declared_form: u8 = 0xff;

pub const LambdaCtxKey = struct {
    parent: u32,
    node: *ast.Node,
    sig: *sema.FuncSig,
    form: u8,
};

/// The resolve context that a lambda is checked in and the number of compile-time locals in it.
pub const LambdaAt = struct {
    resolve_len: u32 = 0,
    ct_locals: u32 = 0,

    fn take(c: *cy.Chunk) LambdaAt {
        const len = c.resolve_stack.items.len;
        if (len == 0) return .{};
        return .{
            .resolve_len = @intCast(len),
            .ct_locals = @intCast(c.resolve_stack.items[len - 1].ct_locals.items.len),
        };
    }
};

pub fn pushFuncProc(c: *cy.Chunk, func: *cy.Func) !sema.ProcId {
    const stmt = try c.ir.newStmt(.funcBlock, @ptrCast(func.decl), undefined);
    try c.ir.func_blocks.append(c.alloc, stmt);
    const id = try pushProc(c, func);
    c.proc().ir = stmt;
    return id;
}

pub fn pushProc(self: *cy.Chunk, func: ?*cy.Func) !sema.ProcId {
    // The locals of pending operands belong to the proc that the operands are in. A lambda argument starts
    // another proc before its statement block is pushed.
    if (self.ir.seq_pending > 0) try sema_move.seqFlush(self);
    if (cy.Trace) {
        if (func) |func_| {
            const path = try cy.sym.newFuncName(self.sema, self.alloc, func_, .{});
            defer self.alloc.free(path);
            log.tracev("push func: {s}", .{path});
        }
    }
    var isStaticFuncBlock = false;
    var node: *ast.Node = undefined;
    if (func != null) {
        isStaticFuncBlock = func.?.isStatic();
        node = @ptrCast(func.?.decl);
    } else {
        node = @ptrCast(self.ast.root);
    }

    var new = sema.Proc.init(node, func, @intCast(self.semaBlocks.items.len), isStaticFuncBlock, @intCast(self.varStack.items.len));
    new.local_writes_start = self.ir.local_writes.items.len;
    new.borrow_roots_start = self.ir.borrow_roots.items.len;
    new.saved_lent = self.ir.lent;
    new.saved_lent_write = self.ir.lent_write;
    self.ir.lent = .empty;
    self.ir.lent_write = null;
    const idx = self.semaProcs.items.len;
    try self.semaProcs.append(self.alloc, new);
    self.cur_sema_proc = &self.semaProcs.items[idx];

    _ = try pushBlock(self, node);
    return @intCast(idx);
}

pub fn sema_discard(c: *cy.Chunk, expr: sema.ExprResult, node: *ast.Node) !void {
    _ = try c.ir.pushStmt(.discard, node, .{ .expr = expr.ir });
}

fn sema_call_partial_destruct_local(c: *cy.Chunk, local: *sema.Local, node: *ast.Node) !void {
    const ptr_t = try sema.getPtrType(c, local.decl_t);
    const local_v = try sema_expr.semaLocal(c, local.stack_idx, node);
    const addr = try sema_expr.semaAddressOf(c, local_v, ptr_t, node);
    const fields = c.proc().var_active_struct_fields.get(local.stack_idx).?;
    const layout = try sema_access.ensure_partial_struct_layout(c, fields);
    const dtor = try sema.get_partial_dtor(c, local.decl_t, layout, node);
    const arg = Argument.initPreResolved(node, addr);
    const call = try c.semaCallFunc2(dtor, &.{arg}, &.{}, node);
    _ = try c.ir.pushStmt(.discard, node, .{ .expr = call.ir });
}

fn semaDestructLocalCall(c: *cy.Chunk, local: *sema.Local, node: *ast.Node) !void {
    // Expanding the destructor can grow `varStack`, so `local` is not read after it.
    const type_ = local.decl_t;
    const id = local.stack_idx;
    return semaDestructLocalWith(c, id, type_, try sema.getDtorFunc(c, type_, node), node);
}

fn semaDestructLocalWith(c: *cy.Chunk, id: u32, type_: *cy.Type, dtor: *cy.Func, node: *ast.Node) !void {
    const ptr_t = try sema.getPtrType(c, type_);
    const local_v = try sema_expr.semaLocal(c, id, node);
    const addr = try sema_expr.semaAddressOf(c, local_v, ptr_t, node);
    const arg = Argument.initPreResolved(node, addr);
    const call = try c.semaCallFunc2(dtor, &.{arg}, &.{}, node);
    _ = try c.ir.pushStmt(.discard, node, .{ .expr = call.ir });
}

/// The type whose `@deinitObject` frees the box of the reference type `ref_t`. This is the child of `ref_t`, or `ref_t`
/// itself for a box of a `Func` or of a reference to a `Func` (N-109, `types.boxMarkedByRef`).
fn boxMark(ref_t: *cy.Type) *cy.Type {
    const child_t = ref_t.cast(.pointer).child_t;
    return if (cy.types.boxMarkedByRef(child_t)) ref_t else child_t;
}

fn semaReleaseLocal(c: *cy.Chunk, local: *sema.Local, optional: bool, type_: *cy.Type, node: *ast.Node) !void {
    // The type of the object of a `^Dyn[T]` is known only at runtime.
    const deinit_obj = if (type_.kind() == .ref_trait)
        c.sema.destruct_box_fn.?
    else
        try sema.getDeinitObjFunc(c, type_, node);

    try sema_expr.semaTraceNopFmt(c, "release: {s}", .{local.name()}, node);
    const stmt = try c.ir.pushStmt(.release, node, .{
        .reg = local.inner.local.id,
        .optional = optional,
        .deinit_obj = deinit_obj,
    });
    // The last release calls the object's destructor in this frame. A fiber can be cancelled inside its `@deinit`.
    // A destructor that runs no script code cannot suspend, so the release needs no site.
    if (sema_call.destructMayRunScript(c, type_, 0)) {
        try sema_call.semaCancelPad(c, @intFromPtr(stmt), node);
    }
}

/// `local` can be invalidated after this function returns.
pub fn semaDestructLocal(c: *cy.Chunk, local: *sema.Local, node: *ast.Node) !void {
    if (local.type != .local) {
        return;
    }
    const proc = c.proc();
    // The address that the destructor takes does not count as a borrow that an operand makes
    // (`sema_move.seqMayChange`). A cancel pad or the early return of a later operand can destruct the locals.
    const borrow_roots_len = c.ir.borrow_roots.items.len;
    defer c.ir.borrow_roots.items.len = borrow_roots_len;
    // A fiber cancelled inside this destructor must not destruct the local again.
    const saved_skip = c.cancel_pad_skip;
    const saved_skip_proc = c.cancel_pad_skip_proc;
    defer {
        c.cancel_pad_skip = saved_skip;
        c.cancel_pad_skip_proc = saved_skip_proc;
    }
    const items = c.varStack.items;
    if (@intFromPtr(local) >= @intFromPtr(items.ptr) and @intFromPtr(local) < @intFromPtr(items.ptr + items.len)) {
        c.cancel_pad_skip = local - items.ptr;
        c.cancel_pad_skip_proc = c.semaProcs.items.len;
    }

    // The caller destructs a param that it lends (`lendParams`).
    if (local.inner.local.isParam and local.inner.local.lent) return;

    if (!local.decl_t.isManaged()) {
        return;
    }

    try sema_expr.semaTraceNopFmt(c, "deinit: {s} {}", .{local.name(), local.stack_idx}, proc.node);

    switch (local.decl_t.id()) {
        bt.Str => {
            try semaDestructLocalCall(c, local, node);
        },
        else => {
            switch (local.decl_t.kind()) {
                .pointer => {
                    const pointer = local.decl_t.cast(.pointer);
                    if (pointer.ref) {
                        try semaReleaseLocal(c, local, false, boxMark(local.decl_t), node);
                    } else {
                        try semaDestructLocalCall(c, local, node);
                    }
                },
                .borrow_trait => {
                    try semaDestructLocalCall(c, local, node);
                },
                .ref_trait => {
                    try semaReleaseLocal(c, local, false, local.decl_t, node);
                },
                .func => {
                    try semaReleaseLocal(c, local, false, local.decl_t, node);
                },
                .option => {
                    const option = local.decl_t.cast(.option);
                    if (option.zero_union) {
                        if (option.child_t.isObjectLike()) {
                            if (option.child_t.isRefPointer()) {
                                try semaReleaseLocal(c, local, true, boxMark(option.child_t), node);
                            } else {
                                try semaReleaseLocal(c, local, true, option.child_t, node);
                            }
                        }
                    } else {
                        try semaDestructLocalCall(c, local, node);
                    }
                },
                .choice => {
                    try semaDestructLocalCall(c, local, node);
                },
                .result => {
                    try semaDestructLocalCall(c, local, node);
                },
                .struct_t => {
                    if (local.has_inactive_struct_fields) {
                        try sema_call_partial_destruct_local(c, local, node);
                    } else {
                        try semaDestructLocalCall(c, local, node);
                    }
                },
                .c_union => {
                },
                .vector => {
                    try semaDestructLocalCall(c, local, node);
                },
                .partial_vector => {
                    try semaDestructLocalCall(c, local, node);
                },
                else => {
                    std.debug.panic("TODO: {s}", .{local.decl_t.name()});
                },
            }
        },
    }
}

/// Ends the local that `res` reads (`@consume`). Only the custom `@deinit` of its own type is skipped: its members are
/// destructed, and a value of a type without a `@deinit` is destructed as usual. The local ends as by `move`, with the
/// same checks, because a borrow of a member would point to freed memory.
pub fn semaConsumeLocal(c: *cy.Chunk, res: sema.ExprResult, node: *ast.Node) !void {
    const id = res.data.value_local;
    const type_ = c.varStack.items[id].decl_t;
    if (!type_.isManaged() or !type_.sym().has_decl("@deinit")) {
        try semaDestructLocal(c, &c.varStack.items[id], node);
    } else if (hasManagedMember(type_)) {
        const borrow_roots_len = c.ir.borrow_roots.items.len;
        defer c.ir.borrow_roots.items.len = borrow_roots_len;
        // As in `semaDestructLocal`: a fiber cancelled inside this destructor must not destruct the local again.
        const saved_skip = c.cancel_pad_skip;
        const saved_skip_proc = c.cancel_pad_skip_proc;
        defer {
            c.cancel_pad_skip = saved_skip;
            c.cancel_pad_skip_proc = saved_skip_proc;
        }
        c.cancel_pad_skip = id;
        c.cancel_pad_skip_proc = c.semaProcs.items.len;
        try semaDestructLocalWith(c, @intCast(id), type_, try sema.getMembersDtorFunc(c, type_, node), node);
    }
    try sema_move.semaEndLocal(c, res, node);
}

fn hasManagedMember(type_: *cy.Type) bool {
    switch (type_.kind()) {
        .struct_t => {
            for (type_.cast(.struct_t).fields()) |field| {
                if (field.type.isManaged()) return true;
            }
        },
        .choice => {
            for (type_.cast(.choice).cases()) |case| {
                if (case.payload_t.isManaged()) return true;
            }
        },
        else => {},
    }
    return false;
}

pub fn semaDestructBlock(c: *cy.Chunk) !void {
    return semaDestructBlock2(c, c.block());
}

pub fn semaDestructBlock2(c: *cy.Chunk, b: *sema.Block) !void {
    return semaDestructBlock3(c, b, c.varStack.items.len);
}

/// Destructs the locals of `b` below `var_end`, from the youngest down.
pub fn semaDestructBlock3(c: *cy.Chunk, b: *sema.Block, var_end: usize) !void {
    const saved_end = c.cancel_pad_var_end;
    const saved_proc = c.cancel_pad_var_proc;
    defer {
        c.cancel_pad_var_end = saved_end;
        c.cancel_pad_var_proc = saved_proc;
    }
    const skip: ?usize = if (c.cancel_pad_skip_proc == c.semaProcs.items.len) c.cancel_pad_skip else null;
    var i: usize = var_end;
    while (i > b.varStart) {
        i -= 1;
        if (skip == i) continue;
        // A fiber that is cancelled inside this destructor must not destruct the local again (F-106).
        c.cancel_pad_var_end = i;
        c.cancel_pad_var_proc = c.semaProcs.items.len;
        try semaDestructLocal(c, &c.varStack.items[i], b.node);
    }
}

pub fn shouldGenMainScopeReleaseOps(c: *cy.Compiler) bool {
    return !c.vm.config.single_run and !c.vm.config.persist_main;
}

pub fn popBlock(c: *cy.Chunk) !cy.ir.StmtBlock {
    return popBlock2(c, true);
}

pub fn popBlock2(c: *cy.Chunk, destruct_locals: bool) !cy.ir.StmtBlock {
    const proc = c.proc();
    const b = c.block();
    // The constants of the block are out of scope.
    const block_idx = c.semaBlocks.items.len - 1;
    while (c.local_consts.items.len > 0 and c.local_consts.items[c.local_consts.items.len - 1].block >= block_idx) {
        c.local_consts.items.len -= 1;
    }

    // Execute destructors.
    var should_destruct = destruct_locals;
    if (should_destruct and proc.func == null and proc.block_depth == 1 and !shouldGenMainScopeReleaseOps(c.compiler)) {
        should_destruct = false;
    }
    // A block that ends with `return`, `break`, `continue` or a `never` call never reaches its end,
    // and those statements already destruct the locals they leave. Emitting destructors here would be dead code.
    if (!b.endReachable) {
        should_destruct = false;
    }
    if (should_destruct) {
        // try semaTraceNopFmt(c, "pop block destruct: {s}", .{@tagName(b.node.type())}, proc.node);
        cy.sema_alias.markDeinitLater(c, b.varStart);
        try semaDestructBlock(c);
    }

    // Restore `nameToVar` to previous sub-block state.
    if (proc.block_depth > 1) {
        // Remove dead vars.
        const varDecls = c.varStack.items[b.varStart..];
        for (varDecls) |*decl| {
            // Borrows held by the block's locals end here.
            sema_borrow.unbindBorrowLocal(c, decl);
            if (decl.type == .local and decl.inner.local.hidden) {
                continue;
            }
            const name = decl.namePtr[0..decl.nameLen];
            _ = proc.var_cache_entries.remove(name);
        }
        c.varStack.items.len = b.varStart;
        cy.sema_alias.dropHolds(c, b.varStart);

        // Restore shadowed vars.
        const varShadows = c.varShadowStack.items[b.varShadowStart..];
        for (varShadows) |shadow| {
            const name = shadow.namePtr[0..shadow.nameLen];
            try proc.var_cache_entries.putNoClobber(c.alloc, name, .{
                .type = .local,
                .data = .{ .local = .{
                    .varId = shadow.varId,
                    .blockId = shadow.blockId,
                }},
            });
        }
        c.varShadowStack.items.len = b.varShadowStart;
    }

    proc.block_depth -= 1;
    c.semaBlocks.items.len -= 1;

    return c.ir.popStmtBlock();
}

pub fn pushBlock(c: *cy.Chunk, node: *ast.Node) !usize {
    try c.ir.pushStmtBlock(c.alloc);
    c.proc().block_depth += 1;
    // try semaTraceNopFmt(c, "push block: {s}", .{@tagName(node.type())}, @ptrCast(node));
    const new = sema.Block.init(
        node,
        c.varStack.items.len,
        c.varShadowStack.items.len,
    );

    var new_ = new;
    new_.moves_start = @intCast(c.branch_moves.items.len);
    const idx = c.semaBlocks.items.len;
    try c.semaBlocks.append(c.alloc, new_);
    return idx;
}

fn pushMethodParamVars(c: *cy.Chunk, self_t: *cy.Type, func: *const cy.Func) !void {
    const curNode = c.curNode;
    defer c.curNode = curNode;

    const params = func.sig.params();

    const param_decls = func.decl.?.cast(.funcDecl).params.slice();
    try declareParam(c, param_decls[0], true, 0, self_t);

    var rt_param_idx: usize = 1;
    for (param_decls[1..]) |param_decl| {
        if (param_decl.template_param) {
            continue;
        }
        try declareParam(c, param_decl, false, rt_param_idx, params[rt_param_idx].get_type());
        rt_param_idx += 1;
    }
}

/// Declares the parameters of a method that a type got from a default method of `trait_t`. The declaration belongs to
/// the trait, so it has no receiver parameter. The receiver `&T` is a hidden parameter, and `self` is a local that
/// views it as `&Dyn[Trait]`. The body can therefore call the methods of the trait and nothing else of the type.
fn pushDefaultMethodParamVars(c: *cy.Chunk, rec_t: *cy.Type, func: *const cy.Func, trait_t: *cy.types.GenericTrait) !void {
    const curNode = c.curNode;
    defer c.curNode = curNode;

    const node: *ast.Node = func.decl.?;
    const params = func.sig.params();
    const param_decls = node.cast(.funcDecl).params.slice();

    const proc = c.proc();
    try checkLocalLimit(c, 0, node);
    const rec_id = try pushLocalVar(c, .local, "$self", rec_t, true);
    c.varStack.items[rec_id].inner = .{
        .local = .{
            .id = 0,
            .isParam = true,
            .hasInit = false,
            .declIrStart = undefined,
            .hidden = true,
        },
    };
    proc.numParams += 1;

    var rt_param_idx: usize = 1;
    for (param_decls) |param_decl| {
        try declareParam(c, param_decl, false, rt_param_idx, params[rt_param_idx].get_type());
        rt_param_idx += 1;
    }

    const dyn_sym = c.compiler.builtins_chunk.sym.getMod().getSym("Dyn").?;
    const dyn_t = (try cy.template.expand_template(c, dyn_sym.cast(.template), &.{c.sema.type_t}, &.{cy.Value.initType(&trait_t.base)})).getStaticType().?;
    const self_t = try sema.getBorrowType(c, dyn_t);
    try sema_type.checkDynReceivers(c, rec_t.cast(.borrow).child_t, trait_t, node);
    const rec = try sema_expr.semaLocal(c, rec_id, node);
    const loc = try c.ir.newExpr(.trait, self_t, node, .{
        .ref = rec.ir,
        .impl_t = rec_t.cast(.borrow).child_t,
        .trait_t = self_t,
        .generic_t = trait_t,
    });
    // `self` borrows the receiver, so what the body returns through it is what the `scope` receiver borrows
    // (`return self.fst()`, N-335).
    const self_v = try declareLocalInit(c, "self", self_t, sema.ExprResult.init(loc, self_t), node);
    // Only when the receiver is the `scope` parameter (`fn via() -> scope &It`), not another one (`scope o`).
    if (func.sig.scope_param_idx == 0) proc.default_self = self_v.id;
}

pub fn appendFuncParamVars(c: *cy.Chunk, ast_params: []const *ast.FuncParam, params: []const sema.FuncParam) !void {
    if (params.len > 0) {
        var rt_param_idx: usize = 0;
        for (ast_params) |param| {
            if (param.template_param) {
                continue;
            }
            try declareParam(c, param, false, rt_param_idx, params[rt_param_idx].get_type());
            rt_param_idx += 1;
        }
    }
    try lendParams(c, params);
}

/// Marks the parameters that the caller lends (`Type.lentByCaller`), after they are declared. A parameter that the
/// function replaces (`s = s.trim()`, `&&s`) is copied here instead and is owned like a local. A `move s` of a lent one
/// moves a copy (`sema_move.semaMove`), so that a move in a `#if` branch that is not compiled copies nothing. A
/// generator owns its parameters (`semaGeneratorPrologue`), and so does a `sink` parameter.
pub fn lendParams(c: *cy.Chunk, params: []const sema.FuncParam) !void {
    const proc = c.proc();
    const func = proc.func orelse return;
    if (func.info.generator) return;
    const node = proc.node;
    // All the lent parameters are marked before a copy is made: the copy is a call (`@copy`), whose cancel pad must not
    // destruct them.
    var replaced = false;
    for (0..proc.numParams) |i| {
        const id: sema.LocalId = @intCast(proc.varStart + i);
        const local = &c.varStack.items[id];
        if (local.type != .local or !local.decl_t.lentByCaller()) continue;
        if (i < params.len and params[i].sink) continue;
        const changes = if (local.decl_t.lentValue())
            sema_move.changesValue(.{ .name = local.name(), .t = local.decl_t }, node)
        else
            sema_move.replacesVar(local.name(), node);
        if (changes) {
            replaced = true;
            continue;
        }
        local.inner.local.lent = true;
        if (local.decl_t.lentValue()) c.ir.lent.set(local.inner.local.id);
    }
    if (!replaced) return;
    for (0..proc.numParams) |i| {
        const id: sema.LocalId = @intCast(proc.varStart + i);
        const local = c.varStack.items[id];
        if (local.type != .local or !local.decl_t.lentByCaller() or local.inner.local.lent) continue;
        if (i < params.len and params[i].sink) continue;
        // Owned from here, so the cancel pad of the copy destructs it.
        const copy = try sema_move.semaOwn(c, try sema_expr.semaLocal(c, id, node), node);
        _ = try c.ir.pushStmt(.set_local, node, .{
            .id = @intCast(c.varStack.items[id].inner.local.id),
            .right = copy.ir,
        });
    }
}

fn pushLocalVar(c: *cy.Chunk, _type: sema.LocalVarType, name: []const u8, declType: *cy.Type, hidden: bool) !sema.LocalId {
    const proc = c.proc();
    const id: u32 = @intCast(c.varStack.items.len);

    if (!hidden) {
        _ = try proc.var_cache_entries.put(c.alloc, name, .{
            .type = .local,
            .data = .{ .local = .{
                .varId = id,
                .blockId = @intCast(c.semaBlocks.items.len-1),
            }},
        });
    }
    if (c.compiler.record_refs and !hidden) {
        cy.refs.recordLocalDecl(c, name, declType);
    }
    if (c.moved_sites.count() > 0) _ = c.moved_sites.remove(id);
    // Forgets the moved members of a local of an ended block that had the same id (N-173).
    _ = proc.var_active_struct_fields.remove(id);
    try c.varStack.append(c.alloc, .{
        .decl_t = declType,
        .lifetime = sema.Lifetime.initBlock(@intCast(proc.block_depth)),
        .active_borrows = 0,
        .active_ex_borrows = 0,
        .parent_local = cy.NullId,
        .type = _type,
        .stack_idx = id,
        .namePtr = name.ptr,
        .nameLen = @intCast(name.len),
    });
    return id;
}

fn getVarPtr(self: *cy.Chunk, name: []const u8) ?*sema.Local {
    if (self.proc().var_cache_entries.get(name)) |varId| {
        return &self.vars.items[varId];
    } else return null;
}

/// Captures the parent local `parentVarId` in the lambda that is being checked. A reference `^T`, a `Func` or a borrow
/// `&T` is captured as it is. Any other local is copied: the lambda keeps a `^T` with the value that the local has when
/// the lambda is created. `NoCopy` values and borrow containers cannot be copied that way.
fn captureParentLocal(c: *cy.Chunk, name: []const u8, parentVarId: sema.LocalId, node: *ast.Node) !u32 {
    const decl_t = c.varStack.items[parentVarId].decl_t;
    if (decl_t.isObjectLike() or decl_t.kind() == .borrow) {
        // The mark of a borrow of a global or of a place behind a reference ends with the last use of the local, but
        // the lambda can run after it (`gg := &G`, then `fn(): take(&gg.xs[0])`, N-53).
        if (decl_t.kind() == .borrow and cy.sema_alias.holdsMark(c, parentVarId)) {
            return c.reportErrorFmt("A lambda cannot capture `{}`, which borrows a place that a global or a reference holds. The place is checked only until the last use of `{}`, but the lambda can run after it. Borrow the place inside the lambda.", &.{v(name), v(name)}, node);
        }
        return pushCapturedVar(c, name, parentVarId, decl_t, false);
    }
    if (decl_t.info.borrow_only or decl_t.info.no_copy) {
        const type_name = try c.sema.allocTypeName(decl_t);
        defer c.alloc.free(type_name);
        const why = if (decl_t.info.borrow_only) "holds borrows" else "cannot be copied (`NoCopy`)";
        if (c.vm.config.persist_main and c.semaProcs.items.len >= 2 and c.semaProcs.items[c.semaProcs.items.len - 2].func == null) {
            return c.reportErrorFmt("A lambda captures a copy of a local, but `{}` of the type `{}` {}. Declare it with `^T`. Inside a function, you can also borrow it before the lambda (`b := &{}`) and use `b` in the lambda.", &.{v(name), v(type_name), v(why), v(name)}, node);
        }
        return c.reportErrorFmt("A lambda captures a copy of a local, but `{}` of the type `{}` {}. Declare it with `^T`, or borrow it before the lambda (`b := &{}`) and use `b` in the lambda.", &.{v(name), v(type_name), v(why), v(name)}, node);
    }
    const box_t = try sema.getRefType(c, decl_t);
    return pushCapturedVar(c, name, parentVarId, box_t, true);
}

/// Whether `name` in the lambda that is being checked is, or would be, the copy of a parent local (`captureParentLocal`).
pub fn isCopyCapture(c: *cy.Chunk, name: []const u8) bool {
    const proc = c.proc();
    if (proc.var_cache_entries.get(name)) |entry| {
        if (entry.type != .capture) return false;
        return proc.captures.items[entry.data.capture].copy;
    }
    const id = parentLocalToCapture(c, name) orelse return false;
    const decl_t = c.varStack.items[id].decl_t;
    if (decl_t.isObjectLike() or decl_t.kind() == .borrow) return false;
    return !(decl_t.info.borrow_only or decl_t.info.no_copy);
}

/// The parent local that `name` would capture on its first read in the lambda that is being checked, which has not
/// captured it yet. This is the same lookup as in `lookupIdent2` and `lookupParentLocal`. Null where that lookup finds
/// no such local (a struct field's default value hides it, a static function block, a borrow that ended). The name then
/// means what it means there, such as a global.
fn parentLocalToCapture(c: *cy.Chunk, name: []const u8) ?sema.LocalId {
    if (c.semaProcs.items.len < 2 or c.proc().isStaticFuncBlock) return null;
    if (c.hide_locals_below) |below| {
        if (c.semaProcs.items.len -| below <= 1) return null;
    }
    const prev = c.semaProcs.items[c.semaProcs.items.len - 2];
    const entry = prev.var_cache_entries.get(name) orelse return null;
    if (entry.type != .local) return null;
    const local = c.varStack.items[entry.data.local.varId];
    if (local.borrow_ended or !local.isCapturable()) return null;
    return entry.data.local.varId;
}

/// The type of the local that `name` captures, or would capture, without a copy in the lambda that is being checked.
/// Such a local is a `^T`, a `Func` or a borrow (`captureParentLocal`). Null for any other name. The closure holds its
/// own copy of that value, so the lambda cannot assign it or borrow it as a variable: that would change only the
/// closure's copy.
pub fn sharedCaptureType(c: *cy.Chunk, name: []const u8) ?*cy.Type {
    const proc = c.proc();
    if (proc.var_cache_entries.get(name)) |entry| {
        if (entry.type != .capture) return null;
        const info = proc.captures.items[entry.data.capture];
        return if (info.copy) null else info.val_t;
    }
    const id = parentLocalToCapture(c, name) orelse return null;
    const decl_t = c.varStack.items[id].decl_t;
    if (decl_t.isObjectLike() or decl_t.kind() == .borrow) return decl_t;
    return null;
}

/// The compile error for an assignment to a local that the lambda captures without a copy (`sharedCaptureType`).
pub fn reportSharedCaptureAssign(c: *cy.Chunk, name: []const u8, val_t: *cy.Type, node: *ast.Node) anyerror {
    if (val_t.isRefPointer()) {
        return c.reportErrorFmt("Cannot assign to `{}` in the lambda. The lambda keeps its own copy of the reference `{}`, so the assignment would not change the local outside. Change the value that both share instead: `{}.* = v`.", &.{v(name), v(name), v(name)}, node);
    }
    if (val_t.kind() == .borrow) {
        return c.reportErrorFmt("Cannot assign to `{}` in the lambda. The lambda keeps its own copy of the borrow `{}`, so the assignment would not change the local outside. Change the place that it borrows instead: `{}.* = v`.", &.{v(name), v(name), v(name)}, node);
    }
    return c.reportErrorFmt("Cannot assign to `{}` in the lambda. The lambda keeps its own copy of `{}` from when it was created, so the assignment would not change the local outside. Declare it with `^T` to share it with the lambda.", &.{v(name), v(name)}, node);
}

/// The compile error for a borrow of the variable itself (`&n`, `&&n`) when the lambda captures the local without a
/// copy (`sharedCaptureType`). The closure does not keep the captured value in a place that a borrow can point to.
pub fn reportSharedCaptureBorrow(c: *cy.Chunk, name: []const u8, val_t: *cy.Type, node: *ast.Node) anyerror {
    if (val_t.isRefPointer() or val_t.kind() == .borrow) {
        const what = if (val_t.isRefPointer()) "reference" else "borrow";
        return c.reportErrorFmt("Cannot borrow `{}` itself in the lambda: it is the lambda's own copy of the {}. Borrow what it points to (`&{}.*`), or copy it into a local first (`m := {}`, then `&m`).", &.{v(name), v(what), v(name), v(name)}, node);
    }
    return c.reportErrorFmt("Cannot borrow `{}` itself in the lambda: it is the lambda's own copy of the value. Copy it into a local first (`m := {}`, then `&m`).", &.{v(name), v(name)}, node);
}

fn pushCapturedVar(c: *cy.Chunk, name: []const u8, parentVarId: sema.LocalId, val_t: *cy.Type, copy: bool) !u32 {
    const proc = c.proc();
    const capturedIdx: u8 = @intCast(proc.captures.items.len);
    try proc.captures.append(c.alloc, .{
        .parent_var_idx = parentVarId,
        .val_t = val_t,
        .copy = copy,
    });
    try proc.var_cache_entries.put(c.alloc, name, .{
        .type = .capture,
        .data = .{ .capture = capturedIdx },
    });
    return capturedIdx;
}

/// TODO: Use to mark visited syms from at least one parent. Would not be a full tree shake but can still skip some syms.
pub fn referenceSym(c: *cy.Chunk, sym: *Sym, node: *ast.Node) !void {
    _ = c;
    _ = sym;
    _ = node;
}

pub fn lookupSelfExpr(c: *cy.Chunk, node: *ast.Node) !sema.ExprResult {
    const self = (try lookupSelf(c, node)) orelse {
        return c.reportErrorFmt("`self` is only available in the body of a method.", &.{}, node);
    };
    if (self.capture) {
        const capture = try sema_expr.semaCaptured(c, self.id, node);
        return sema_move.semaOwn(c, capture, node);
    } else {
        return sema_expr.semaLocal(c, self.id, node);
    }
}

const LookupSelfResult = struct {
    id: u32,
    capture: bool,
};

pub fn lookupSelf(self: *cy.Chunk, node: *ast.Node) !?LookupSelfResult {
    const proc = self.proc();
    if (proc.var_cache_entries.get("self")) |varInfo| {
        if (varInfo.type == .capture) {
            return .{
                .id = varInfo.data.capture,
                .capture = true,
            };
        } else {
            return .{
                .id = varInfo.data.local.varId,
                .capture = false,
            };
        }
    }

    if (try lookupParentLocal(self, "self", node)) |res| {
        if (proc.isStaticFuncBlock) {
            // Cannot capture local before static function block.
            const funcName = proc.func.?.name();
            return self.reportErrorFmt("The static function `{}` cannot capture the local variable `self`. Only a lambda can capture local variables.", &.{v(funcName)}, self.curNode);
        }

        const id = try captureParentLocal(self, "self", res.varId, node);
        return LookupSelfResult{
            .id = id,
            .capture = true,
        };
    }
    return null;
}

/// A `const` declared in a block. `name` stands for the hidden module constant `sym` until the block ends.
pub const LocalConst = struct {
    name: []const u8,
    sym: *Sym,
    block: usize,
    proc: usize,
};

/// Declares `const Name = value` in a function body. The value is a constant of the module under a hidden name,
/// so it has the rules of a top-level constant: it is a compile-time value that is copied at each use, and it cannot
/// read a local.
pub fn declareLocalConst(c: *cy.Chunk, decl: *ast.ConstDecl) !void {
    const node: *ast.Node = @ptrCast(decl);
    if (decl.parent != null) {
        return c.reportErrorFmt("A constant in a function body cannot belong to a type. Declare it at the top level.", &.{}, node);
    }
    const name = decl.name.as_name();
    const block_idx = c.semaBlocks.items.len - 1;
    for (c.local_consts.items) |lc| {
        if (lc.block == block_idx and std.mem.eql(u8, lc.name, name)) {
            return c.reportErrorFmt("`{}` is already declared in this block.", &.{v(name)}, decl.name);
        }
    }
    if (c.proc().var_cache_entries.contains(name)) {
        return c.reportErrorFmt("`{}` is already a local variable.", &.{v(name)}, decl.name);
    }
    const sym = c.local_const_syms.get(node) orelse blk: {
        const hidden = try std.fmt.allocPrint(c.alloc, "{s}#{}", .{name, c.local_const_syms.count()});
        c.parser.ast.strs.append(c.alloc, hidden) catch |err| {
            c.alloc.free(hidden);
            return err;
        };
        const sym = try sema_resolve.reserveConst(c, @ptrCast(c.sym), hidden, decl);
        sym.getMetadata().private = true;
        try c.local_const_syms.put(c.alloc, node, sym);
        break :blk sym;
    };
    try c.local_const_scope.put(c.alloc, sym, .{ @intCast(localConstStart(c)), @intCast(c.local_consts.items.len) });
    try c.local_consts.append(c.alloc, .{
        .name = name,
        .sym = sym,
        .block = block_idx,
        .proc = c.semaProcs.items.len - 1,
    });
    // The value is evaluated here, where the locals declared before the constant are the ones that it could read
    // (`cte.localConstReadsLocal`). A local declared after it, or in a lambda that uses it, does not hide a top-level
    // constant that it reads.
    try sema_resolve.resolveConst(c, sym.cast(.const_));
}

/// The index of the first of `local_consts` that the current function sees. A function body that is analyzed in the
/// middle of another one (a template instance) does not see the constants of the other one. A lambda sees the constants
/// around it.
fn localConstStart(c: *cy.Chunk) usize {
    if (c.semaProcs.items.len == 0) return c.local_consts.items.len;
    var first_proc: usize = c.semaProcs.items.len - 1;
    while (first_proc > 0 and !c.semaProcs.items[first_proc].isStaticFuncBlock) {
        first_proc -= 1;
    }
    var i = c.local_consts.items.len;
    while (i > 0 and c.local_consts.items[i - 1].proc >= first_proc) {
        i -= 1;
    }
    return i;
}

/// The local constant that `name` stands for, or null. `sema_resolve.getResolvedName` asks for it before it looks at
/// the symbols of the module.
/// - `ctx_sym` is the local constant whose value is resolved. The value sees the constants declared before it.
/// - `ctx_func` is the function whose names are resolved. Its body sees the constants of its blocks. Only the function
///   being analyzed, or a lambda in it, sees them. The signature of another function that the body resolves does not
///   see them.
/// - Without either, the names are those of the main script.
pub fn lookupLocalConst(c: *cy.Chunk, ctx_sym: ?*Sym, ctx_func: ?*cy.Func, name: []const u8) ?*Sym {
    var start: usize = undefined;
    var end: usize = undefined;
    if (ctx_sym) |sym| {
        const scope = c.local_const_scope.get(sym) orelse return null;
        start, end = .{ scope[0], @min(scope[1], c.local_consts.items.len) };
    } else {
        if (c.semaProcs.items.len == 0) return null;
        start, end = .{ localConstStart(c), c.local_consts.items.len };
        if (start == end) return null;
        const first_proc = c.local_consts.items[start].proc;
        var in_chain = false;
        for (c.semaProcs.items[first_proc..]) |proc| {
            if (proc.func == ctx_func) in_chain = true;
        }
        if (!in_chain) return null;
    }
    var i = end;
    while (i > start) {
        i -= 1;
        const lc = c.local_consts.items[i];
        if (std.mem.eql(u8, lc.name, name)) return lc.sym;
    }
    return null;
}

pub const LookupIdentResult = union(enum) {
    static: *Sym,
    ct_value: cy.TypeValue,
    ct_var: *sema_resolve.CtParam,

    capture: u32,

    /// Local, parent local alias, or parent object member alias.
    local: sema.LocalId,
};

/// Static var lookup is skipped for callExpr since there is a chance it can fail on a
/// symbol with overloaded signatures.
pub fn lookupIdent(self: *cy.Chunk, name: []const u8, node: *ast.Node) !LookupIdentResult {
    const res = try lookupIdent2(self, name, node);
    switch (res) {
        .local => |id| {
            if (self.varStack.items[id].scope_block) cy.sema_stmt.countScopeNameUse(self, id, false);
        },
        .capture => |idx| {
            // A lambda that names `s` can use it in any way.
            const parent_id = self.proc().captures.items[idx].parent_var_idx;
            if (self.varStack.items[parent_id].scope_block) cy.sema_stmt.countScopeNameUse(self, parent_id, true);
        },
        else => {},
    }
    if (self.compiler.record_refs) {
        switch (res) {
            .local => |id| {
                const local = &self.varStack.items[id];
                cy.refs.recordLocalUse(self, node, local.decl_t, local.namePtr[0..local.nameLen]);
            },
            .capture => |idx| {
                // A use in a lambda is a use of the local that it captures.
                const parent_id = self.proc().captures.items[idx].parent_var_idx;
                const local = &self.varStack.items[parent_id];
                cy.refs.recordLocalUse(self, node, local.decl_t, local.namePtr[0..local.nameLen]);
            },
            .static => |sym| cy.refs.recordSym(self, node, name, sym),
            else => {},
        }
    }
    return res;
}

/// Reports a use of a local whose borrow has ended. `endBorrowsAfter` ended it because it found no later statement that
/// names the local, so reaching this error is a compiler bug.
fn reportBorrowEnded(c: *cy.Chunk, name: []const u8, node: *ast.Node) anyerror {
    return c.reportErrorFmt("Internal error: the borrow of `{}` was ended before this use.", &.{v(name)}, node);
}

pub fn lookupIdent2(self: *cy.Chunk, name: []const u8, node: *ast.Node) !LookupIdentResult {
    if (self.semaProcs.items.len == 0) {
        return (try lookupStaticIdent2(self, name, node)) orelse {
            return self.reportErrorFmt("Cannot find the symbol `{}`.", &.{v(name)}, node);
        };
    }

    const proc = self.proc();
    // A struct field's default value sees the names of the struct's module, not the locals of the code that
    // writes the literal. A lambda in the default value still sees its own locals.
    const hidden_depth = if (self.hide_locals_below) |below| self.semaProcs.items.len -| below else std.math.maxInt(usize);
    if (hidden_depth == 0) {
        return lookupStaticIdentOrFail(self, name, node);
    }
    if (proc.var_cache_entries.get(name)) |varInfo| {
        switch (varInfo.type) {
            .local => {
                const data = varInfo.data.local;
                if (self.varStack.items[data.varId].borrow_ended) return reportBorrowEnded(self, name, node);
                return LookupIdentResult{
                    .local = data.varId,
                };
            },
            .capture => {
                return LookupIdentResult{
                    .capture = varInfo.data.capture,
                };
            },
        }
    }

    if (if (hidden_depth > 1) try lookupParentLocal(self, name, node) else null) |res| {
        if (proc.isStaticFuncBlock) {
            // Cannot capture local before static function block.
            const funcName = proc.func.?.name();
            return self.reportErrorFmt("Cannot capture the local variable `{}` in the static function `{}`. Only a lambda can capture local variables.", &.{v(name), v(funcName)}, self.curNode);
        }

        const id = try captureParentLocal(self, name, res.varId, node);
        return LookupIdentResult{
            .capture = id,
        };
    }

    if (try lookupStaticIdent2(self, name, node)) |res| {
        return res;
    }

    if (self.cur_sema_proc.isMethodBlock) {
        const base_t = self.cur_sema_proc.func.?.sig.params()[0].get_type().getBaseType();
        if (base_t.sym().getMod().getSym(name)) |sym| {
            if (sym.type == .field) {
                return self.reportErrorFmt("A field needs `$` or `self.` before its name: write `${}` or `self.{}`.", &.{v(name), v(name)}, node);
            }
        }
    }
    // A main local that an earlier eval of the session moved is no longer carried over.
    if (self.compiler.moved_main_locals.contains(name)) {
        return self.reportErrorFmt("`{}` was moved by an earlier input. Declare it again with `{} := ...` to use the name.", &.{v(name), v(name)}, node);
    }
    if (self.assign_left == node) {
        return self.reportErrorFmt("Undeclared variable `{}`. To declare a new variable, write `{} := ...`.", &.{v(name), v(name)}, node);
    }
    return self.reportErrorFmt("Undeclared variable `{}`.", &.{v(name)}, node);
}

/// Whether `name` is a local of the function that is being checked, or of a function around a lambda in it. The locals
/// that `hide_locals_below` hides (in a struct field's default value) are not.
pub fn namesLocal(c: *cy.Chunk, name: []const u8) bool {
    const start = c.hide_locals_below orelse 0;
    var i = c.semaProcs.items.len;
    while (i > start) {
        i -= 1;
        const proc = &c.semaProcs.items[i];
        if (proc.var_cache_entries.contains(name)) return true;
        if (proc.isStaticFuncBlock) break;
    }
    return false;
}

/// Whether a compile-time evaluation reads names as the body that is being checked: its resolve context is the function
/// of a proc on the stack, or the main block. A runtime local then hides a symbol of the same name, as `lookupIdent2`
/// finds it first (N-304). A template, a type or a constant that is resolved meanwhile has its own context, and so
/// does a function that runs at compile time (`is_inline_eval`), whose locals are compile-time ones.
pub fn ctSeesBodyLocals(c: *cy.Chunk) bool {
    if (c.semaProcs.items.len == 0 or c.resolve_stack.items.len == 0) return false;
    const ctx = c.resolve_stack.items[c.resolve_stack.items.len - 1];
    if (ctx.chunk != c or ctx.is_inline_eval) return false;
    switch (ctx.type) {
        .chunk => return true,
        .func => {
            for (c.semaProcs.items) |proc| {
                if (proc.func == ctx.data.func) return true;
            }
            return false;
        },
        .sym => return false,
    }
}

pub fn lookupStaticIdent(c: *cy.Chunk, name: []const u8, node: *ast.Node) !?LookupIdentResult {
    const res = try lookupStaticIdent2(c, name, node);
    if (c.compiler.record_refs) {
        if (res) |found| {
            if (found == .static) cy.refs.recordSym(c, node, name, found.static);
        }
    }
    return res;
}

fn lookupStaticIdentOrFail(c: *cy.Chunk, name: []const u8, node: *ast.Node) !LookupIdentResult {
    return (try lookupStaticIdent2(c, name, node)) orelse {
        return c.reportErrorFmt("Undeclared variable `{}`.", &.{v(name)}, node);
    };
}

fn lookupStaticIdent2(c: *cy.Chunk, name: []const u8, node: *ast.Node) !?LookupIdentResult {
    const res = (try sema_resolve.getResolvedName(c, name, node)) orelse {
        return null;
    };
    switch (res.type) {
        .sym => {
            return LookupIdentResult{ .static = res.data.sym };
        },
        .ct_value => {
            return LookupIdentResult{ .ct_value = res.data.ct_value };
        },
        .ct_var => {
            return LookupIdentResult{ .ct_var = res.data.ct_var };
        },
    }
}

const LookupParentLocalResult = struct {
    varId: sema.LocalId,
    blockIdx: u32,
};

fn lookupParentLocal(c: *cy.Chunk, name: []const u8, node: *ast.Node) !?LookupParentLocalResult {
    // Only check one block above.
    if (c.semaBlockDepth() > 1) {
        const prev = c.semaProcs.items[c.semaProcs.items.len - 2];
        if (prev.var_cache_entries.get(name)) |varInfo| {
            switch (varInfo.type) {
                .local => {
                    const data = varInfo.data.local;
                    const svar = c.varStack.items[data.varId];
                    if (svar.borrow_ended) return reportBorrowEnded(c, name, node);
                    if (svar.isCapturable()) {
                        return .{
                            .varId = data.varId,
                            .blockIdx = @intCast(c.semaProcs.items.len - 2),
                        };
                    }
                    if (svar.type == .local and !svar.decl_t.isObjectLike()) {
                        const type_name = try c.sema.allocTypeName(svar.decl_t);
                        defer c.alloc.free(type_name);
                        return c.reportErrorFmt("Only a value behind a reference can be captured here, found `{}`.", &.{v(type_name)}, node);
                    }
                },
                .capture => {},
            }
        }
    }
    return null;
}

const VarResult = struct {
    id: sema.LocalId,
    fromParentBlock: bool,
};

/// Ends the lambda that is being checked and returns its value. A pinned closure keeps its captured values without a
/// reference (`Heap.allocClosure`), so the result then borrows from the captured local that goes out of scope first
/// (`shorterOwner`).
pub fn popLambdaProc(c: *cy.Chunk) !sema.ExprResult {
    const proc = c.proc();
    const params = c.getProcParams(proc);
    
    // This is a copy, because `popProc` reads the captures of the proc to restore the borrows that `semaCaptured` set
    // aside (`restoreCaptureBorrows`).
    const captures = try c.alloc.dupe(sema.CaptureInfo, proc.captures.items);
    // The copy is also freed when the function ends with an error
    // ('A path through this function ends without a `return`. ...').
    defer c.alloc.free(captures);
    try procPrologue(c);
    const stmtBlock = try popProc(c);

    const ir_params = try c.ir.allocArray(ir.FuncParam, params.len);
    for (params, 0..) |param, i| {
        ir_params[i] = .{
            .reg = param.inner.local.id,
            .namePtr = param.namePtr,
            .nameLen = param.nameLen,
            .declType = param.decl_t,
        };
    }

    var captures_data: []u8 = &.{};
    var copies: []?*ir.Expr = &.{};
    var type_: *cy.Type = undefined;
    var captures_scope_locals = false;
    var owner: ?sema.LocalId = null;
    if (captures.len > 0) {
        c.last_closure = proc.node;
        c.last_closure_capture = c.varStack.items[captures[0].parent_var_idx].name();
        c.last_closure_pin_func = false;
        captures_data = try c.ir.allocArray(u8, captures.len);
        copies = try c.ir.allocArray(?*ir.Expr, captures.len);
        for (captures, 0..) |info, i| {
            const pId = info.parent_var_idx;
            const pvar = c.varStack.items[pId];
            captures_data[i] = pvar.inner.local.id;
            copies[i] = null;
            if (info.copy) {
                // The value of the local now, in a new `^T` that only the closure holds.
                const local = try sema_expr.semaLocal(c, pId, proc.node);
                const copy = try sema_expr.sema_copy(c, local, proc.node);
                copies[i] = try c.ir.newExpr(.lift, info.val_t, proc.node, .{ .child = copy.ir });
                _ = try sema.getDeinitObjFunc(c, pvar.decl_t, proc.node);
                // `spawn` can send the closure (`project_closure_send.md`).
                try sema.noteDynObj(c, pvar.decl_t, proc.node);
                continue;
            }
            // The function that gets the closure can use the borrow that it holds.
            if (!ir.isPlainType(info.val_t)) {
                try c.ir.noteBorrow(.{ .id = pvar.inner.local.id, .read = true });
            }
            // A `^T` and a `Func` are heap objects that the closure retains, like a copy. A borrow and an
            // `OpaqueFunc` (which can hold borrows) pin the closure to this frame.
            const shared = info.val_t.isRefPointer() or (info.val_t.kind() == .func and !info.val_t.cast(.func).opaque_);
            if (shared) {
                // The object that the closure holds: the box, marked as `boxMark` says, or the function object.
                const obj_t = if (info.val_t.isRefPointer()) boxMark(info.val_t) else info.val_t;
                try sema.noteDynObj(c, obj_t, proc.node);
            }
            if (!shared and !captures_scope_locals) {
                captures_scope_locals = true;
                c.last_closure_capture = pvar.name();
                c.last_closure_pin_func = info.val_t.kind() == .func;
            }
            try sema_borrow.noteBorrowLocal(c, pId, proc.node);
            owner = sema_borrow.shorterOwner(c, owner, sema_borrow.borrowOwnerOf(c, pId));
        }
        if (captures_scope_locals and captures.len > cy.heap.max_pinned_owned) {
            for (captures[cy.heap.max_pinned_owned..]) |info| {
                if (info.copy) {
                    return c.reportErrorFmt("A lambda that captures a borrow can keep copies only of its first {} captured locals.", &.{v(cy.heap.max_pinned_owned)}, proc.node);
                }
            }
        }
        const funcptr_t = try sema.getFuncPtrType(c, proc.func.?.sig);
        if (captures_scope_locals) {
            type_ = try sema.getOpaqueFuncType(c, funcptr_t);
        } else {
            type_ = try sema.getFuncType(c, funcptr_t);
        }
    } else {
        type_ = try sema.getFuncPtrType(c, proc.func.?.sig);
    }

    proc.ir.cast(.funcBlock).* = .{
        .func = proc.func.?,
        .bodyHead = stmtBlock.first,
        .parentType = null,
        .params = ir_params.ptr,
    };

    proc.func.?.info.emitted = true;
    proc.func.?.info.escaped = true;
    proc.func.?.data = .{ .userLambda = .{
        .func_block_ir = proc.ir,
        .is_closure = captures.len > 0,
    }};
    const expr = try c.ir.newExpr(.lambda, type_, proc.node, .{
        .func = proc.func.?,
        .numCaptures = @as(u8, @intCast(captures.len)),
        .captures = captures_data.ptr,
        .copies = copies.ptr,
        .pinned_closure = captures_scope_locals,
    });
    var res = sema.ExprResult.initOwned(expr);
    if (captures_scope_locals) {
        res.data.value.parent_local = owner;
    }
    return res;
}

/// The lengths of the lists that a lambda adds to while it is checked. `dropLambdaProc` goes back to them. The mark is
/// taken before `Chunk.addUserLambda`.
pub const LambdaMark = struct {
    funcs: usize,
    func_blocks: usize,
    ref_lens: [cy.compiler.refListNames.len]usize,

    pub fn take(c: *cy.Chunk) LambdaMark {
        return .{
            .funcs = c.funcs.items.len,
            .func_blocks = c.ir.func_blocks.items.len,
            .ref_lens = c.compiler.refLens(),
        };
    }
};

/// Drops the lambda that is being checked. Call this instead of `popLambdaProc`. No code is generated for the lambda or
/// for a lambda inside it. The `Func` of each of them moves from `Chunk.funcs` to `Chunk.dropped_funcs`, so that code
/// generation, the global initializer check and the symbol info do not see a function without a body.
/// A function that a template expanded to for the body stays, because it is an instance of its template.
/// The symbol info that the body recorded (`refs.zig`) is dropped too, because the body is checked again for the
/// next overload, or once more to report its error.
pub fn dropLambdaProc(c: *cy.Chunk, mark: LambdaMark) !void {
    _ = try popProc(c);
    try dropLambdas(c, mark);
}

/// Like `dropLambdaProc`, for lambdas that are checked to their end (`popLambdaProc`). Such a lambda is the argument of
/// an overload that infers template parameters, and its type does not have the form of the parameter
/// (`sema_func.matchTemplateArg`). The expression of the lambda is not used.
pub fn dropLambdas(c: *cy.Chunk, mark: LambdaMark) !void {
    c.ir.func_blocks.items.len = mark.func_blocks;

    try c.dropped_funcs.ensureUnusedCapacity(c.alloc, c.funcs.items.len - mark.funcs);
    var kept = mark.funcs;
    for (c.funcs.items[mark.funcs..]) |func| {
        if (func.type == .userLambda) {
            c.dropped_funcs.appendAssumeCapacity(func);
        } else {
            c.funcs.items[kept] = func;
            kept += 1;
        }
    }
    c.funcs.items.len = kept;

    c.compiler.truncateRefs(mark.ref_lens);
}

/// Whether the block of the current function reaches its end without a `return` that its return type needs
/// (`procPrologue` reports 'A path through this function ends without a `return`. ...').
pub fn missingReturn(c: *cy.Chunk) bool {
    const proc = c.proc();
    if (!c.block().endReachable) return false;
    if (proc.func != null and proc.func.?.info.generator) return false;
    const ret_t = proc.getReturnType(c.sema);
    return !(ret_t.id() == bt.Void or (ret_t.kind() == .result and ret_t.cast(.result).child_t.id() == bt.Void));
}

pub fn procPrologue(c: *cy.Chunk) !void {
    const proc = c.proc();

    if (c.block().endReachable) {
        if (proc.func != null and proc.func.?.info.generator) {
            try sema_stmt.semaGeneratorEnd(c, proc.node);
        } else {
            const ret_t = proc.getReturnType(c.sema);
            if (ret_t.id() == bt.Void or (ret_t.kind() == .result and ret_t.cast(.result).child_t.id() == bt.Void)) {
                _ = try sema_stmt.semaReturn(c, proc.node);
            } else {
                return c.reportError("A path through this function ends without a `return`. Return a value on every path.", proc.node);
            }
        }
    }
}

pub fn popFuncBlock(c: *cy.Chunk) !void {
    const proc = c.proc();

    // Insert a trap instruction to catch missing returns.
    // Could mean the function prologue wasn't emitted or bad reachable analysis.
    if (cy.Trace) {
        _ = try c.ir.pushStmt(.trap, proc.node, .{});
    }

    const params = c.getProcParams(proc);
    const stmtBlock = try popProc(c);

    const ir_params = try c.ir.allocArray(ir.FuncParam, params.len);
    for (params, 0..) |param, i| {
        ir_params[i] = .{
            .reg = param.inner.local.id,
            .namePtr = param.namePtr,
            .nameLen = param.nameLen,
            .declType = param.decl_t,
        };
    }

    const func = proc.func.?;
    const parentType: ?*cy.Type = if (func.isMethod()) params[0].decl_t else null;

    // Patch `pushFuncBlock` with maxLocals and param copies.
    proc.ir.cast(.funcBlock).* = .{
        .func = proc.func.?,
        .bodyHead = stmtBlock.first,
        .parentType = parentType,
        .params = ir_params.ptr,
    };

    func.info.emitted = true;
    func.info.body_failed = false;

    if (func.type == .userFunc) {
        func.data.userFunc.loc = proc.ir;
    } else if (func.type == .extern_) {
        func.data.extern_.ir = proc.ir.cast(.funcBlock);
    } else {
        @panic("unexpected");
    }
}
