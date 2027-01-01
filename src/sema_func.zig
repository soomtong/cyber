const std = @import("std");
const cy = @import("cyber.zig");
const C = @import("capi.zig");
const bt = cy.types.BuiltinTypes;
const ast = cy.ast;
const sema = cy.sema;
const sema_borrow = cy.sema_borrow;
const sema_call = cy.sema_call;
const sema_expr = cy.sema_expr;
const sema_hint = cy.sema_hint;
const sema_lit = cy.sema_lit;
const sema_local = cy.sema_local;
const sema_move = cy.sema_move;
const sema_resolve = cy.sema_resolve;
const sema_type = cy.sema_type;
const cte = cy.cte;
const log = cy.log.scoped(.sema_func);
const fmt = cy.fmt;
const v = fmt.v;
const ir = cy.ir;
const Value = cy.Value;

const FuncResultKind = enum(u8) {
    rt,
    rt_sema,
    ct,

    // NOTE: See if most functions can return the final ExprResult to avoid bubbling up args. Try to remove `rt`, `rt_sema`.
    expr_res,
};

pub const FuncSymResult = struct {
    func: *cy.Func,
    kind: FuncResultKind,
    data: FuncResultUnion,
};

const FuncResultUnion = union {
    rt: struct {
        args: [*]*ir.Expr,
        nargs: u32,
        ret_parent_scope_local: ?u32,
    },
    expr_res: sema.ExprResult,
    ct: sema.ExprResult,
};

const FuncSigCtResult = struct {
    arg_start: usize,
    argt_start: usize,
};

pub const FuncResult = struct {
    func: *cy.Func,
    kind: FuncResultKind,
    data: FuncResultUnion,
};

const ArgType = enum {
    standard,
    receiver,
    pre_resolved,
    /// An argument analyzed once without a target (`checkAmbiguousCall`): each candidate only fits the result to its
    /// parameter.
    probe_resolved,
    /// A call argument of an overloaded compile-time call (`ctOnceArgs`). The first concrete candidate that matches it
    /// evaluates it, and the others fit that value (N-274).
    ct_once,
    skip,
};

const ResolvedArgType = enum {
    null,
    rt,
    template,
    ct,
    incompat,
};

pub const Argument = struct {
    type: ArgType,

    /// This is wasteful since only pre_resolved uses `data`.
    /// The resolved arg result is stored together to avoid building two lists.
    data: union {
        pre_resolved: sema.ExprResult,
        receiver: sema.ExprResult,
        once: *CtOnceSlot,
    },
    resolve_t: ResolvedArgType,
    res: union {
        rt: sema.ExprResult,
        ct: cy.TypeValue,
        template: cy.TypeValue,
        incompat: void,
    },
    node: *ast.Node,

    pub fn init(node: *ast.Node) Argument {
        return .{ .type = .standard, .data = undefined, .resolve_t = .null, .res = undefined, .node = node };
    }

    pub fn initPreResolved(node: *ast.Node, res: sema.ExprResult) Argument {
        return .{
            .type = .pre_resolved,
            .data = .{ .pre_resolved = res },
            .resolve_t = .null,
            .res = undefined,
            .node = node,
        };
    }

    pub fn initReceiver(node: *ast.Node, res: sema.ExprResult) Argument {
        return .{
            .type = .receiver,
            .data = .{ .receiver = res },
            .resolve_t = .null,
            .res = undefined,
            .node = node,
        };
    }
};

const MatchGenericFuncCtResult = struct {
    func: *cy.Func,
    res: sema.ExprResult,
};

/// Matches a compile-time call of the function template and evaluates it. With `overloaded`, an argument that the
/// template cannot take returns null with `match_err.rematch` (see `matchTemplateArgCt`), so the call tries the next
/// overload.
pub fn matchGenericFuncCt(c: *cy.Chunk, template: *cy.sym.FuncTemplate,
    pre_args: []const Argument, end_args: []const *ast.Node, cstr: cte.CallCstr, overloaded: bool,
    match_err: *FuncMatchError, node: *ast.Node) !?MatchGenericFuncCtResult {
    _ = cstr;

    try sema_resolve.ensureResolvedFuncTemplate(c, template);

    const nargs = pre_args.len + end_args.len;
    
    if (template.func_params.len != nargs) {
        match_err.* = FuncMatchError.init(undefined, 0, undefined);
        return null;
    }

    // Prepare template context.
    try sema_resolve.pushSymResolveContext(c, @ptrCast(template), node);
    var template_ctx = sema_resolve.saveResolveContext(c);
    template_ctx.has_ct_params = true;
    defer template_ctx.deinit(c);

    const arg_start = c.valueStack.items.len;
    const argt_start = c.typeStack.items.len;

    // First reserve the ct args since the upper bound is known.
    try c.valueStack.resize(c.alloc, arg_start + nargs);
    try c.typeStack.resize(c.alloc, argt_start + nargs);

    var arg_idx: u32 = 0;
    // The callee owns the arguments once it is called, like in `matchFuncCt`. It binds them as compile-time
    // params and destructs them when its block ends. Destructing them here as well would free a string argument
    // twice (`fn f(x %T)` evaluated with `'abc'`, F-112).
    var called = false;
    var evaluated = false;
    // The arguments that are a copy of a receiver's value (`matchTemplateArgCt`). A host function leaves them too.
    var receiver_copy = std.bit_set.Integer(256).empty;
    defer {
        if (!evaluated) {
            // The candidate stopped before the call: each argument is a value of its own, as in `matchFuncSigCt`.
            // Destructing only the references leaked a struct when a later argument did not match (N-311).
            for (0..arg_idx) |i| {
                c.heap.destructValue2(c.typeStack.items[argt_start + i], c.valueStack.items[arg_start + i]);
            }
        } else if (!called) {
            for (0..arg_idx) |i| {
                const arg = c.valueStack.items[arg_start + i];
                const arg_t = c.typeStack.items[argt_start + i];

                // Only reference args are owned by the callsite, and the copy of a receiver.
                if (arg_t.isObjectLike() or receiver_copy.isSet(i)) {
                    c.heap.destructValue2(arg_t, arg);
                }
            }
        }
        c.valueStack.items.len = arg_start;
        c.typeStack.items.len = argt_start;
    }

    const params = template.sig.params();
    for (0..nargs) |i| {
        var arg: Argument = undefined;
        if (i < pre_args.len) {
            arg = pre_args[i];
        } else {
            arg = Argument.init(end_args[i - pre_args.len]);
        }
        const final_arg = try matchTemplateArgCt(c, params[i], arg, template, &template_ctx, i, overloaded);
        if (final_arg.resolve_t == .ct) {
            c.valueStack.items[arg_start + arg_idx] = final_arg.res.ct.value;
            c.typeStack.items[argt_start + arg_idx] = final_arg.res.ct.type;
            if (arg.type == .receiver and arg.data.receiver.type.id() == final_arg.res.ct.type.id()) receiver_copy.set(arg_idx);
            arg_idx += 1;
        } else if (final_arg.resolve_t == .template) {
            const name = template.func_params[i].name_type.as_name();
            try template_ctx.initCtParam(c.alloc, name, final_arg.res.template);
        } else if (final_arg.resolve_t == .incompat) {
            // Only for an overload.
            match_err.* = FuncMatchError.init(params[i], i + 1, c.sema.void_t);
            match_err.rematch = true;
            return null;
        }
    }

    const gen_func = try genFunc(c, template, &template_ctx, node);

    const ct_args = c.valueStack.items[arg_start..arg_start+arg_idx];
    // Only a function with a body binds the arguments. A function that the host evaluates reads them and
    // leaves them to the callsite.
    called = gen_func.type == .userFunc and gen_func.data.userFunc.eval == null;
    evaluated = true;
    const res = try cte.evalCall(c, gen_func, ct_args, node);
    return .{
        .func = gen_func,
        .res = res,
    };
}

const MatchGenericFuncRt = struct {
    func: *cy.Func,
    nargs: usize,
    ret_parent_scope_local: ?u32,
};

pub fn matchGenericFuncRt(c: *cy.Chunk, func: *cy.Func,
    pre_args: []const Argument, end_args: []const *ast.Node, args: []*ir.Expr,
    overloaded: bool, match_err: *FuncMatchError, node: *ast.Node) !?MatchGenericFuncRt {

    const template = func.data.generic;

    try sema_resolve.ensureResolvedFuncTemplate(c, template);

    const nargs = pre_args.len + end_args.len;
    
    if (template.func_params.len != nargs) {
        match_err.* = FuncMatchError.init(undefined, 0, undefined);
        return null;
    }

    // Prepare template context.
    try sema_resolve.pushFuncResolveContext(c, func, node);
    var template_ctx = sema_resolve.saveResolveContext(c);
    template_ctx.has_ct_params = true;
    defer template_ctx.deinit(c);

    var arg_idx: u32 = 0;
    var borrows: ArgBorrows = undefined;
    try borrows.init(c, nargs);
    defer borrows.deinit(c);
    const prev_call = c.call_arg_borrows_call;
    c.call_arg_borrows_call = c.call_arg_borrows.items.len;
    defer c.call_arg_borrows_call = prev_call;

    // An argument is evaluated before a statement that a later argument adds (`sema_move.seqFlush`).
    const seq_start = c.seq_pending.items.len;
    defer sema_move.seqPop(c, seq_start);

    const params = template.sig.params();
    var place_rec = false;
    for (0..nargs) |i| {
        var arg: Argument = undefined;
        if (i < pre_args.len) {
            arg = pre_args[i];
        } else {
            arg = Argument.init(end_args[i - pre_args.len]);
        }
        const pending_start: u32 = @intCast(c.borrow_pending.items.len);
        const final_arg = try matchTemplateArg(c, params[i], arg, template, &template_ctx, i, overloaded, false);
        if (final_arg.resolve_t == .incompat) {
            // Only for an overload: the argument does not have the type of the parameter, or the infer
            // parameters cannot be bound from it. The call tries the next overload (`matchFuncSym`).
            match_err.* = FuncMatchError.init(params[i], i + 1, c.sema.void_t);
            match_err.rematch = true;
            return null;
        }
        if (final_arg.resolve_t == .rt) {
            args[arg_idx] = final_arg.res.rt.ir;
            const arg_res = final_arg.res.rt;
            // The argument matched its parameter, so an exclusive borrow argument is for a `&&T` parameter.
            try borrows.add(c, arg_idx, arg_res, arg_res.type.kind() == .ex_borrow, pending_start, arg.node, arg.type == .receiver);
            const seq_len = c.seq_pending.items.len;
            if (sema_move.isTempValue(arg_res)) {
                try sema_move.seqPush(c, &args[arg_idx], arg_res.owned, arg.node);
            } else {
                try sema_move.seqPushPlaceArg(c, args[0..arg_idx + 1], .{ .pre = pre_args, .end = end_args }, i, arg.node);
            }
            if (arg_idx == 0 and arg.type == .receiver and nargs > 1 and !c.place_trial and !sema_move.heldForPanic(c, seq_len) and
                try sema_move.isPlaceThroughCall(c, args[0]))
            {
                try sema_move.seqPushPlaceKeys(c, args[0], arg.node);
                place_rec = true;
            }
            arg_idx += 1;
        } else if (final_arg.resolve_t == .template) {
            const name = template.func_params[i].name_type.as_name();
            try template_ctx.initCtParam(c.alloc, name, final_arg.res.template);
        }
    }

    // What the call adds after its arguments (a borrow mark) does not hold an argument for its panic.
    sema_move.seqDropPanics(c, seq_start);
    try borrows.check(c, arg_idx);
    try sema_move.seqSettleArgs(c, seq_start);
    // The place of the receiver is found after the arguments (`sema_move.seqPushPlaceKeys`).
    if (place_rec) try sema_move.seqFlush(c);
    if (pre_args.len > 0 and pre_args[0].type == .receiver and arg_idx > 1) {
        try sema_move.checkGlobalTakeResArgs(c, args[0], args[1..arg_idx], borrows.nodes[0..arg_idx]);
    }

    if (tookReceiver(c, pre_args) and arg_idx > 0) {
        try sema_move.finishGlobalTake(c, args[1..arg_idx], borrows.nodes[1..arg_idx], true);
    }

    const func_instance = try genFunc(c, template, &template_ctx, node);
    if (pre_args.len > 0 and pre_args[0].type == .receiver and func_instance.sig.scope_param_idx == 0 and arg_idx > 0) {
        try checkScopeReceiver(c, func_instance, args[0], func_instance.sig.params()[0].get_type());
    }
    // A function that the host runs only at compile time (`meta.log`) has no code to call at run time (N-315).
    if (func_instance.type == .host_const_eval) {
        const callee = if (node.type() == .callExpr) c.nodeString(node.cast(.callExpr).callee) else template.head.name();
        if (func_instance.sig.ret.id() == bt.Void) {
            return c.reportErrorFmt("`{}` runs only at compile time. Write `#{}(...)` to run it when the code compiles.", &.{
                v(callee), v(callee),
            }, node);
        }
        return c.reportErrorFmt("`{}` runs only at compile time. Write `#{{}(...)}` to compute it when the code compiles.", &.{
            v(callee), v(callee),
        }, node);
    }
    try cy.sema_alias.markCallArgs(c, func_instance, func_instance.sig.params(), func_instance.sig.scope_param_idx, args[0..arg_idx], borrows.nodes[0..arg_idx], borrows.seqs[0..arg_idx], &.{});
    const scope_idx = func_instance.sig.scope_param_idx;
    // The result of a `scope` return lives as long as the argument of the `scope` parameter
    // (`keep(mk())` with `fn keep(scope xs [&]%T) -> scope [&]T`). A function that is not generic does the same.
    var ret_parent_scope_local: ?u32 = null;
    if (scope_idx != cy.NullU8 and scope_idx < arg_idx) {
        try borrows.lendScopeArg(c, scope_idx, arg_idx);
        ret_parent_scope_local = borrows.results[scope_idx].recParentLocal();
    }

    return .{
        .func = func_instance,
        .nargs = arg_idx,
        .ret_parent_scope_local = ret_parent_scope_local,
    };
}

// pub fn matchGenericFunc(c: *cy.Chunk, template: *cy.sym.FuncTemplate,
//     pre_args: []const Argument, end_args: []const *ast.Node, req_value: bool, node: *ast.Node) !sema.ExprResult {

//     const ct_call = req_value or template.ct;
//     var match_err: FuncMatchError = undefined;
//     if (ct_call) {
//         const call_cstr = cte.CallCstr{
//             .req_value = req_value,
//         };
//         const res = (try matchGenericFuncCt(c, template, pre_args, end_args, call_cstr, &match_err, node)) orelse {
//             return reportCallFuncMismatch(c, pre_args, end_args, template.head.name(), template.sig, match_err, node);
//         };
//         return res.res;
//     } else {
//         const args = try c.ir.allocArray(*ir.Expr, pre_args.len + end_args.len);
//         const res = (try matchGenericFuncRt(c, template, pre_args, end_args, args, false, &match_err, node)) orelse {
//             return reportCallFuncMismatch(c, pre_args, end_args, template.head.name(), template.sig, match_err, node);
//         };
//         const call_ir = try c.ir.newExpr(.call, res.func.sig.ret, node, .{
//             .func = res.func,
//             .numArgs = @intCast(res.nargs),
//             .args = args.ptr,
//         });
//         return sema.ExprResult.initOwned(call_ir);
//     }
// }

fn genFunc(c: *cy.Chunk, template: *cy.sym.FuncTemplate, template_ctx: *sema_resolve.ResolveContext, node: *ast.Node) !*cy.Func {
    // Build template args from context.
    const arg_start = c.valueStack.items.len;
    const argt_start = c.typeStack.items.len;
    defer {
        // for (c.valueStack.items[arg_start..], 0..) |value, i| {
        //     const val_t = c.typeStack.items[argt_start + i];
        //     c.heap.destructValue2(val_t, value);
        // }
        c.valueStack.items.len = arg_start;
        c.typeStack.items.len = argt_start;
    }
    for (template.params) |tparam| {
        const param = template_ctx.ct_params.get(tparam.name).?.*;
        const param_t = param.getType();
        try c.typeStack.append(c.alloc, param_t);
        try c.valueStack.append(c.alloc, param.value);
    }

    // Generate function.
    const args = c.valueStack.items[arg_start..];
    const arg_types = c.typeStack.items[argt_start..];
    return cy.template.expandResolvedFuncTemplate(c, template, arg_types, args, true, node);
}

fn getVmCVariantFunc(c: *cy.Chunk, extern_func: *cy.Func, args: []*ir.Expr, node: *ast.Node) !*cy.Func {
    // Specialize on variadic signature.
    const param_start = c.func_param_stack.items.len;
    defer c.func_param_stack.items.len = param_start;

    const params = extern_func.sig.params();
    for (params[0..params.len-1]) |param| {
        try c.func_param_stack.append(c.alloc, param);
    }
    for (args[params.len-1..]) |varg| {
        try c.func_param_stack.append(c.alloc, sema.FuncParam.init(varg.type));
    }
    try sema_local.checkArgLimit(c, args.len, node);
    const sig = try c.sema.ensureFuncSig(c.func_param_stack.items[param_start..], extern_func.sig.ret);

    const res = try c.sema.vm_c_variadic_funcs.getOrPut(c.alloc, .{ .func = extern_func, .sig = sig });
    if (!res.found_existing) {
        const config = cy.sym.FuncConfig{
            .is_method = false,
            .extern_ = true,
        };
        const func = try c.createFunc(.vm_extern_variant, extern_func.parent, config, extern_func.decl);
        func.data = .{
            .vm_extern_variant = .{ .extern_func = extern_func },
        };
        c.resolveFuncInfo(func, sig);

        try c.funcs.append(c.alloc, func);

        try sema_resolve.resolveFuncVariant(c, func, false, node);
        res.value_ptr.* = func;

        if (!c.has_extern_func) {
            c.has_extern_func = true;
        }
    }
    return res.value_ptr.*;
}

pub fn matchFuncRt(c: *cy.Chunk, func: *cy.Func, pre_args: []const Argument,
    end_args: []const *ast.Node, node: *ast.Node) !FuncResult {

    var match_err: FuncMatchError = undefined;

    switch (func.type) {
        .reserved => {
            const name = try c.sema.newFuncName(c.alloc, func, .{});
            defer c.alloc.free(name);
            return c.reportErrorFmt("The function `{}` is reserved and cannot be called.", &.{v(name)}, node);
        },
        .generic => {
            const args = try c.ir.allocArray(*ir.Expr, pre_args.len + end_args.len);
            const res = (try matchGenericFuncRt(c, func, pre_args, end_args, args, false, &match_err, node)) orelse {
                return reportCallFuncMismatch2(c, pre_args, end_args, func, match_err, node);
            };
            const nargs = res.nargs;
            return .{
                .func = res.func,
                .kind = .rt,
                .data = .{ .rt = .{
                    .args = args.ptr,
                    .nargs = @intCast(nargs),
                    .ret_parent_scope_local = res.ret_parent_scope_local,
                }},
            };
        },
        .host_builtin => {
            std.debug.assert(pre_args.len == 0);
            if (end_args.len != func.sig.params_len) {
                const name = try c.sema.newFuncName(c.alloc, func, .{});
                defer c.alloc.free(name);
                return c.reportErrorFmt("Expected {} arguments for `{}`, found {}.", &.{v(func.sig.params_len), v(func.name()), v(end_args.len)}, node);
            }
            const ctx = cy.BuiltinContext{
                .func = func, 
                .args = end_args.ptr,
                .node = node,
            };
            var res: sema.ExprResult = undefined;
            if (!func.data.host_builtin.ptr(c, &ctx, &res)) {
                return error.CompileError;
            }
            return .{
                .func = func,
                .kind = .expr_res,
                .data = .{ .expr_res = res },
            };
        },
        else => {
            const args = try c.ir.allocArray(*ir.Expr, pre_args.len + end_args.len);
            const nargs = args.len;
            c.match_callee = func;
            const res = (try matchFuncSig(c, func.sig, pre_args, end_args, args, false, false, &match_err)) orelse {
                return reportCallFuncMismatch2(c, pre_args, end_args, func, match_err, node);
            };
            var final_func = func;
            if (func.type == .extern_ and func.data.extern_.vm_variadic) {
                final_func = try getVmCVariantFunc(c, func, args, node);
            }
            return .{
                .func = final_func,
                .kind = .rt,
                .data = .{ .rt = .{
                    .args = args.ptr,
                    .nargs = @intCast(nargs),
                    .ret_parent_scope_local = res.ret_parent_scope_local,
                }},
            };
        },
    }
}

pub fn matchFunc(c: *cy.Chunk, func: *cy.sym.Func, pre_args: []const Argument, end_args: []const *ast.Node, req_value: bool, node: *ast.Node) !FuncResult {
    // Assumes resolved func for `const_eval_only` and signature.
    const ct_call = req_value or func.info.const_eval_only;
    if (ct_call) {
        const call_cstr = cte.CallCstr{
            .req_value = req_value,
        };
        return matchFuncCt(c, func, pre_args, end_args, call_cstr, node);
    } else {
        return matchFuncRt(c, func, pre_args, end_args, node);
    }
}

pub const FuncMatchError = struct {
    // 0 indicates wrong number of arguments.
    // 1 indicates the first argument is incompatible.
    arg: usize,
    arg_t: *cy.Type,
    param: sema.FuncParam,

    /// The argument was not reported and has no type to name: `arg_t` is not its type. Matching the overload alone
    /// reports the error (`matchFuncSym`). This is set for:
    /// - an inferred lambda whose body does not have the result type of the parameter (`error.LambdaResult`)
    /// - a literal that needs a target type and cannot be made for the parameter (`none`, `.red`, `{1, 2}`)
    /// - any mismatch of an overload that infers template parameters
    rematch: bool = false,

    fn init(param: sema.FuncParam, arg: usize, arg_t: *cy.Type) FuncMatchError {
        return .{
            .arg = arg,
            .arg_t = arg_t,
            .param = param,
        };
    }
};

pub fn matchFuncSigCt(c: *cy.Chunk, sig: *cy.FuncSig, pre_args: []const Argument,
    args: []const *ast.Node, cstr: cte.CallCstr, match_err: *FuncMatchError, node: *ast.Node) !?FuncSigCtResult {

    _ = node;

    const params = sig.params();
    if (params.len != pre_args.len + args.len) {
        match_err.* = FuncMatchError.init(undefined, 0, undefined);
        return null;
    }

    const arg_start = c.valueStack.items.len;
    const argt_start = c.typeStack.items.len;

    var arg_idx: usize = 0;
    var matched = false;

    // First reserve the ct args since the exact amount is known.
    try c.valueStack.resize(c.alloc, arg_start + params.len);
    try c.typeStack.resize(c.alloc, argt_start + params.len);
    defer {
        if (!matched) {
            for (0..arg_idx) |i| {
                const arg = c.valueStack.items[arg_start + i];
                const arg_t = c.typeStack.items[argt_start + i];

                c.heap.destructValue2(arg_t, arg);
            }
            c.valueStack.items.len = arg_start;
            c.typeStack.items.len = argt_start;
        }
    }

    while (arg_idx < pre_args.len) : (arg_idx += 1) {
        var matched_arg: bool = undefined;
        const value = try matchPreArgCt(c, pre_args[arg_idx], params[arg_idx], cstr.req_value, &matched_arg);

        if (!matched_arg) {
            match_err.* = FuncMatchError.init(params[arg_idx], arg_idx + 1, value.type);
            return null;
        }
        c.valueStack.items[arg_start + arg_idx] = value.value;
        c.typeStack.items[argt_start + arg_idx] = value.type;
    }

    while (arg_idx < params.len) : (arg_idx += 1) {
        var matched_arg: bool = undefined;
        const value = try matchArgCt(c, args[arg_idx - pre_args.len], params[arg_idx], cstr.req_value, &matched_arg);

        if (!matched_arg) {
            match_err.* = FuncMatchError.init(params[arg_idx], arg_idx + 1, value.type);
            return null;
        }
        c.valueStack.items[arg_start + arg_idx] = value.value;
        c.typeStack.items[argt_start + arg_idx] = value.type;
    }

    matched = true;
    return .{
        .arg_start = arg_start,
        .argt_start = argt_start,
    };
}

const MatchFuncSigResult = struct {
    ret_parent_scope_local: ?u32,
};

/// `exact` disables implicit conversions so an argument only matches a parameter of the same type.
/// It is the first pass of overload resolution (F-21).
pub fn matchFuncSig(c: *cy.Chunk, sig: *cy.FuncSig, pre_args: []const Argument, end_args: []const *ast.Node,
    args: []*ir.Expr, overloaded: bool, exact: bool, match_err: *FuncMatchError) !?MatchFuncSigResult {

    const params = sig.params();
    const nargs = pre_args.len + end_args.len;
    if (params.len != nargs) {
        // Continue if at least has variadic minimum.
        if (params.len == 0 or !(params[params.len-1].get_type().kind() == .c_variadic and nargs >= params.len - 1)) {
            match_err.* = FuncMatchError.init(undefined, 0, undefined);
            return null;
        }
    }

    const capture_param_scope = sig.scope_param_idx != cy.NullU8;
    var ret_parent_scope_local: ?u32 = null;
    const callee = c.match_callee;
    c.match_callee = null;

    var borrows: ArgBorrows = undefined;
    try borrows.init(c, nargs);
    defer borrows.deinit(c);
    const prev_call = c.call_arg_borrows_call;
    c.call_arg_borrows_call = c.call_arg_borrows.items.len;
    defer c.call_arg_borrows_call = prev_call;
    const call_pending_start = c.borrow_pending.items.len;
    var scope_arg_idx: ?u32 = null;

    var arg_idx: u32 = 0;
    var place_rec = false;

    // An argument is evaluated before a statement that a later argument adds (`sema_move.seqFlush`).
    const seq_start = c.seq_pending.items.len;
    defer sema_move.seqPop(c, seq_start);

    for (0..nargs) |i| {
        var arg: Argument = undefined;
        if (i < pre_args.len) {
            arg = pre_args[i];
            if (arg.type == .skip) {
                arg_idx += 1;
                continue;
            }
        } else {
            arg = Argument.init(end_args[i - pre_args.len]);
        }

        var param: sema.FuncParam = undefined;
        if (i >= params.len) {
            // C variadic arg.
            param = params[params.len-1];
        } else {
            param = params[i];
        }

        var match: bool = undefined;
        const pending_start: u32 = @intCast(c.borrow_pending.items.len);
        const prev_ex_arg = c.ex_borrow_arg;
        c.ex_borrow_arg = if (param.get_type().kind() == .ex_borrow) arg.node else null;
        const arg_res = matchArg(c, arg, param, overloaded, exact, &match) catch |err| {
            c.ex_borrow_arg = prev_ex_arg;
            return err;
        };
        c.ex_borrow_arg = prev_ex_arg;
        if (!match) {
            match_err.* = FuncMatchError.init(param, arg_idx + 1, arg_res.type);
            match_err.rematch = arg_res.resType == .infer_error;
            return null;
        }
        if (arg.type == .receiver and sig.scope_param_idx == i) try checkScopeReceiver(c, callee, arg_res.ir, param.get_type());
        if (arg.type == .receiver) try checkCaseVectorReorder(c, callee, arg_res, arg.node);
        if (capture_param_scope and sig.scope_param_idx == i) {
            ret_parent_scope_local = arg_res.recParentLocal();
            scope_arg_idx = arg_idx;
        }
        try borrows.add(c, arg_idx, arg_res, param.get_type().kind() == .ex_borrow, pending_start, arg.node, arg.type == .receiver);
        args[arg_idx] = arg_res.ir;
        const seq_len = c.seq_pending.items.len;
        if (arg_idx == 0 and callee != null and callee.?.type == .trait and args[0].type.kind() == .ref_trait and
            !(arg_res.resType == .value and arg_res.owned))
        {
            // The `^Dyn[T]` receiver is read before the arguments. An argument can replace it and free the object
            // (`h.s.grow(replace(&&h))`), so a copy holds the object then.
            try sema_move.seqPushPlaceValue(c, args[0..1], .{ .pre = pre_args, .end = end_args }, i, arg.node);
        } else if (sema_move.isTempValue(arg_res)) {
            try sema_move.seqPush(c, &args[arg_idx], arg_res.owned, arg.node);
        } else {
            try sema_move.seqPushPlaceArg(c, args[0..arg_idx + 1], .{ .pre = pre_args, .end = end_args }, i, arg.node);
        }
        if (arg_idx == 0 and arg.type == .receiver and nargs > 1 and !c.place_trial and !sema_move.heldForPanic(c, seq_len) and
            try sema_move.isPlaceThroughCall(c, args[0]))
        {
            try sema_move.seqPushPlaceKeys(c, args[0], arg.node);
            place_rec = true;
        }
        arg_idx += 1;
    }

    // What the call adds after its arguments (a borrow mark) does not hold an argument for its panic.
    sema_move.seqDropPanics(c, seq_start);
    try borrows.check(c, arg_idx);
    try sema_move.seqSettleArgs(c, seq_start);
    // The place of the receiver is found after the arguments (`sema_move.seqPushPlaceKeys`).
    if (place_rec) try sema_move.seqFlush(c);
    {
        // Only the arguments before `end_args` can be skipped. `markCallArgs` treats the ones past `skip.len` as kept.
        var skip_buf: [8]bool = undefined;
        var skip: []const bool = &.{};
        if (pre_args.len <= skip_buf.len) {
            for (pre_args, 0..) |a, i| skip_buf[i] = a.type == .skip;
            skip = skip_buf[0..pre_args.len];
        } else {
            const buf = try c.alloc.alloc(bool, pre_args.len);
            for (pre_args, 0..) |a, i| buf[i] = a.type == .skip;
            skip = buf;
        }
        defer if (pre_args.len > skip_buf.len) c.alloc.free(skip);
        try cy.sema_alias.markCallArgs(c, callee, params, sig.scope_param_idx, args[0..arg_idx], borrows.nodes[0..arg_idx], borrows.seqs[0..arg_idx], skip);
    }
    if (pre_args.len > 0 and pre_args[0].type == .receiver and arg_idx > 1) {
        try sema_move.checkGlobalTakeResArgs(c, args[0], args[1..arg_idx], borrows.nodes[0..arg_idx]);
    }
    if (scope_arg_idx) |idx| try borrows.lendScopeArg(c, idx, arg_idx);

    if (tookReceiver(c, pre_args) and arg_idx > 0) {
        try sema_move.finishGlobalTake(c, args[1..arg_idx], borrows.nodes[1..arg_idx], cy.sema_alias.takenMayChange(c, callee, args[1..arg_idx]));
    }

    // The result borrows only from the `scope` argument, so the owners that the other arguments note are
    // dropped here.
    if (c.borrow_pending.items.len > call_pending_start) {
        var keep: []const sema.BorrowOwner = &.{};
        if (scope_arg_idx) |idx| keep = c.borrow_pending.items[borrows.pending_start[idx]..borrows.pending_end[idx]];
        std.mem.copyForwards(sema.BorrowOwner, c.borrow_pending.items[call_pending_start..], keep);
        c.borrow_pending.items.len = call_pending_start + keep.len;
    }

    return .{
        .ret_parent_scope_local = ret_parent_scope_local,
    };
}

/// The borrows that the arguments of one call hold. All arguments are alive inside the call, so an exclusive borrow
/// cannot share its owner with another argument. `matchFuncSig` and `matchGenericFuncRt` both check it.
const ArgBorrows = struct {
    // Owners borrowed by each argument, to reject an exclusive borrow next to another borrow of the same local.
    owners: []?sema.LocalId,
    ex: []bool,
    // The local that an exclusive borrow argument for a `&&T` parameter is read through.
    ex_via: []?sema.LocalId,
    ex_field: []u16,
    nodes: []*ast.Node,
    results: []sema.ExprResult,
    // Whether `add` recorded the argument. A skipped receiver (`Argument.skip`) has no result.
    added: []bool,
    // The other owners that each argument notes (`if c: &y else &a[0]`) in `Chunk.borrow_pending`.
    pending_start: []u32,
    pending_end: []u32,
    /// What was called and borrowed when each argument was analyzed.
    seqs: []cy.sema_alias.ArgSeq,
    /// Where the owners that the arguments hold start in `Chunk.call_arg_borrows`.
    held_start: ?u32,
    heap: bool,
    /// Room for the arguments of most calls. Filling 256 slots for each call that sema matched was 6% of the
    /// time of a small program (`docs/decisions/project_startup_compile_cost.md`).
    in: Inline,

    const inline_cap = 8;
    const Inline = struct {
        owners: [inline_cap]?sema.LocalId,
        ex: [inline_cap]bool,
        ex_via: [inline_cap]?sema.LocalId,
        ex_field: [inline_cap]u16,
        nodes: [inline_cap]*ast.Node,
        results: [inline_cap]sema.ExprResult,
        added: [inline_cap]bool,
        pending_start: [inline_cap]u32,
        pending_end: [inline_cap]u32,
        seqs: [inline_cap]cy.sema_alias.ArgSeq,
    };

    /// Sets up `nargs` slots in place: the slices can point into `self.in`, so `self` must not move afterwards.
    fn init(self: *ArgBorrows, c: *cy.Chunk, nargs: usize) !void {
        self.held_start = null;
        self.heap = nargs > inline_cap;
        if (self.heap) {
            const alloc = c.alloc;
            self.owners = try alloc.alloc(?sema.LocalId, nargs);
            errdefer alloc.free(self.owners);
            self.ex = try alloc.alloc(bool, nargs);
            errdefer alloc.free(self.ex);
            self.ex_via = try alloc.alloc(?sema.LocalId, nargs);
            errdefer alloc.free(self.ex_via);
            self.ex_field = try alloc.alloc(u16, nargs);
            errdefer alloc.free(self.ex_field);
            self.nodes = try alloc.alloc(*ast.Node, nargs);
            errdefer alloc.free(self.nodes);
            self.results = try alloc.alloc(sema.ExprResult, nargs);
            errdefer alloc.free(self.results);
            self.added = try alloc.alloc(bool, nargs);
            errdefer alloc.free(self.added);
            self.pending_start = try alloc.alloc(u32, nargs);
            errdefer alloc.free(self.pending_start);
            self.pending_end = try alloc.alloc(u32, nargs);
            errdefer alloc.free(self.pending_end);
            self.seqs = try alloc.alloc(cy.sema_alias.ArgSeq, nargs);
        } else {
            self.owners = self.in.owners[0..nargs];
            self.ex = self.in.ex[0..nargs];
            self.ex_via = self.in.ex_via[0..nargs];
            self.ex_field = self.in.ex_field[0..nargs];
            self.nodes = self.in.nodes[0..nargs];
            self.results = self.in.results[0..nargs];
            self.added = self.in.added[0..nargs];
            self.pending_start = self.in.pending_start[0..nargs];
            self.pending_end = self.in.pending_end[0..nargs];
            self.seqs = self.in.seqs[0..nargs];
        }
        @memset(self.owners, null);
        @memset(self.ex, false);
        @memset(self.ex_via, null);
        @memset(self.added, false);
        @memset(self.pending_start, 0);
        @memset(self.pending_end, 0);
        @memset(self.seqs, .{});
    }

    fn deinit(self: *ArgBorrows, c: *cy.Chunk) void {
        self.release(c);
        if (!self.heap) return;
        const alloc = c.alloc;
        alloc.free(self.owners);
        alloc.free(self.ex);
        alloc.free(self.ex_via);
        alloc.free(self.ex_field);
        alloc.free(self.nodes);
        alloc.free(self.results);
        alloc.free(self.added);
        alloc.free(self.pending_start);
        alloc.free(self.pending_end);
        alloc.free(self.seqs);
    }

    /// Records argument `idx`. `param_ex` is whether its parameter is `&&T`. The argument noted its other owners in
    /// `borrow_pending` from `pending_start`.
    fn add(self: *ArgBorrows, c: *cy.Chunk, idx: u32, arg_res: sema.ExprResult, param_ex: bool, pending_start: u32,
        node: *ast.Node, receiver: bool) !void {
        self.pending_start[idx] = pending_start;
        self.pending_end[idx] = @intCast(c.borrow_pending.items.len);
        self.seqs[idx] = .{ .calls = c.ir.call_count, .borrows = @intCast(c.ir.borrow_roots.items.len),
            .writes = @intCast(c.ir.local_writes.items.len),
            .pending = @intCast(c.seq_pending.items.len) };
        self.owners[idx] = sema_borrow.borrowOwner(c, arg_res);
        if (!arg_res.type.isManaged() and !arg_res.type.info.borrow_only and !arg_res.type.isPointer()) {
            // A plain value (`self.pos`) is copied into the call. It borrows nothing.
            self.owners[idx] = null;
        }
        if (arg_res.owned and !arg_res.type.info.borrow_only and !arg_res.type.isPointer()) {
            // A value moved out of a local (`move l.cur`) is the call's own. It borrows nothing of the local.
            self.owners[idx] = null;
        }
        self.ex[idx] = arg_res.type.kind() == .ex_borrow;
        if (self.ex[idx] and param_ex) {
            // An exclusive borrow that is passed on (`self.zap()` in a `&&self` method, `r.bump()` of `r := &&v`)
            // does not pass `sema_ex_borrow2` (findings N-39).
            if (self.owners[idx]) |owner| {
                try sema_borrow.checkOuterHeld(c, sema_borrow.borrowOwnerOf(c, owner), sema_borrow.borrowField(c, arg_res), node);
            }
        }
        if (self.ex[idx] and param_ex and sema_borrow.readThroughShared(arg_res.ir)) {
            return c.reportError("Cannot use an exclusive borrow that is read through a shared borrow.", node);
        }
        // A value that contains an exclusive borrow (`Holder{r: &&f}`) gives the callee the same access.
        if ((self.ex[idx] and param_ex) or
            (arg_res.type.kind() != .ex_borrow and arg_res.type.info.ex_borrow))
        {
            self.ex_via[idx] = arg_res.recParentLocal();
            self.ex_field[idx] = sema_borrow.borrowField(c, arg_res);
        }
        self.nodes[idx] = node;
        self.results[idx] = arg_res;
        self.added[idx] = true;
        try self.hold(c, idx, receiver);
    }

    /// Records the owners that the borrow argument `idx` holds in `Chunk.call_arg_borrows`, until `release`. The
    /// borrow is alive inside the call, so a later argument cannot move what it borrows (`two(&m, move m)`,
    /// `two(&h.m, move h.m)`, `w.eat(move w)`). An earlier move is already an error where the borrow reads the moved
    /// local.
    fn hold(self: *ArgBorrows, c: *cy.Chunk, idx: u32, receiver: bool) !void {
        if (self.held_start == null) self.held_start = @intCast(c.call_arg_borrows.items.len);
        const res = self.results[idx];
        if (!sema_borrow.isHeldBorrowType(res.type)) return;
        const owner = self.owners[idx] orelse sema_borrow.borrowOwner(c, res) orelse return;
        // A receiver that a `scope` call returned (`l.span()[grow(&&l)]`, N-163) was made before the other arguments.
        // Unlike a place, it does not see their changes, so the source of that call is held too.
        if (receiver) {
            if (cy.sema_alias.scopeCallSource(c, res.ir)) |src| {
                const src_owner = sema_borrow.borrowOwnerOf(c, src.data.value.parent_local.?);
                try sema_borrow.holdBorrow(c, src, src_owner, false, self.nodes[idx]);
            }
        }
        try sema_borrow.holdBorrow(c, res, owner, receiver, self.nodes[idx]);
        // The other owners that the argument notes (`if c: &y else &a[0]`) are held whole.
        var k: u32 = self.pending_start[idx];
        while (nextArgOwner(c, self.pending_end[idx], &k)) |o| {
            try c.call_arg_borrows.append(c.alloc, .{ .local = o, .field = sema.borrow_field_unknown, .into = true,
                .receiver = false, .node = self.nodes[idx] });
        }
    }

    fn release(self: *const ArgBorrows, c: *cy.Chunk) void {
        const start = self.held_start orelse return;
        c.call_arg_borrows.items.len = @min(c.call_arg_borrows.items.len, start);
    }

    /// Makes the borrow containers behind the other borrow arguments borrow what the `scope` argument borrows. The
    /// function can store the borrow of its `scope` parameter behind another borrow parameter
    /// (`fn (&&Outer) set(scope p &int): self.v = View{a: p}`, `sema_borrow.checkFieldOwner`). So the rules of a
    /// field assignment apply: the container cannot outlive the borrowed value, and it keeps the value borrowed.
    fn lendScopeArg(self: *const ArgBorrows, c: *cy.Chunk, scope_idx: u32, nargs: u32) !void {
        const scope_arg = self.results[scope_idx];
        if (!scope_arg.type.info.borrow_only) return;
        for (0..nargs) |i| {
            if (i == scope_idx or !self.added[i]) continue;
            const arg = self.results[i];
            switch (arg.type.kind()) {
                .borrow, .ex_borrow => {},
                else => continue,
            }
            const child = arg.type.getRefLikeChild() orelse continue;
            if (!child.info.borrow_only) continue;
            try sema_borrow.checkFieldBorrowOutlives(c, arg, scope_arg, self.nodes[scope_idx]);
            // The callee can store a borrow into what the argument borrows (`dst.p = &xs[0].ns[0]`), so a local that
            // keeps it keeps the lists in it marked (N-357 review).
            const saved_lend = c.alias_lend_t;
            c.alias_lend_t = child;
            defer c.alias_lend_t = saved_lend;
            try sema_borrow.addFieldBorrowLoan(c, arg, scope_arg);
        }
    }

    /// Checks the exclusive borrows among the first `nargs` arguments against the borrows of locals and of the other
    /// arguments.
    fn check(self: *const ArgBorrows, c: *cy.Chunk, nargs: u32) !void {
        for (0..nargs) |i| {
            if (!self.ex[i]) {
                const via = self.ex_via[i] orelse continue;
                try sema_borrow.checkExclusiveBorrowOfField(c, via, self.ex_field[i], false, self.nodes[i]);
                try self.checkMadeValue(c, i, nargs);
                continue;
            }
            // The callee can change the value, so no other local can hold a borrow of it. An exclusive borrow that is
            // already in a local or a field (`r.grow()` of `r := &&f`, `h.r.grow()`) is checked here, where it is used.
            if (self.ex_via[i]) |via| {
                try sema_borrow.checkExclusiveBorrowOfField(c, via, self.ex_field[i], false, self.nodes[i]);
            }
            // Each argument borrows its owner and the other owners that it notes (`if c: &y else &a[0]`).
            const owner = self.owners[i] orelse continue;
            var k: u32 = self.pending_start[i];
            var cur: ?sema.LocalId = owner;
            while (cur) |o| : ({
                cur = nextArgOwner(c, self.pending_end[i], &k);
            }) {
                for (0..nargs) |j| {
                    if (j == i) continue;
                    if (argBorrowsOwner(c, self.owners[j], self.pending_start[j], self.pending_end[j], o)) {
                        const name = c.varStack.items[o].name();
                        return c.reportErrorFmt("Cannot pass an exclusive borrow of `{}` together with another argument that borrows `{}`.", &.{v(name), v(name)}, self.nodes[i]);
                    }
                }
            }
        }
    }

    /// Checks argument `i`, a value that holds an exclusive borrow (`show(r, W{p: &&r})`), against the borrows in the
    /// other arguments. It gives the function the same access as the borrow. A `^T` that is given by value is held for
    /// the call instead (`sema_move.seqPushPlaceArg`).
    fn checkMadeValue(self: *const ArgBorrows, c: *cy.Chunk, i: usize, nargs: u32) !void {
        const owner = self.owners[i] orelse return;
        var k: u32 = self.pending_start[i];
        var cur: ?sema.LocalId = owner;
        while (cur) |o| : ({
            cur = nextArgOwner(c, self.pending_end[i], &k);
        }) {
            for (0..nargs) |j| {
                if (j == i or !self.added[j]) continue;
                const other = self.results[j];
                if (!sema_borrow.isHeldBorrowType(other.type)) continue;
                if (!argBorrowsOwner(c, self.owners[j], self.pending_start[j], self.pending_end[j], o)) continue;
                if (sema_borrow.exOverlap(c, self.results[i].ir, other.ir) == .apart) continue;
                const name = c.varStack.items[o].name();
                return c.reportErrorFmt("Cannot pass an exclusive borrow of `{}` together with another argument that borrows `{}`.", &.{v(name), v(name)}, self.nodes[i]);
            }
        }
    }
};

/// The text of a single-quoted string literal without escapes or interpolation (`'0'`), else null.
fn plainStrLitText(src: []const u8) ?[]const u8 {
    if (src.len < 2 or src[0] != '\'' or src[src.len - 1] != '\'') return null;
    const text = src[1 .. src.len - 1];
    if (std.mem.indexOfAny(u8, text, "'\\%\n") != null) return null;
    return text;
}

/// The next other owner that an argument notes in `Chunk.borrow_pending`, from `k` up to `end`.
fn nextArgOwner(c: *cy.Chunk, end: u32, k: *u32) ?sema.LocalId {
    while (k.* < end) {
        const p = c.borrow_pending.items[k.*];
        k.* += 1;
        if (p.owner < c.varStack.items.len) return sema_borrow.borrowOwnerOf(c, p.owner);
    }
    return null;
}

/// Whether an argument with the owner `first` and the other owners in `borrow_pending[start..end]` borrows `owner`.
fn argBorrowsOwner(c: *cy.Chunk, first: ?sema.LocalId, start: u32, end: u32, owner: sema.LocalId) bool {
    var cur = first orelse return false;
    var k = start;
    while (true) {
        if (cur == owner) return true;
        cur = nextArgOwner(c, end, &k) orelse return false;
    }
}

/// Whether the receiver of this call is the one that `sema_move.takeGlobal` took a place for.
fn tookReceiver(c: *cy.Chunk, pre_args: []const Argument) bool {
    if (c.global_take == null) return false;
    if (pre_args.len == 0 or pre_args[0].type != .receiver) return false;
    return pre_args[0].node == c.global_take_rec;
}

pub fn matchFuncSym2(c: *cy.Chunk, func_sym: *cy.sym.FuncSym, pre_args: []const Argument, end_args: []const *ast.Node,
    req_value: bool, node: *ast.Node) anyerror!sema.ExprResult {

    try sema_local.referenceSym(c, @ptrCast(func_sym), node);

    const res = try matchFuncSym(c, func_sym, pre_args, end_args, req_value, node);
    if (res.kind == .ct) {
        return res.data.ct;
    }

    switch (res.func.type) {
        .host_builtin => {
            return res.data.expr_res;
        },
        else => {
            try sema_call.checkCallee(c, res.func, node);
            if (func_sym == c.sema.scope_start_sym) {
                try sema_hint.checkScopeStartCall(c, res.func, node);
            }
            if (func_sym == c.sema.scope_spawn_sym) {
                // A thread of a scope takes no borrow: it runs with the body (`Scope.spawn`).
                const params = res.func.sig.params();
                const args_t = params[params.len - 1].get_type();
                for (args_t.cast(.struct_t).fields()) |field| try sema_call.checkThreadParam(c, field.type, node);
            }
            try sema_hint.checkPrintCall(c, func_sym, res.func, node);
            // A body of a builtin module can be checked with the main chunk (`compiler.semaReachedFuncs`).
            if (c.compiler.config.deny_spawn and (func_sym == c.sema.spawn_sym or func_sym == c.sema.scope_spawn_sym) and !c.is_builtin and !sema_expr.isBuiltinModuleNode(c, node)) {
                return c.reportErrorFmt("`spawn` is not allowed. The host disabled threads for this script (`deny_spawn`). Use `fiber` or a `scope` block for concurrent work.", &.{}, node);
            }
            sema_call.recordCallRef(c, node, res.func);
            sema_call.markHotCall(c, res.func);
            try sema_call.checkScriptSite(c, res.func, node);
            try cy.global_init.recordCall(c, res.func);
            try sema_call.semaCancelHoist(c);
            const expr = try c.ir.newExpr(.call, res.func.sig.ret, node, .{ 
                .func = res.func,
                .numArgs = @as(u8, @intCast(res.data.rt.nargs)),
                .args = res.data.rt.args,
            });
            try sema_call.semaCancelPad(c, @intFromPtr(expr), node);
            try sema_call.semaOperandPads(c, expr);
            var expr_res = sema.ExprResult.initOwned(expr);
            expr_res.data.value.parent_local = res.data.rt.ret_parent_scope_local;
            return cy.sema_alias.endCallMarks(c, expr_res, node);
        }
    }
}

pub fn matchFuncSym(c: *cy.Chunk, func_sym: *cy.sym.FuncSym, pre_args: []const Argument, end_args: []const *ast.Node,
    req_value: bool, node: *ast.Node) anyerror!FuncSymResult {

    if (func_sym.numFuncs == 1) {
        const res = try matchFunc(c, func_sym.first, pre_args, end_args, req_value, node);
        return .{
            .func = res.func,
            .kind = res.kind,
            .data = res.data,
        };
    }

    const nargs = pre_args.len + end_args.len;

    c.overload_match_depth += 1;
    defer {
        c.overload_match_depth -= 1;
        if (c.overload_match_depth == 0) {
            c.ambiguity_checked.clearRetainingCapacity();
            c.overload_picked.clearRetainingCapacity();
        }
    }

    // A call nested in the arguments of another overloaded call is analyzed again for each candidate of the parent.
    // The locals and the arguments are the same, so the nested call picks the same overload again. The candidates
    // before that overload failed in the same passes, so only the picked one is tried. If it fails all the same,
    // every candidate is tried.
    if (req_value or c.semaProcs.items.len == 0 or !rtOverloads(func_sym)) {
        return matchFuncSymAll(c, func_sym, pre_args, end_args, req_value, nargs, node);
    }
    const pick_key = OverloadPickKey{ .node = node, .func_sym = func_sym, .body = bodyId(c),
        .ct_block_gen = c.ct_block_gen, .resolve_ctx = resolveCtxId(c) };
    if (c.overload_picked.get(pick_key)) |picked| {
        var pass = picked.pass;
        if (try matchPickedOverload(c, picked.func, &pass, pre_args, end_args, nargs, node)) |res| {
            // The nested calls in the arguments can grow the map: it is looked up again.
            if (c.overload_picked.getPtr(pick_key)) |entry| entry.pass = pass;
            return res;
        }
    }
    const res = try matchFuncSymAll(c, func_sym, pre_args, end_args, req_value, nargs, node);
    try c.overload_picked.put(c.alloc, pick_key, .{ .func = res.func, .pass = .unknown });
    return res;
}

pub const OverloadPick = struct {
    func: *cy.Func,
    /// The pass of `matchPickedOverload` that matched it, once it is known. Trying the passes before it again would
    /// analyze the arguments again at each level of the nesting.
    pass: PickPass,
};

pub const PickPass = enum(u8) { unknown, exact, convert, span };

pub const OverloadPickKey = struct {
    node: *ast.Node,
    func_sym: *cy.sym.FuncSym,
    body: u64,
    ct_block_gen: u32,
    resolve_ctx: usize,
};

/// Whether every overload is a runtime function. A call nested in the arguments of another overloaded call then
/// keeps its pick. A template overload is picked as its instance, which `matchPickedOverload` matches as a plain
/// function. That is enough, because the narrower templates (`tryNarrower`) and the passes that came before it
/// failed the first time too.
fn rtOverloads(func_sym: *cy.sym.FuncSym) bool {
    var next: ?*cy.Func = func_sym.first;
    while (next) |func| : (next = func.next) {
        if (func.info.const_eval_only) return false;
    }
    return true;
}

/// An id of the body being analyzed, for the keys of `Chunk.overload_picked` and `Chunk.ambiguity_checked`. A
/// function is identified by its `Func`. A lambda is not, because it is created again each time the argument that
/// holds it is analyzed for a candidate of the parent call. Its id combines its node with the signature and the form
/// that it is checked with (`Proc.lambda_sig`, set before the signature of a lambda that infers its result type), and
/// the same of the lambdas around it, down to the function that holds them. The same lambda with other parameter
/// types (an inferred lambda for another candidate) is another body.
fn bodyId(c: *cy.Chunk) u64 {
    var hasher = std.hash.Wyhash.init(0);
    var i = c.semaProcs.items.len;
    while (i > 0) {
        i -= 1;
        const proc = &c.semaProcs.items[i];
        const func = proc.func orelse {
            std.hash.autoHash(&hasher, @as(usize, 0));
            break;
        };
        const sig = proc.lambda_sig orelse {
            std.hash.autoHash(&hasher, @intFromPtr(func));
            break;
        };
        std.hash.autoHash(&hasher, @intFromPtr(func.decl));
        std.hash.autoHash(&hasher, @intFromPtr(sig));
        std.hash.autoHash(&hasher, proc.lambda_form);
    }
    return hasher.final();
}

/// `matchFuncSymAll` with only `func` as the candidate, in the same passes. Returns null when `func` does not match.
/// With a known `pass`, only that pass is tried, because the passes before it failed the last time with the same
/// arguments. `pass` is set to the pass that matched.
fn matchPickedOverload(c: *cy.Chunk, func: *cy.Func, pass: *PickPass, pre_args: []const Argument, end_args: []const *ast.Node,
    nargs: usize, node: *ast.Node) !?FuncSymResult {
    const loc = try c.ir.allocArray(*ir.Expr, nargs);
    const saved_span_args = c.no_span_args;
    defer c.no_span_args = saved_span_args;
    var match_err: FuncMatchError = undefined;
    const all = [_]PickPass{ .exact, .convert, .span };
    const passes: []const PickPass = if (pass.* == .unknown) &all else &.{pass.*};
    for (passes) |p| {
        c.no_span_args = if (p == .span) null else CallArgs{ .pre = pre_args, .end = end_args };
        if (try matchRtOverload(c, func, pre_args, end_args, loc, p == .exact, &match_err, node)) |res| {
            pass.* = p;
            return res;
        }
    }
    return null;
}

/// `matchFuncSym` that tries every overload.
fn matchFuncSymAll(c: *cy.Chunk, func_sym: *cy.sym.FuncSym, pre_args: []const Argument, end_args: []const *ast.Node,
    req_value: bool, nargs: usize, node: *ast.Node) anyerror!FuncSymResult {
    var loc: []*ir.Expr = undefined;
    if (!req_value) {
        loc = try c.ir.allocArray(*ir.Expr, nargs);
    }

    var best_func = func_sym.first;
    // `best_match_err.arg` is 0 for a wrong number of arguments. Otherwise `arg - 1` is the index of the argument that
    // does not match, in `pre_args` followed by `end_args`.
    var best_match_err = FuncMatchError.init(undefined, 0, undefined);
    var best_span = false;

    // A call argument of a compile-time call is evaluated once, by the first concrete candidate that gets to it, and
    // the other candidates fit that value to their parameter. Evaluating it for each candidate ran its effects again
    // (N-274). A template candidate infers from the type of the value (N-275).
    var ct_pre = pre_args;
    var ct_end = end_args;
    const ct_once = if (req_value and func_sym.numFuncs > 1) try ctOnceArgs(c, pre_args, end_args) else null;
    defer if (ct_once) |once| once.deinit(c);
    if (ct_once) |once| {
        ct_pre = once.args;
        ct_end = &.{};
    }

    if (func_sym.numFuncs > 1) {
        if (req_value) {
            try checkAmbiguousCtCall(c, func_sym, ct_pre, ct_end, node);
        } else {
            try checkAmbiguousCall(c, func_sym, pre_args, end_args, nargs, node);
        }
    }

    // First pass: a candidate whose parameter types match the arguments without implicit conversions wins,
    // regardless of declaration order. Otherwise fall back to the first candidate that matches with conversions (F-21).
    // A slice lent as a span (`spanArg`) is tried only when no candidate matches without it. So `xs += xs` copies
    // the elements through `AsSpan[T]` instead of borrowing `xs` beside `&&xs`.
    const saved_span_args = c.no_span_args;
    defer c.no_span_args = saved_span_args;
    c.no_span_args = CallArgs{ .pre = pre_args, .end = end_args };
    if (!req_value and func_sym.numFuncs > 1) {
        var next_exact: ?*cy.Func = func_sym.first;
        while (next_exact) |func| {
            next_exact = func.next;
            if (func.info.const_eval_only) {
                continue;
            }
            var match_err: FuncMatchError = undefined;
            if (try matchRtOverload(c, func, pre_args, end_args, loc, true, &match_err, node)) |res| {
                return res;
            }
        }
    }

    // A compile-time call has the exact pass too, for an argument that would be wrapped in an option. As at run time,
    // `f('x')` takes `fn f(a str)` over `fn f(a ?str)`, and `k(3)` takes `fn k(a int)` over `fn k(a ?int)`.
    // The candidates are resolved in order. A candidate that matches leaves the signatures after it unresolved, which
    // can name the constant being evaluated (`const N = f('x')` with `fn f(a ?[N]int)` after `fn f(a str)`).
    // The analysis of a candidate that does not match is not counted toward the step limit.
    if (req_value and func_sym.numFuncs > 1) {
        var next_exact: ?*cy.Func = func_sym.first;
        while (next_exact) |func| : (next_exact = func.next) {
            try sema_resolve.ensure_resolved_func(c, func, true, node);
            if (func.type == .generic) continue;
            const saved_exact = c.ct_exact_pass;
            const saved_steps = c.compiler.ct_eval_steps;
            const saved_once = c.compiler.ct_once_steps;
            c.ct_exact_pass = true;
            defer c.ct_exact_pass = saved_exact;
            var match_err: FuncMatchError = undefined;
            if (try matchOverloadedFuncCt(c, func, ct_pre, ct_end, req_value, &match_err, node)) |res| {
                return .{ .func = func, .kind = res.kind, .data = res.data };
            }
            c.compiler.ct_eval_steps = saved_steps + (c.compiler.ct_once_steps - saved_once);
        }
    }

    // A candidate that would take a string literal as a rune, or an integer literal expression as a float, comes after
    // the others in each pass (findings N-32, N-150).
    // A set with template overloads has the rounds too, but only for the literals whose parameter type every candidate
    // declares (N-312). Where a template infers it, the template would take the literal as `str` before a concrete
    // overload (`byte('/')` and `Raw[]::@init(x %T)`), and such a set declares the order that it means
    // (`literalRoundPositions`). A compile-time call has the rounds too, after its exact pass, which resolved the
    // candidates.
    const lit_pos = literalRoundPositions(func_sym, pre_args, end_args);
    const lit_rounds: []const u2 = if (lit_pos != null) &.{ 0, 1, 2, 3 } else &.{0};
    for ([_]bool{ false, true }) |span| for (lit_rounds) |lit_round| {
        if (span and req_value) break;
        c.no_span_args = if (span) null else CallArgs{ .pre = pre_args, .end = end_args };
        var next: ?*cy.Func = func_sym.first;
        while (next) |func| {
            if (lit_pos) |pos| {
                if (literalRound(func, pos, pre_args, end_args) != lit_round) {
                    next = func.next;
                    continue;
                }
            }
            if (span and func.info.const_eval_only) {
                next = func.next;
                continue;
            }
            // A template overload whose parameters are a narrower form of this one's (`Future[%E!%T]` of
            // `Future[%T]`, `?%T` of `%T`) is tried first: the declaration order does not decide.
            if (declInfers(c, func)) {
                if (try tryNarrower(c, func_sym, func, if (req_value) ct_pre else pre_args, if (req_value) ct_end else end_args, loc, req_value, node, 0)) |res| {
                    return res;
                }
            }
            var match_err: FuncMatchError = undefined;

            const ct_call = req_value or func.info.const_eval_only;
            if (ct_call) {
                if (try matchOverloadedFuncCt(c, func, if (req_value) ct_pre else pre_args, if (req_value) ct_end else end_args, req_value, &match_err, node)) |res| {
                    return .{
                        .func = func,
                        .kind = res.kind,
                        .data = res.data,
                    };
                }
                if (betterMismatch(func_sym, func, match_err, span, best_func, best_match_err, best_span)) {
                    best_func = func;
                    best_match_err = match_err;
                    best_span = span;
                }
                next = func.next;
            } else {
                if (try matchRtOverload(c, func, pre_args, end_args, loc, false, &match_err, node)) |res| {
                    return res;
                }
                if (betterMismatch(func_sym, func, match_err, span, best_func, best_match_err, best_span)) {
                    best_func = func;
                    best_match_err = match_err;
                    best_span = span;
                }
                next = func.next;
            }
        }
    };

    if (best_match_err.rematch) {
        // The overload that came closest fails at an argument that was not reported: the body of an inferred
        // lambda, a literal that needs a target type, or an argument of an overload that infers template
        // parameters. Matching it alone reports the error, like a function without overloads does.
        var match_err: FuncMatchError = undefined;
        const saved_rematch = c.rematch_template;
        c.rematch_template = if (best_func.type == .generic) best_func.data.generic else null;
        defer c.rematch_template = saved_rematch;
        if (best_func.type == .generic and (req_value or best_func.info.const_eval_only)) {
            const cstr = cte.CallCstr{ .req_value = req_value };
            _ = try matchGenericFuncCt(c, best_func.data.generic, pre_args, end_args, cstr, false, &match_err, node);
        } else if (best_func.type == .generic) {
            _ = try matchGenericFuncRt(c, best_func, pre_args, end_args, loc, false, &match_err, node);
        } else {
            c.match_callee = best_func;
            _ = try matchFuncSig(c, best_func.sig, pre_args, end_args, loc, false, false, &match_err);
        }
    }
    return reportCallFuncMismatch2(c, pre_args, end_args, best_func, best_match_err, node);
}

/// The value of a `.ct_once` argument, once a candidate evaluated it. `failed` when the evaluation failed: the error
/// is the error of the call, also from the ambiguity check, so the argument is not evaluated again in this call. A call does not
/// use the type of its target (`cte.evalCallExpr`), so it evaluates the same without one.
pub const CtOnceSlot = struct {
    val: ?cy.TypeValue = null,
    failed: bool = false,
};

const CtOnceArgs = struct {
    args: []Argument,
    slots: []CtOnceSlot,

    fn deinit(self: CtOnceArgs, c: *cy.Chunk) void {
        for (self.slots) |slot| {
            if (slot.val) |val| c.heap.destructValue(val);
        }
        c.alloc.free(self.slots);
        c.alloc.free(self.args);
    }
};

/// The value of the `.ct_once` argument `arg`, evaluated by the first candidate that gets to it. It stays owned by the
/// slot.
fn onceArgValue(c: *cy.Chunk, arg: Argument) !cy.TypeValue {
    const slot = arg.data.once;
    // Its error was reported, and the call stops with it.
    if (slot.failed) return error.CompileError;
    if (slot.val == null) {
        // The calls inside the argument match as usual, as in `evalCtCallArg`.
        const saved_exact = c.ct_exact_pass;
        const saved_arg = c.ct_exact_arg;
        c.ct_exact_pass = false;
        c.ct_exact_arg = null;
        defer {
            c.ct_exact_pass = saved_exact;
            c.ct_exact_arg = saved_arg;
        }
        // The steps of the slots of a nested call are in the steps of this one.
        const start_steps = c.compiler.ct_eval_steps;
        const start_once = c.compiler.ct_once_steps;
        defer c.compiler.ct_once_steps = start_once + (c.compiler.ct_eval_steps -| start_steps);
        errdefer slot.failed = true;
        slot.val = try cte.evalTarget(c, arg.node, null);
    }
    return slot.val.?;
}

/// A copy of the value of the `.ct_once` argument `arg` that fits `param_t`, as the result of a call fits its target,
/// also only exactly in the exact pass. Null when it does not fit.
fn fitOnceArg(c: *cy.Chunk, arg: Argument, param_t: *cy.Type) !?cy.TypeValue {
    const tval = try onceArgValue(c, arg);
    if (tval.type.id() == param_t.id()) return try c.heap.copy_value(tval);
    const saved_arg = c.ct_exact_arg;
    c.ct_exact_arg = if (c.ct_exact_pass) arg.node else null;
    defer c.ct_exact_arg = saved_arg;
    const fit = (try cte.evalFitNumber(c, tval, param_t, arg.node)) orelse return null;
    return cy.TypeValue.init(param_t, fit);
}

/// Whether the evaluation of a call argument failed.
fn hasFailedOnceArg(args: []const Argument) bool {
    for (args) |arg| {
        if (arg.type == .ct_once and arg.data.once.failed) return true;
    }
    return false;
}

fn isCtOnceArg(node: *ast.Node) bool {
    return onceArgForm(node) == .calls;
}

const OnceArgForm = enum { plain, calls, target };

/// Whether the argument `node` calls a function (`.calls`), so it is evaluated once for all the candidates of a call at
/// compile time (N-274, N-275): `f(g())`, `f(g() + 1)`, `f(-g())`, `f(P{x: g()})`. A form whose value can depend on
/// the type of the parameter (`{g()}`, a lambda, `as g()`, `none`) is `.target` and is matched per candidate as before.
/// A number literal is `.plain`: beside a call it takes the type of the call.
fn onceArgForm(node: *ast.Node) OnceArgForm {
    return onceArgForm2(node, false);
}

/// `onceArgForm` of a part. `in_bin` is set below a binary expression.
fn onceArgForm2(node: *ast.Node, in_bin: bool) OnceArgForm {
    return switch (node.type()) {
        .callExpr => .calls,
        // A number literal beside a call takes the type of the call (`g() + 1`). Alone it has no call.
        .decLit, .hexLit, .octLit, .binLit, .floatLit,
        .ident, .trueLit, .falseLit, .raw_string_lit, .raw_string_multi_lit, .sq_string_lit, .sq_string_multi_lit,
        .string_lit, .string_multi_lit => .plain,
        .group => onceArgForm2(node.cast(.group).child, in_bin),
        .unary_expr => b: {
            // The parameter type widens the operand of `~`, and of `-` below a binary expression
            // (`-g32() * 1000000000` for an `int`), so its value depends on the parameter.
            const unary = node.cast(.unary_expr);
            if (unary.op == .bitwiseNot or (unary.op == .minus and in_bin)) break :b .target;
            break :b onceArgForm2(unary.child, in_bin);
        },
        // `as x` converts to the type of the parameter.
        .as_expr => if (node.cast(.as_expr).target == null) .target else onceArgForm(node.cast(.as_expr).expr),
        .accessExpr => onceArgForm(node.cast(.accessExpr).left),
        .unwrap => onceArgForm(node.cast(.unwrap).opt),
        .binExpr => joinOnceArgForms2(&.{ node.cast(.binExpr).left, node.cast(.binExpr).right }, true),
        .index_expr => b: {
            const index = node.cast(.index_expr);
            const left = onceArgForm(index.left);
            if (left == .target) break :b .target;
            const args = joinOnceArgForms(index.args.slice());
            break :b if (args == .target) .target else if (left == .calls or args == .calls) .calls else .plain;
        },
        .init_expr => b: {
            // A literal with its type (`P{x: g()}`). Its fields take their types from it.
            const init = node.cast(.init_expr);
            if (onceArgForm(init.left) != .plain) break :b .target;
            break :b initLitForm(init.lit);
        },
        else => .target,
    };
}

/// `onceArgForm` of the fields of a literal whose type is known. A literal in a field takes the type of the field
/// (`P{xs: {g(), 1}}`).
fn initLitForm(lit: *ast.InitLit) OnceArgForm {
    var calls = false;
    for (lit.args.slice()) |field| {
        const value = if (field.type() == .keyValue) field.cast(.keyValue).value else field;
        const form = if (value.type() == .init_lit) initLitForm(value.cast(.init_lit)) else onceArgForm(value);
        switch (form) {
            .target => return .target,
            .calls => calls = true,
            .plain => {},
        }
    }
    return if (calls) .calls else .plain;
}

fn joinOnceArgForms(nodes: []const *ast.Node) OnceArgForm {
    return joinOnceArgForms2(nodes, false);
}

fn joinOnceArgForms2(nodes: []const *ast.Node, in_bin: bool) OnceArgForm {
    var calls = false;
    for (nodes) |n| switch (onceArgForm2(n, in_bin)) {
        .target => return .target,
        .calls => calls = true,
        .plain => {},
    };
    return if (calls) .calls else .plain;
}

/// The arguments of an overloaded compile-time call, with each argument that calls a function (`isCtOnceArg`) as
/// `.ct_once`. Null when there is none.
fn ctOnceArgs(c: *cy.Chunk, pre_args: []const Argument, end_args: []const *ast.Node) !?CtOnceArgs {
    var num_calls: usize = 0;
    for (pre_args) |arg| {
        if (arg.type == .standard and isCtOnceArg(arg.node)) num_calls += 1;
    }
    for (end_args) |arg| {
        if (isCtOnceArg(arg)) num_calls += 1;
    }
    if (num_calls == 0) return null;

    const args = try c.alloc.alloc(Argument, pre_args.len + end_args.len);
    errdefer c.alloc.free(args);
    const slots = try c.alloc.alloc(CtOnceSlot, num_calls);
    @memset(slots, .{});
    var slot_idx: usize = 0;
    for (0..args.len) |i| {
        const arg = if (i < pre_args.len) pre_args[i] else Argument.init(end_args[i - pre_args.len]);
        args[i] = arg;
        if (arg.type != .standard or !isCtOnceArg(arg.node)) continue;
        args[i] = .{ .type = .ct_once, .data = .{ .once = &slots[slot_idx] }, .resolve_t = .null, .res = undefined,
            .node = arg.node };
        slot_idx += 1;
    }
    return .{ .args = args, .slots = slots };
}

/// Matches the template overloads that are a narrower form of `func`, the narrowest first. Returns the first one that
/// the arguments fit, or null. A call at compile time (`req_value`) matches them the same way.
fn tryNarrower(c: *cy.Chunk, func_sym: *cy.sym.FuncSym, func: *cy.Func, pre_args: []const Argument,
    end_args: []const *ast.Node, loc: []*ir.Expr, req_value: bool, node: *ast.Node, depth: u32) !?FuncSymResult {
    // The forms are a strict order, so the recursion ends; the depth only bounds it.
    if (depth > 8) return null;
    var next: ?*cy.Func = func_sym.first;
    while (next) |other| : (next = other.next) {
        if (other == func or !declInfers(c, other)) continue;
        const ct_call = req_value or other.info.const_eval_only;
        if (ct_call != (req_value or func.info.const_eval_only)) continue;
        if (!isNarrowerTemplate(c, other, func)) continue;
        if (try tryNarrower(c, func_sym, other, pre_args, end_args, loc, req_value, node, depth + 1)) |res| return res;
        var match_err: FuncMatchError = undefined;
        if (ct_call) {
            if (try matchOverloadedFuncCt(c, other, pre_args, end_args, req_value, &match_err, node)) |res| {
                return .{ .func = other, .kind = res.kind, .data = res.data };
            }
        } else if (try matchRtOverload(c, other, pre_args, end_args, loc, false, &match_err, node)) |res| {
            return res;
        }
    }
    return null;
}

/// Whether `func` infers template parameters (`%T`) in a parameter type. It is read from the declaration, since an
/// overload of a call at compile time can be matched before it is resolved.
fn declInfers(c: *cy.Chunk, func: *cy.Func) bool {
    if (func.type != .generic and func.type != .unresolved) return false;
    const decl = func.decl orelse return false;
    if (decl.type() != .funcDecl) return false;
    for (decl.cast(.funcDecl).params.slice()) |param| {
        const type_n = param.type orelse continue;
        if (std.mem.indexOfScalar(u8, c.nodeString(type_n), '%') != null) return true;
    }
    return false;
}

/// Whether the parameters of the template overload `a` are a narrower form of those of `b`. Each type of `a` is then
/// the type of `b` with an infer parameter written as a form that infers too (`?%T` for `%T`).
/// `fn f(x Future[%E!%T])` is narrower than `fn f(x Future[%T])`, and `fn f(x ?%T)` than `fn f(x %T)`, but not the
/// other way.
fn isNarrowerTemplate(c: *cy.Chunk, a: *cy.Func, b: *cy.Func) bool {
    const a_decl = (a.decl orelse return false);
    const b_decl = (b.decl orelse return false);
    if (a_decl.type() != .funcDecl or b_decl.type() != .funcDecl) return false;
    const a_params = a_decl.cast(.funcDecl).params.slice();
    const b_params = b_decl.cast(.funcDecl).params.slice();
    if (a_params.len != b_params.len) return false;
    var strict = false;
    for (a_params, b_params) |ap, bp| {
        const at = ap.type orelse return false;
        const bt_ = bp.type orelse return false;
        if (!typeFormFits(c, at, bt_)) return false;
        if (!typeFormFits(c, bt_, at)) strict = true;
    }
    return strict;
}

/// Whether the type `node` has the form `pattern`, where an infer parameter (`%T`) of `pattern` stands for a type that
/// infers a parameter of its own.
fn typeFormFits(c: *cy.Chunk, node_: *ast.Node, pattern_: *ast.Node) bool {
    var node = node_;
    var pattern = pattern_;
    while (node.type() == .group) node = node.cast(.group).child;
    while (pattern.type() == .group) pattern = pattern.cast(.group).child;
    // An infer parameter stands for a form that infers too (`?%T`, `[]%T`, `%E!%T`). A particular type in its place
    // (`float`, `?T`) does not count as narrower: it can take an argument through a conversion, while the wider form
    // takes the argument as it is. The declaration order decides between those, as for the other overloads.
    if (pattern.type() == .infer_param) return std.mem.indexOfScalar(u8, c.nodeString(node), '%') != null;
    if (node.type() != pattern.type()) return false;
    return switch (node.type()) {
        .option_type => typeFormFits(c, node.cast(.option_type).child, pattern.cast(.option_type).child),
        .slice_type => typeFormFits(c, node.cast(.slice_type).child, pattern.cast(.slice_type).child),
        .span_type => node.cast(.span_type).is_const == pattern.cast(.span_type).is_const and
            typeFormFits(c, node.cast(.span_type).child, pattern.cast(.span_type).child),
        .borrow => typeFormFits(c, node.cast(.borrow).child, pattern.cast(.borrow).child),
        .ex_borrow => typeFormFits(c, node.cast(.ex_borrow).child, pattern.cast(.ex_borrow).child),
        .ref => typeFormFits(c, node.cast(.ref).child, pattern.cast(.ref).child),
        .ptr => typeFormFits(c, node.cast(.ptr).child, pattern.cast(.ptr).child),
        .error_union => typeFormFits(c, node.cast(.error_union).err, pattern.cast(.error_union).err) and
            typeFormFits(c, node.cast(.error_union).child, pattern.cast(.error_union).child),
        .fn_type, .fnsym_type => blk: {
            const n: *ast.FuncType = @ptrCast(@alignCast(node));
            const p: *ast.FuncType = @ptrCast(@alignCast(pattern));
            if (n.params.len != p.params.len) break :blk false;
            for (n.params.slice(), p.params.slice()) |np, pp| {
                // `fn(T)` declares the type alone, in `name_type`.
                const nt = np.type orelse np.name_type;
                const pt = pp.type orelse pp.name_type;
                if (!typeFormFits(c, nt, pt)) break :blk false;
            }
            const nr = n.ret orelse break :blk p.ret == null;
            const pr = p.ret orelse break :blk false;
            break :blk typeFormFits(c, nr, pr);
        },
        .unary_expr => node.cast(.unary_expr).op == pattern.cast(.unary_expr).op and
            typeFormFits(c, node.cast(.unary_expr).child, pattern.cast(.unary_expr).child),
        .index_expr => blk: {
            const n = node.cast(.index_expr);
            const p = pattern.cast(.index_expr);
            if (n.args.len != p.args.len) break :blk false;
            if (!typeFormFits(c, n.left, p.left)) break :blk false;
            for (n.args.slice(), p.args.slice()) |na, pa| {
                if (!typeFormFits(c, na, pa)) break :blk false;
            }
            break :blk true;
        },
        else => eqlNoSpace(c.nodeString(node), c.nodeString(pattern)),
    };
}

/// Whether `a == b` apart from spaces. `a` and `b` are the source of two types.
fn eqlNoSpace(a: []const u8, b: []const u8) bool {
    var i: usize = 0;
    var j: usize = 0;
    while (true) {
        while (i < a.len and std.ascii.isWhitespace(a[i])) i += 1;
        while (j < b.len and std.ascii.isWhitespace(b[j])) j += 1;
        if (i == a.len or j == b.len) return i == a.len and j == b.len;
        if (a[i] != b[j]) return false;
        i += 1;
        j += 1;
    }
}

/// Whether the analysis of the argument has no effect beyond the call, so that it can be matched against every overload
/// and undone.
fn isProbeSafeArg(node: *ast.Node) bool {
    return switch (node.type()) {
        .ident, .noneLit, .decLit, .binLit, .octLit, .hexLit, .floatLit, .trueLit, .falseLit, .raw_string_lit,
        .string_lit, .sq_string_lit => true,
        .accessExpr => isProbeSafeArg(node.cast(.accessExpr).left),
        .group => isProbeSafeArg(node.cast(.group).child),
        // A unary operator (`-x`, `!x`, `~x`) of such a part is checked like the part (N-282).
        .unary_expr => isProbeSafeArg(node.cast(.unary_expr).child),
        // An `if` expression of such parts takes its type from the parameter like its branches (N-244).
        .if_expr => {
            const if_expr = node.cast(.if_expr);
            return isProbeSafeCond(if_expr.cond) and isProbeSafeArg(if_expr.body) and isProbeSafeArg(if_expr.else_expr);
        },
        // A number literal expression (`-1`, `7 / 2`) is a literal too.
        else => sema_lit.numberLit(node) != null,
    };
}

/// `isProbeSafeArg` without a call anywhere, for `checkAmbiguousCtCall`.
fn isCtProbeSafeArg(node: *ast.Node) bool {
    return switch (node.type()) {
        .group => isCtProbeSafeArg(node.cast(.group).child),
        .unary_expr => isCtProbeSafeArg(node.cast(.unary_expr).child),
        .if_expr => {
            const if_expr = node.cast(.if_expr);
            return isCtProbeSafeCond(if_expr.cond) and isCtProbeSafeArg(if_expr.body) and isCtProbeSafeArg(if_expr.else_expr);
        },
        else => isProbeSafeArg(node),
    };
}

fn isCtProbeSafeCond(node: *ast.Node) bool {
    return switch (node.type()) {
        .group => isCtProbeSafeCond(node.cast(.group).child),
        .unary_expr => isCtProbeSafeCond(node.cast(.unary_expr).child),
        .binExpr => isCtProbeSafeCond(node.cast(.binExpr).left) and isCtProbeSafeCond(node.cast(.binExpr).right),
        else => isCtProbeSafeArg(node),
    };
}

/// The condition of an `if` expression argument that `isProbeSafeArg` takes. It does not depend on the parameter, so
/// a comparison or a call of names and literals (`n > 0`, `!c`, `ok(n)`) is analyzed once per candidate like the
/// matching of the call does (N-244).
fn isProbeSafeCond(node: *ast.Node) bool {
    return switch (node.type()) {
        .group => isProbeSafeCond(node.cast(.group).child),
        .unary_expr => isProbeSafeCond(node.cast(.unary_expr).child),
        .binExpr => isProbeSafeCond(node.cast(.binExpr).left) and isProbeSafeCond(node.cast(.binExpr).right),
        .callExpr => {
            const call = node.cast(.callExpr);
            if (!isProbeSafeArg(call.callee)) return false;
            for (call.args.slice()) |arg| {
                if (!isProbeSafeCond(arg)) return false;
            }
            return true;
        },
        else => isProbeSafeArg(node),
    };
}

/// Reports a call that two runtime overloads match, because the declaration order must not decide what a call means.
/// The call would pick the first declared one, or the one of the earliest round when an argument is a literal
/// (`literalRound`). It is not reported when that one is more specific than the others (`moreSpecificSig`), or differs
/// from them only in parameters that are not ambiguous by design (`interchangeableSigs`).
///
/// Every candidate is matched and undone here. How an argument is matched depends on its form:
/// - Names and literals are matched as they are, also in parentheses, as number literal expressions (`-1`) and as the
///   parts of an `if` expression (N-244). Their type can depend on the parameter (`none`, `'a'`, `1`), and they can be
///   analyzed once per candidate.
/// - A call argument (`h(get())`) has a type of its own. It is analyzed once without a target, and each candidate only
///   fits that result (O-23).
/// - A lambda or a block argument is analyzed again for each candidate, so a call with one is not checked.
fn checkAmbiguousCall(c: *cy.Chunk, func_sym: *cy.sym.FuncSym, pre_args: []const Argument, end_args: []const *ast.Node,
    nargs: usize, node: *ast.Node) !void {
    var num_calls: usize = 0;
    // An argument with a call in it whose type does not come from the parameter (`k(g())`, `k((g()))`, `k(g() + 1)`) is
    // checked by its type, like at compile time (`isCtOnceArg`, N-310).
    for (pre_args) |arg| {
        if (arg.type != .standard or isProbeSafeArg(arg.node)) continue;
        if (!isCtOnceArg(arg.node)) return;
        num_calls += 1;
    }
    for (end_args) |arg| {
        if (isProbeSafeArg(arg)) continue;
        if (!isCtOnceArg(arg)) return;
        num_calls += 1;
    }
    // A template overload can be the one that the call picks, in declaration order like the others. Matching it
    // would make an instance, so the probe cannot tell what the call picks. A call with a template overload is
    // not checked.
    var next_generic: ?*cy.Func = func_sym.first;
    while (next_generic) |func| : (next_generic = func.next) {
        if (!func.info.const_eval_only and func.type == .generic) return;
    }
    const key = AmbiguityKey{ .node = node, .body = bodyId(c), .ct_block_gen = c.ct_block_gen, .resolve_ctx = resolveCtxId(c) };
    if (c.ambiguity_checked.contains(key)) return;
    if (num_calls == 0) {
        try checkAmbiguousArgs(c, func_sym, pre_args, end_args, pre_args, end_args, nargs, node);
    } else {
        try checkAmbiguousCallArgs(c, func_sym, pre_args, end_args, nargs, node);
    }
    try c.ambiguity_checked.put(c.alloc, key, {});
}

/// `checkAmbiguousCall` for a compile-time call (N-272). Each candidate is matched with `matchFuncSigCt` and the
/// arguments that it evaluated are dropped, without calling it.
/// The candidates are resolved in order as the exact pass of the call does (`matchFuncSymAll`). After one matches
/// exactly, a candidate that is not resolved yet is left out. Its signature can name the constant being evaluated
/// (`const N = f('x')` with `fn f(a ?[N]int)` after `fn f(a str)`).
fn checkAmbiguousCtCall(c: *cy.Chunk, func_sym: *cy.sym.FuncSym, pre_args: []const Argument, end_args: []const *ast.Node,
    node: *ast.Node) !void {
    // Matching a candidate evaluates the arguments. An argument with a call inside could change a local of the
    // compile-time function that makes the call (`h(if (bump(&&n) > 0) 1 else 2)`), so such a call is not checked. A
    // call argument (`h(bump(&&n))`) is a `.ct_once` argument here, evaluated once (`ctOnceArgs`).
    for (pre_args) |arg| {
        if (arg.type != .standard or isCtProbeSafeArg(arg.node)) continue;
        return;
    }
    for (end_args) |arg| {
        if (isCtProbeSafeArg(arg)) continue;
        return;
    }
    const key = AmbiguityKey{ .node = node, .body = bodyId(c), .ct_block_gen = c.ct_block_gen, .resolve_ctx = resolveCtxId(c) };
    if (c.ambiguity_checked.contains(key)) return;
    try c.ambiguity_checked.put(c.alloc, key, {});

    const saved_exact = c.ct_exact_pass;
    defer c.ct_exact_pass = saved_exact;
    // The steps of a call argument that a candidate evaluated count, since the call uses that value (`CtOnceSlot`).
    const saved_steps = c.compiler.ct_eval_steps;
    const saved_once = c.compiler.ct_once_steps;
    defer c.compiler.ct_eval_steps = saved_steps + (c.compiler.ct_once_steps - saved_once);
    var matched: [8]*cy.Func = undefined;
    var num_matched: usize = 0;
    for ([_]bool{ true, false }) |exact| {
        c.ct_exact_pass = exact;
        var next: ?*cy.Func = func_sym.first;
        while (next) |func| : (next = func.next) {
            if (num_matched == matched.len) break;
            if (!func.isResolved()) {
                if (num_matched > 0) continue;
                try sema_resolve.ensure_resolved_func(c, func, true, node);
            }
            // As at run time, a template candidate would make an instance, so the call is not checked.
            if (func.type == .generic) return;
            const report_start = c.compiler.reports.items.len;
            var match_err: FuncMatchError = undefined;
            // Like the exact pass of the call, a candidate's evaluation of the arguments does not count.
            // The error of a call argument is the error of the call (`CtOnceSlot`).
            defer c.compiler.ct_eval_steps = saved_steps + (c.compiler.ct_once_steps - saved_once);
            const res = matchFuncSigCt(c, func.sig, pre_args, end_args, .{ .req_value = true }, &match_err, node) catch |err| {
                if (err != error.CompileError or c.compiler.ct_limit_reached or hasFailedOnceArg(pre_args)) return err;
                c.compiler.dropReportsFrom(report_start);
                continue;
            } orelse continue;
            // The arguments are not passed to a call: each is dropped, as on a mismatch (`matchFuncSigCt`).
            for (c.valueStack.items[res.arg_start..], c.typeStack.items[res.argt_start..]) |arg, arg_t| {
                c.heap.destructValue2(arg_t, arg);
            }
            c.valueStack.items.len = res.arg_start;
            c.typeStack.items.len = res.argt_start;
            matched[num_matched] = func;
            num_matched += 1;
        }
        if (num_matched > 0) break;
    }
    try reportIfAmbiguous(c, func_sym, matched[0..num_matched], pre_args, end_args, pre_args, end_args, node);
}

pub const AmbiguityKey = struct {
    node: *ast.Node,
    body: u64,
    ct_block_gen: u32,
    resolve_ctx: usize,
};

/// An id of the innermost resolve context: its symbol, function or chunk. While an overloaded call is matched, the
/// same node can be analyzed with other types under another context. An example is the default of a field of a
/// template type, for each instance (`Box[float]{}` and `Box[int]{}` as arguments of one call).
fn resolveCtxId(c: *cy.Chunk) usize {
    const items = c.resolve_stack.items;
    if (items.len == 0) return 0;
    const top = items[items.len - 1];
    return switch (top.type) {
        .chunk => @intFromPtr(top.chunk),
        .func => @intFromPtr(top.data.func),
        .sym => @intFromPtr(top.data.sym),
    };
}

/// `checkAmbiguousCall` with call arguments, which are analyzed once.
fn checkAmbiguousCallArgs(c: *cy.Chunk, func_sym: *cy.sym.FuncSym, pre_args: []const Argument, end_args: []const *ast.Node,
    nargs: usize, node: *ast.Node) !void {

    // The call arguments are analyzed once, and what that generated is undone after the candidates were matched.
    const start_stmt = c.ir.curBlock().last;
    const var_start = c.varStack.items.len;
    const saved_take = c.global_take;
    const alias_mark = cy.sema_alias.stmtMark(c);
    const report_start = c.compiler.reports.items.len;
    // The owners that the arguments note for a borrow they return (`if x: &a else &b`): no call takes them here.
    const pending_start = c.borrow_pending.items.len;
    const undo_mark = try sema_move.beginUndo(c);
    defer sema_move.endUndo(c, undo_mark);
    defer undoProbe(c, undo_mark, var_start, saved_take, start_stmt, alias_mark);
    // The matching analyzes the arguments again: their compile-time steps count once.
    const saved_steps = c.compiler.ct_eval_steps;
    defer c.compiler.ct_eval_steps = saved_steps;
    defer c.borrow_pending.items.len = @min(c.borrow_pending.items.len, pending_start);

    const args = try c.alloc.alloc(Argument, nargs);
    defer c.alloc.free(args);
    for (0..nargs) |i| {
        const arg = if (i < pre_args.len) pre_args[i] else Argument.init(end_args[i - pre_args.len]);
        args[i] = arg;
        if (arg.type != .standard or isProbeSafeArg(arg.node)) continue;
        const res = c.semaExpr(arg.node, .{}) catch |err| {
            if (err != error.CompileError or c.compiler.ct_limit_reached) return err;
            // The type of the argument depends on the parameter after all (a template that infers from the target), so
            // the call is not checked.
            c.compiler.dropReportsFrom(report_start);
            return;
        };
        args[i] = .{ .type = .probe_resolved, .data = .{ .pre_resolved = res }, .resolve_t = .null, .res = undefined, .node = arg.node };
    }
    return checkAmbiguousArgs(c, func_sym, args, &.{}, pre_args, end_args, nargs, node);
}

/// `checkAmbiguousCall` with the arguments to match (`probe_pre`, `probe_end`) and the ones that the call wrote.
fn checkAmbiguousArgs(c: *cy.Chunk, func_sym: *cy.sym.FuncSym, probe_pre: []const Argument, probe_end: []const *ast.Node,
    pre_args: []const Argument, end_args: []const *ast.Node, nargs: usize, node: *ast.Node) !void {
    const loc = try c.ir.allocArray(*ir.Expr, nargs);
    var matched: [8]*cy.Func = undefined;
    var num_matched: usize = 0;
    // The first pass of `matchFuncSym` picks an exact match. Only when there is none, the second pass picks the
    // first candidate that matches through implicit conversions.
    // A slice lent as a span (`spanArg`) is the last resort, after the second pass without it.
    const saved_span_args = c.no_span_args;
    defer c.no_span_args = saved_span_args;
    for ([_]bool{ true, false, false }, [_]bool{ false, false, true }) |exact, span| {
        c.no_span_args = if (span) null else CallArgs{ .pre = probe_pre, .end = probe_end };
        var next: ?*cy.Func = func_sym.first;
        while (next) |func| : (next = func.next) {
            if (func.info.const_eval_only) continue;
            if (num_matched == matched.len) break;
            const report_start = c.compiler.reports.items.len;
            var match_err: FuncMatchError = undefined;
            const res = tryRtOverload(c, func, probe_pre, probe_end, loc, exact, true, &match_err, node) catch |err| {
                // A compile-time limit is not a mismatch of the candidate: the next one would only run into it again.
                if (err != error.CompileError or c.compiler.ct_limit_reached) return err;
                c.compiler.dropReportsFrom(report_start);
                continue;
            };
            if (res != null) {
                matched[num_matched] = func;
                num_matched += 1;
            }
        }
        if (num_matched > 0) break;
    }
    return reportIfAmbiguous(c, func_sym, matched[0..num_matched], probe_pre, probe_end, pre_args, end_args, node);
}

/// Reports the call when the candidates that it matched (`matched`, in declaration order) leave the choice to the
/// declaration order.
fn reportIfAmbiguous(c: *cy.Chunk, func_sym: *cy.sym.FuncSym, matched: []*cy.Func, probe_pre: []const Argument,
    probe_end: []const *ast.Node, pre_args: []const Argument, end_args: []const *ast.Node, node: *ast.Node) !void {
    const num_matched = matched.len;
    if (num_matched < 2) return;
    // The call picks the first of the earliest round (`matchFuncSymAll`).
    if (literalRoundPositions(func_sym, probe_pre, probe_end)) |pos| {
        var pick: usize = 0;
        for (matched[1..num_matched], 1..) |func, i| {
            if (literalRound(func, pos, probe_pre, probe_end) < literalRound(matched[pick], pos, probe_pre, probe_end)) pick = i;
        }
        const func = matched[pick];
        std.mem.copyBackwards(*cy.Func, matched[1 .. pick + 1], matched[0..pick]);
        matched[0] = func;
    }
    for (matched[1..num_matched]) |other| {
        if (!moreSpecificSig(matched[0].sig, other.sig) and !interchangeableSigs(matched[0].sig, other.sig, pre_args, end_args)) {
            return reportAmbiguousCall(c, matched[0], other, pre_args, end_args, node);
        }
    }
}

fn reportAmbiguousCall(c: *cy.Chunk, picked: *cy.Func, other: *cy.Func, pre_args: []const Argument,
    end_args: []const *ast.Node, node: *ast.Node) anyerror {
    var names: [2][]const u8 = undefined;
    var name_bufs: [2]std.Io.Writer.Allocating = .{ .init(c.alloc), .init(c.alloc) };
    defer for (&name_bufs) |*b| b.deinit();
    for ([_]*cy.Func{ picked, other }, 0..) |func, i| {
        const w = &name_bufs[i].writer;
        try w.writeAll("fn ");
        try cy.sym.writeFuncName(c.sema, w, func, .{ .from = c });
        try c.sema.writeFuncSigStr(w, func.sig, c);
        names[i] = name_bufs[i].written();
    }

    // The hint converts the first argument whose parameter differs. Converting it to one of the two types picks that
    // overload.
    var hint: []const u8 = "";
    defer if (hint.len > 0) c.alloc.free(hint);
    const call_src = c.nodeString(node);
    for (picked.sig.params(), other.sig.params(), 0..) |pp, op, i| {
        if (pp.get_type().id() == op.get_type().id()) continue;
        const arg_n = if (i < pre_args.len) pre_args[i].node else end_args[i - pre_args.len];
        if (arg_n.src() != node.src() or arg_n.pos() < node.pos() or arg_n.end() > node.end()) break;
        if (call_src.len > 80 or std.mem.indexOfScalar(u8, call_src, '\n') != null) break;
        const before = call_src[0 .. arg_n.pos() - node.pos()];
        const arg_src = c.nodeString(arg_n);
        const after = call_src[arg_n.end() - node.pos() ..];
        const conv1 = try convertedArg(c, pp.get_type(), arg_src);
        defer c.alloc.free(conv1);
        const conv2 = try convertedArg(c, op.get_type(), arg_src);
        defer c.alloc.free(conv2);
        hint = try std.fmt.allocPrint(c.alloc, " Write `{s}{s}{s}` or `{s}{s}{s}`.", .{
            before, conv1, after, before, conv2, after,
        });
        break;
    }
    return c.reportErrorFmt("The call is ambiguous: both `{}` and `{}` match, and neither is more specific.{}", &.{ v(names[0]), v(names[1]), v(hint) }, node);
}

/// The source of `arg_src` converted to `type_`: `?int(x)`, or `as[!int] x` for a result type, since `!int(x)` is
/// `not int(x)`.
fn convertedArg(c: *cy.Chunk, type_: *cy.Type, arg_src: []const u8) ![]const u8 {
    const name = try c.sema.allocTypeName(type_);
    defer c.alloc.free(name);
    if (type_.kind() == .result) {
        return std.fmt.allocPrint(c.alloc, "as[{s}] {s}", .{ name, arg_src });
    }
    return std.fmt.allocPrint(c.alloc, "{s}({s})", .{ name, arg_src });
}

/// Whether each parameter of `a` is the same as that of `b` or narrower: `T` is narrower than `?T` and `!T`.
fn moreSpecificSig(a: *cy.FuncSig, b: *cy.FuncSig) bool {
    const a_params = a.params();
    const b_params = b.params();
    if (a_params.len != b_params.len) return false;
    for (a_params, b_params) |ap, bp| {
        const at = ap.get_type();
        const bt_ = bp.get_type();
        if (at.id() == bt_.id()) continue;
        switch (bt_.kind()) {
            .option => if (bt_.cast(.option).child_t.id() == at.id()) continue,
            .result => if (bt_.cast(.result).child_t.id() == at.id()) continue,
            else => {},
        }
        return false;
    }
    return true;
}

/// Whether the parameters of `a` and `b` only differ in pairs that are not ambiguous by design, also inside `?T`:
/// - Two number types. `float(x)` with an `i32` takes `float` before `int`, and the value is the same.
/// - `str` and an integer at a string literal argument. A one-character literal is a string first and a rune only where
///   no string fits (`s.index('\n')` with `byte`, `v['n']` with an `int` index).
fn interchangeableSigs(a: *cy.FuncSig, b: *cy.FuncSig, pre_args: []const Argument, end_args: []const *ast.Node) bool {
    const a_params = a.params();
    const b_params = b.params();
    if (a_params.len != b_params.len) return false;
    if (a_params.len != pre_args.len + end_args.len) return false;
    for (a_params, b_params, 0..) |ap, bp, i| {
        const arg_n = if (i < pre_args.len) pre_args[i].node else end_args[i - pre_args.len];
        var at = ap.get_type();
        var bt_ = bp.get_type();
        if (at.id() == bt_.id()) continue;
        if (at.kind() == .option and bt_.kind() == .option) {
            at = at.cast(.option).child_t;
            bt_ = bt_.cast(.option).child_t;
        }
        if (isNumberOrRaw(at) and isNumberOrRaw(bt_)) continue;
        // A string literal: `str` against an integer, each also inside `?T` or `!T` (`f(a int)` and `f(a ?str)`).
        if (isRuneableLit(arg_n)) {
            const au = unwrapOptResult(ap.get_type());
            const bu = unwrapOptResult(bp.get_type());
            if ((au.id() == bt.Str and isRuneInt(bu)) or (isRuneInt(au) and bu.id() == bt.Str)) continue;
        }
        return false;
    }
    return true;
}

/// Tries one runtime overload candidate. On a mismatch the locals and statements generated while matching are discarded.
fn matchRtOverload(c: *cy.Chunk, func: *cy.Func, pre_args: []const Argument, end_args: []const *ast.Node,
    loc: []*ir.Expr, exact: bool, match_err: *FuncMatchError, node: *ast.Node) !?FuncSymResult {
    return tryRtOverload(c, func, pre_args, end_args, loc, exact, false, match_err, node);
}

/// Undoes what was generated since the marks by matching a candidate, or by analyzing an argument for
/// `checkAmbiguousCall`.
fn undoProbe(c: *cy.Chunk, mark: sema_move.UndoMark, var_start: usize, saved_take: ?sema_move.GlobalTake,
    start_stmt: ?*ir.Stmt, alias_mark: cy.sema_alias.StmtMark) void {
    // What the candidate recorded for the runtime exclusivity check.
    cy.sema_alias.resetStmt(c, alias_mark);
    c.ir.borrow_roots.items.len = @min(c.ir.borrow_roots.items.len, alias_mark.borrow_roots);
    // A local that an argument moved is alive again for the next candidate.
    sema_move.undoMoves(c, mark, var_start);
    // Discard any locals created during matching.
    if (var_start < c.varStack.items.len) {
        sema_borrow.truncateBorrowLoans(c, var_start);
        c.varStack.items.len = var_start;
        cy.sema_alias.dropHolds(c, var_start);
    }
    // The hidden locals of a take (`sema_move.takeGlobal`) went with them. The next candidate takes again.
    c.global_take = saved_take;
    if (start_stmt != null) {
        // TODO: Also remove the statements and expressions generated.
        start_stmt.?.next = null;
        c.ir.curBlock().last = start_stmt.?;
    } else {
        c.ir.curBlock().last = null;
    }
}

/// An analysis whose result may be dropped: the left side of `op=` analyzed to look for an `op=` method
/// (`sema_call.semaOpAssignMethodOn`), or a path analyzed to see whether it is a place (`sema_assign.holdOperand`).
/// `discard` takes back the statements, locals and moves that it generated, as for an overload candidate that does not
/// match. A statement left behind can hold a value that nothing takes, such as the copy of a key that a map with a
/// user `hash` holds while it looks for the entry (`sema_alias.markMapEntry`, N-181). `keep` keeps them.
pub const Probe = struct {
    start_stmt: ?*ir.Stmt,
    var_start: usize,
    saved_take: ?sema_move.GlobalTake,
    alias_mark: cy.sema_alias.StmtMark,
    undo_mark: sema_move.UndoMark,

    pub fn begin(c: *cy.Chunk) !Probe {
        return .{
            .start_stmt = c.ir.curBlock().last,
            .var_start = c.varStack.items.len,
            .saved_take = c.global_take,
            .alias_mark = cy.sema_alias.stmtMark(c),
            .undo_mark = try sema_move.beginUndo(c),
        };
    }

    pub fn discard(self: Probe, c: *cy.Chunk) void {
        undoProbe(c, self.undo_mark, self.var_start, self.saved_take, self.start_stmt, self.alias_mark);
        sema_move.endUndo(c, self.undo_mark);
    }

    pub fn keep(self: Probe, c: *cy.Chunk) void {
        sema_move.endUndo(c, self.undo_mark);
    }
};

/// Tries one runtime overload candidate and discards what it generated on a mismatch. With `probe`, that is discarded
/// whether the candidate matches or not, and also on an error. The result then only tells whether it matched.
fn tryRtOverload(c: *cy.Chunk, func: *cy.Func, pre_args: []const Argument, end_args: []const *ast.Node,
    loc: []*ir.Expr, exact: bool, probe: bool, match_err: *FuncMatchError, node: *ast.Node) !?FuncSymResult {

    // Save last statement to clear any that were added on a mismatch.
    const start_stmt = c.ir.curBlock().last;
    const var_start = c.varStack.items.len;
    const saved_take = c.global_take;
    const alias_mark = cy.sema_alias.stmtMark(c);
    const undo_mark = try sema_move.beginUndo(c);
    defer sema_move.endUndo(c, undo_mark);
    errdefer if (probe) undoProbe(c, undo_mark, var_start, saved_take, start_stmt, alias_mark);
    // The compile-time steps of a candidate whose analysis is discarded do not count: the candidate that is kept
    // analyzes the arguments again.
    const saved_steps = c.compiler.ct_eval_steps;

    if (try matchOverloadedFunc(c, func, pre_args, end_args, loc, exact, match_err, node)) |res| {
        if (probe) {
            undoProbe(c, undo_mark, var_start, saved_take, start_stmt, alias_mark);
            c.compiler.ct_eval_steps = saved_steps;
        }
        return .{
            .func = res.func,
            .kind = .rt,
            .data = .{ .rt = .{
                .args = loc.ptr,
                .nargs = @intCast(res.nargs),
                .ret_parent_scope_local = res.ret_parent_scope_local,
            }},
        };
    }

    undoProbe(c, undo_mark, var_start, saved_take, start_stmt, alias_mark);
    c.compiler.ct_eval_steps = saved_steps;
    return null;
}

pub fn matchFuncCt(c: *cy.Chunk, func: *cy.Func, pre_args: []const Argument, end_args: []const *ast.Node, cstr: cte.CallCstr, node: *ast.Node) !FuncResult {
    try sema_resolve.ensure_resolved_func(c, func, true, node);
    switch (func.type) {
        .generic => {
            var match_err: FuncMatchError = undefined;
            const res = (try matchGenericFuncCt(c, func.data.generic, pre_args, end_args, cstr, false, &match_err, node)) orelse {
                return reportCallFuncMismatch2(c, pre_args, end_args, func, match_err, node);
            };
            return .{
                .func = res.func,
                .kind = .ct,
                .data = .{ .ct = res.res },
            };
        },
        .reserved => {
            const name = try c.sema.newFuncName(c.alloc, func, .{});
            defer c.alloc.free(name);
            return c.reportErrorFmt("The function `{}` is reserved and cannot be called.", &.{v(name)}, node);
        },
        .host_builtin => {
            const ptr = func.data.host_builtin.eval orelse {
                const name = try c.sema.newFuncName(c.alloc, func, .{});
                defer c.alloc.free(name);
                return c.reportErrorFmt("Cannot evaluate `{}` as a constant.", &.{v(func.name())}, node);
            };
            std.debug.assert(pre_args.len == 0);
            if (end_args.len != func.sig.params_len) {
                const name = try c.sema.newFuncName(c.alloc, func, .{});
                defer c.alloc.free(name);
                return c.reportErrorFmt("Expected {} arguments for `{}`, found {}.", &.{v(func.sig.params_len), v(func.name()), v(end_args.len)}, node);
            }
            const ctx = cy.BuiltinContext{
                .func = func, 
                .args = end_args.ptr,
                .node = node,
            };
            const res = ptr(c, &ctx);
            if (res.type.id() == bt.Null) {
                return error.CompileError;
            }
            try sema_type.ensure_eval_eligible_type(c, res.type, node);
            return .{
                .func = func,
                .kind = .ct,
                .data = .{ .ct = sema.ExprResult.initCtValue(res) },
            };
        },
        else => {
            var match_err: FuncMatchError = undefined;
            const res = (try matchFuncSigCt(c, func.sig, pre_args, end_args, cstr, &match_err, node)) orelse {
                return reportCallFuncMismatch2(c, pre_args, end_args, func, match_err, node);
            };
            const ct_args = c.valueStack.items[res.arg_start..];
            defer {
                // No destruction after const eval call.
                // Unlike runtime, compile-time callsite doesn't try to manage an eval_ref (all arguments are copied to the callee).
                c.valueStack.items.len = res.arg_start;
                c.typeStack.items.len = res.argt_start;
            }
            const ct_res = try cte.evalCall(c, func, ct_args, node);
            if (cstr.req_value and ct_res.resType != .ct_value) {
                return c.reportErrorFmt("Expected a compile-time value.", &.{}, node);
            }
            return .{
                .func = func,
                .kind = .ct,
                .data = .{ .ct = ct_res },
            };
        }
    }
}

fn matchOverloadedFuncCt(c: *cy.Chunk, func: *cy.Func, pre_args: []const Argument, end_args: []const *ast.Node, req_value: bool, match_err: *FuncMatchError, node: *ast.Node) !?FuncResult {
    try sema_resolve.ensure_resolved_func(c, func, true, node);
    const call_cstr = cte.CallCstr{
        .req_value = req_value,
    };

    if (func.type == .generic) {
        const res = try matchGenericFuncCt(c, func.data.generic, pre_args, end_args, call_cstr, true, match_err, node) orelse {
            return null;
        };
        return .{
            .func = res.func,
            .kind = .ct,
            .data = .{ .ct = res.res },
        };
    } else {
        const res = (try matchFuncSigCt(c, func.sig, pre_args, end_args, call_cstr, match_err, node)) orelse {
            return null;
        };
        defer {
            // As for a call that is not overloaded, the callee owns the arguments: the parameters of the body and a
            // non-generic host function release them. Releasing a reference argument here too freed it twice (N-276).
            c.valueStack.items.len = res.arg_start;
            c.typeStack.items.len = res.argt_start;
        }

        // The exact pass is over: the body matches its calls as usual.
        const saved_exact = c.ct_exact_pass;
        c.ct_exact_pass = false;
        defer c.ct_exact_pass = saved_exact;
        const ct_res = try cte.evalCall(c, func, c.valueStack.items[res.arg_start..], node);
        if (req_value and ct_res.resType != .ct_value) {
            return c.reportErrorFmt("Expected a compile-time value.", &.{}, node);
        }
        return .{
            .func = func,
            .kind = .ct,
            .data = .{ .ct = ct_res },
        };
    }
}

const MatchOverloadedFuncResult = struct {
    func: *cy.Func,
    nargs: usize,
    ret_parent_scope_local: ?u32,
};

fn matchOverloadedFunc(c: *cy.Chunk, func: *cy.Func, pre_args: []const Argument,
    end_args: []const *ast.Node, args: []*ir.Expr, exact: bool, match_err: *FuncMatchError, node: *ast.Node) !?MatchOverloadedFuncResult {

    if (func.type == .generic) {
        if (exact) {
            // Generic candidates are only considered in the second pass.
            match_err.* = FuncMatchError.init(undefined, 0, undefined);
            return null;
        }
        const res = (try matchGenericFuncRt(c, func, pre_args, end_args, args, true, match_err, node)) orelse {
            return null;
        };
        return .{
            .func = res.func,
            .nargs = res.nargs,
            .ret_parent_scope_local = res.ret_parent_scope_local,
        };
    } else {
        c.match_callee = func;
        const res = (try matchFuncSig(c, func.sig, pre_args, end_args, args, true, exact, match_err)) orelse {
            return null;
        };
        return .{
            .func = func,
            .nargs = args.len,
            .ret_parent_scope_local = res.ret_parent_scope_local,
        };
    }
}

/// An argument of a `sink` param that is a whole local moves into the call. Another place (`b.name`, `xs[0]`) stays
/// where it is: `ownOrManageArg` copies it. So does a param that the caller lends.
/// The move is checked as `move x` (`sema_move.semaMove`): not out of a loop, not while a borrow of the local is alive.
fn sinkLocal(c: *cy.Chunk, arg: sema.ExprResult, node: *ast.Node) !sema.ExprResult {
    if (arg.resType != .value_local or arg.owned) return arg;
    if (isLentParam(c, arg.data.value_local)) return arg;
    return sema_move.semaMove(c, arg, node);
}

fn isLentParam(c: *cy.Chunk, id: sema.LocalId) bool {
    const local = c.varStack.items[id];
    return local.type == .local and local.inner.local.isParam and local.inner.local.lent;
}

/// Whether the argument is read through a raw pointer of the program (`buf[i]` or `p.*` of a `Ptr[T]`). It is lent
/// without a copy: what a raw pointer points to is kept alive by the program, as for any other use of it. An element
/// of a list or a span is also read through a pointer (a call of `Span.@index_addr`), but it is checked like a borrow
/// and copied.
fn isRawPointerRead(arg: sema.ExprResult) bool {
    return !arg.owned and isRawPointerReadIr(arg.ir);
}

pub fn isRawPointerReadIr(expr: *ir.Expr) bool {
    if (expr.code != .deref) return false;
    const ptr = expr.cast(.deref).expr;
    if (!isRawPointer(ptr.type)) return false;
    // `p.*`, or `buf[i]`, whose address `Ptr.@index_addr` computes.
    return ptr.code == .local or (ptr.code == .bitcast and ptr.cast(.bitcast).expr.code == .add);
}

fn isRawPointer(t: *cy.Type) bool {
    return t.kind() == .pointer and !t.cast(.pointer).ref;
}

pub fn ownOrManageArg(c: *cy.Chunk, arg: sema.ExprResult, sink: bool, node: *ast.Node) !sema.ExprResult {
    if (arg.resType == .infer_error) {
        return arg;
    }
    // A type that the caller lends (`Type.lentByCaller`: `^T`, a function, `str`) is managed from the caller side.
    // Other types, and an argument of a `sink` param, are copied and managed from the callee side.
    if (arg.type.lentByCaller() and !sink) {
        // A string literal owns no memory (`ir.String`). A local whose value is taken (`semaPlaceSubst`) is managed
        // like a temporary.
        if ((arg.resType == .value_local and !arg.owned) or arg.ir.code == .string or isRawPointerRead(arg)) {
            return arg;
        } else {
            const res = try sema_move.semaOwn(c, arg, node);
            return sema_move.semaManage(c, res, node);
        }
    } else {
        return sema_move.semaOwn(c, arg, node);
    }
}

/// The arguments of a call that `spanArg` does not lend as a span yet (`Chunk.no_span_args`).
pub const CallArgs = struct {
    pre: []const Argument,
    end: []const *ast.Node,

    /// The arguments after `idx` that are not analyzed yet.
    pub fn after(self: CallArgs, idx: usize) []const *ast.Node {
        return self.end[@min((idx + 1) -| self.pre.len, self.end.len)..];
    }

    fn has(self: CallArgs, node: *ast.Node) bool {
        for (self.pre) |arg| {
            if (arg.node == node) return true;
        }
        return std.mem.indexOfScalar(*ast.Node, self.end, node) != null;
    }
};

/// A `[]T`, an `Array[T]` or a `[N]T` argument for a `[&]T` parameter is borrowed as a span: `f(xs)` is
/// `f(xs.span())`, as Rust takes `&Vec<T>` for `&[T]`. The call goes through the `span()` method, so a borrow of a
/// local and a temporary that must live through the call are those of `xs.span()`. Null when the argument is not lent.
fn spanArg(c: *cy.Chunk, res: sema.ExprResult, target_t: *cy.Type, node: *ast.Node) !?sema.ExprResult {
    const is_const = target_t.isInstanceOf(c.sema.const_span_tmpl);
    if (!is_const and !target_t.isInstanceOf(c.sema.span_tmpl)) return null;
    if (c.no_span_args) |args| {
        if (args.has(node)) return null;
    }
    const elem_t = target_t.sym().instance.?.params[0].asPtr(*cy.Type);
    const arg_t = res.type;
    if (is_const) {
        // A `[&]T` is lent read only, as `xs.const_span()`. A slice, an array and a vector become a `[&]T` first.
        if (arg_t.isInstanceOf(c.sema.span_tmpl)) {
            if (arg_t.sym().instance.?.params[0].asPtr(*cy.Type) != elem_t) return null;
            return try callMethod0(c, res, "const_span", node);
        }
        const span_t = try sema.get_span_type(c, elem_t);
        const span = (try spanArg(c, res, span_t, node)) orelse return null;
        return try callMethod0(c, span, "const_span", node);
    }
    const same_elem = if (arg_t.isInstanceOf(c.sema.slice_tmpl) or arg_t.isInstanceOf(c.sema.array_tmpl))
        arg_t.sym().instance.?.params[0].asPtr(*cy.Type) == elem_t
    else
        arg_t.kind() == .vector and arg_t.cast(.vector).elem_t == elem_t;
    if (!same_elem) return null;
    const sym = try c.accessResolvedSymOrFail(arg_t, "span", node);
    const func_sym = try cy.sema_call.requireFuncSym(c, sym, node);
    return try c.semaCallFuncSymRec(func_sym, node, res, &.{}, false, node);
}

fn callMethod0(c: *cy.Chunk, rec: sema.ExprResult, name: []const u8, node: *ast.Node) !sema.ExprResult {
    const sym = try c.accessResolvedSymOrFail(rec.type, name, node);
    const func_sym = try cy.sema_call.requireFuncSym(c, sym, node);
    return try c.semaCallFuncSymRec(func_sym, node, rec, &.{}, false, node);
}

fn resolveRtArg(c: *cy.Chunk, arg: Argument, node: *ast.Node, opt_target: ?sema.FuncParam, overloaded: bool, fit_target: bool) !sema.ExprResult {
    if (arg.resolve_t == .rt) {
        return arg.res.rt;
    }
    switch (arg.type) {
        .standard => {
            if (opt_target) |target| {
                const target_t = target.get_type();
                var res = try c.semaExpr(node, .{
                    .target_t = target_t,
                    .reqTypeCstr = false,
                    .fit_target = fit_target,
                    .return_infer_error = overloaded,
                });
                if (res.resType == .infer_error) {
                    return res;
                }
                if (fit_target and !target.sink) {
                    if (try spanArg(c, res, target_t, node)) |span| res = span;
                }

                if (target.sink) return sinkLocal(c, res, node);
                return res;
            } else {
                const res = try c.semaExpr(node, .{
                    .return_infer_error = overloaded,
                });
                return res;
            }
        },
        .pre_resolved => {
            return arg.data.pre_resolved;
        },
        .ct_once => {
            // Only compile-time matching sees one. As written, if another path gets it.
            return resolveRtArg(c, Argument.init(node), node, opt_target, overloaded, fit_target);
        },
        .probe_resolved => {
            var res = arg.data.pre_resolved;
            const target = opt_target orelse return res;
            const target_t = target.get_type();
            if (!fit_target or res.type.id() == target_t.id()) return res;
            if (try sema_lit.semaFitTarget(c, res, target_t, node)) |fit| res = fit;
            if (!target.sink) {
                if (try spanArg(c, res, target_t, node)) |span| res = span;
            }
            return res;
        },
        .receiver => {
            if (opt_target) |target| {
                if (target.sink) {
                    if (arg.data.receiver.type.id() == target.get_type().id()) {
                        return sinkLocal(c, arg.data.receiver, node);
                    }
                }
                const target_t = target.get_type();
                if (target_t.id() == bt.Error and cy.types.errSetOf(arg.data.receiver.type) != null) {
                    // A method of `error` on a value of an error set (`err.sym()`).
                    return cy.sema_err.toOpenError(c, arg.data.receiver, node);
                }
                if (target_t.kind() == .pointer) {
                    if (target_t.cast(.pointer).ref) {
                        const child_t = target_t.cast(.pointer).child_t;
                        if (arg.data.receiver.type != target_t) {
                            // Not the exact pointer type but matches a distinct pointer type.
                            const rec_t = arg.data.receiver.type;
                            if (rec_t.kind() == .pointer) {
                                const rec_pt = rec_t.cast(.pointer);
                                if (rec_pt.ref and rec_pt.child_t == child_t) {
                                    return sema.ExprResult.init(arg.data.receiver.ir, target_t);
                                }
                            }
                        }
                    } else {
                        const child_t = target_t.cast(.pointer).child_t;
                        if (arg.data.receiver.type != target_t) {
                            const rec_t = arg.data.receiver.type;
                            if (rec_t.kind() == .pointer) {
                                const rec_pt = rec_t.cast(.pointer);
                                if (!rec_pt.ref and rec_pt.child_t == child_t) {
                                    return sema.ExprResult.init(arg.data.receiver.ir, target_t);
                                }
                            }
                        }
                    }
                } else if (target_t.kind() == .borrow) {
                    const target_child_t = target_t.cast(.borrow).child_t;
                    if (arg.data.receiver.type == target_child_t) {
                        // Implicit T -> &T
                        const rec = try sema_move.semaManage(c, arg.data.receiver, node);
                        const addressable = try sema_move.semaEnsureAddressable(c, rec, node);
                        if (addressable.recParentLocal()) |parent_local| {
                            try sema_borrow.checkSharedBorrowOf(c, parent_local, node);
                        }
                        return sema_expr.semaAddressOf(c, addressable, target_t, node);
                    }
                    if (arg.data.receiver.type != target_t) {
                        // Not the exact pointer type but matches a distinct pointer type.
                        const rec_t = arg.data.receiver.type;
                        // Implicit ^T -> &T
                        // Implicit *T -> &T
                        if (rec_t.kind() == .pointer) {
                            const rec_pt = rec_t.cast(.pointer);
                            if (rec_pt.child_t == target_child_t) {
                                var new_rec = try sema_move.semaManage(c, arg.data.receiver, node);
                                new_rec.type = target_t;
                                return new_rec;
                            }
                        }
                        // NOTE: This implicit conversion is only possible if the function doesn't have a `&|T` parameter.
                        //       Multiple `&T` are allowed because they are guaranteed to not outlive the receiver `&|T`.
                        // TODO: Check that no other parameter accepts `&|T`.
                        // &&T -> &T
                        if (rec_t.kind() == .ex_borrow) {
                            const borrow = rec_t.cast(.ex_borrow);
                            if (borrow.child_t == target_child_t) {
                                // Keeps the local it borrows from, so a `scope` result is bound to the owner.
                                var new_rec = arg.data.receiver;
                                new_rec.type = target_t;
                                return new_rec;
                            }
                        }
                    }
                } else if (target_t.kind() == .ex_borrow) {
                    const target_child_t = target_t.cast(.ex_borrow).child_t;
                    if (arg.data.receiver.type == target_child_t) {
                        // T -> &&T
                        try sema_borrow.checkExBorrowConst(c, arg.data.receiver, node);
                        const rec = try sema_move.semaManage(c, arg.data.receiver, node);
                        return sema_borrow.sema_ex_borrow2(c, rec, target_t, node);
                    }
                    if (arg.data.receiver.type.kind() == .pointer) {
                        const pointer = arg.data.receiver.type.cast(.pointer);

                        if (pointer.child_t == target_child_t) {
                            if (!pointer.ref) {
                                // *T -> &&T
                                try sema_borrow.checkExclusiveReceiver(c, arg.data.receiver.ir, node);
                                var new_rec = try sema_move.semaManage(c, arg.data.receiver, node);
                                new_rec.type = target_t;
                                return new_rec;
                            }
                        }
                    }
                } else if (target_t.kind() != .generic_trait) {
                    // &T -> T, &&T -> T: a method that takes the receiver by value (`fn (P) val()`, the `@slice` of
                    // `[&]T`) is called with a copy of the value that the borrow points to, like `p.*.val()`.
                    const rec_t = arg.data.receiver.type;
                    if ((rec_t.kind() == .borrow or rec_t.kind() == .ex_borrow) and rec_t.getRefLikeChild().? == target_t) {
                        if (target_t.info.no_copy) {
                            const name = try c.sema.allocTypeName(target_t);
                            defer c.alloc.free(name);
                            return c.reportErrorFmt("The method takes the receiver `{}` by value, and it cannot be copied out of the borrow. Declare the receiver as `&{}`.", &.{v(name), v(name)}, node);
                        }
                        const rec = try sema_move.semaManage(c, arg.data.receiver, node);
                        return sema_expr.semaDeref(c, rec, node);
                    }
                }
                if (target_t.kind() == .generic_trait) {
                    if (arg.data.receiver.type.kind() == .ref_trait) {
                        if (arg.data.receiver.type.cast(.ref_trait).generic.base.id() == target_t.id()) {
                            // A temporary `^Dyn` (`parse().area()`) is released after the call.
                            const rec = try sema_move.semaManage(c, arg.data.receiver, node);
                            return sema.ExprResult.init(rec.ir, target_t);
                        }
                    } else if (arg.data.receiver.type.kind() == .borrow_trait) {
                        if (arg.data.receiver.type.cast(.borrow_trait).generic.base.id() == target_t.id()) {
                            return sema.ExprResult.init(arg.data.receiver.ir, target_t);
                        }
                    }
                }

                return arg.data.receiver;
            } else {
                return arg.data.receiver;
            }
        },
        .skip => {
            return error.Unexpected;
        },
    }
}

fn getFuncTemplateParamType(c: *cy.Chunk, template: *cy.sym.FuncTemplate, ctx: *sema_resolve.ResolveContext, idx: usize, resolve_new_type: bool) !*cy.Type {
    if (idx == 0 and std.mem.eql(u8, template.func_params[idx].name_type.as_name(), "self")) {
        return template.head.parent.?.getStaticType().?;
    } else {
        const spec_idx = sema_resolve.indexOfTypedParam(template.func_params, idx).?;
        try sema_resolve.pushSavedResolveContext(c, ctx.*);
        defer ctx.* = sema_resolve.saveResolveContext(c);

        return try cte.eval_type2(c, resolve_new_type, template.func_params[spec_idx].type.?);
    }
}

/// Evaluates the type of a parameter with the template parameters that the arguments before it bound (`b []T`,
/// `f fn(T) -> %U`). Returns `null` when the type declares an infer parameter that is not bound yet. The caller then
/// resolves the argument first and infers the parameter from its type.
fn evalParamType(c: *cy.Chunk, template: *cy.sym.FuncTemplate, ctx: *sema_resolve.ResolveContext, idx: usize, resolve_new_type: bool) !?*cy.Type {
    const prev = ctx.infer_param;
    ctx.infer_param = .bound;
    defer ctx.infer_param = prev;
    return getFuncTemplateParamType(c, template, ctx, idx, resolve_new_type) catch |err| {
        if (err == error.FoundInferParam) {
            return null;
        }
        return err;
    };
}

/// The type of a parameter before its argument is analysed, to tell which parts of it are known.
/// An infer parameter that is not bound yet is the placeholder type `Sema.infer_t` for the evaluation, and
/// so is every later use of its name (`Pair[%U, U]`). A type that cannot be expanded with the placeholder
/// (`Map[%K, int]`, `[%N]T`) is the placeholder too, see `template.resolveTemplateArgs`.
/// The type is only looked at. It is not resolved.
fn evalParamTypeHint(c: *cy.Chunk, template: *cy.sym.FuncTemplate, ctx: *sema_resolve.ResolveContext, idx: usize) !?*cy.Type {
    const spec = paramTypeSpec(template, idx);
    var names: std.ArrayListUnmanaged([]const u8) = .empty;
    defer {
        for (names.items) |name| {
            ctx.unsetCtParam(c.heap, name);
        }
        names.deinit(c.alloc);
    }
    while (firstInferParam(spec, ctx)) |infer_n| {
        const name = infer_n.cast(.infer_param).name.as_name();
        try names.ensureUnusedCapacity(c.alloc, 1);
        try ctx.initCtParam2(c.alloc, name, c.sema.type_t, Value.initPtr(c.sema.infer_t));
        names.appendAssumeCapacity(name);
    }
    const saved_hint = c.infer_hint;
    c.infer_hint = true;
    defer c.infer_hint = saved_hint;
    return evalParamType(c, template, ctx, idx, false);
}

/// The type specifier of the parameter at `idx`.
fn paramTypeSpec(template: *cy.sym.FuncTemplate, idx: usize) *ast.Node {
    const spec_idx = sema_resolve.indexOfTypedParam(template.func_params, idx).?;
    return template.func_params[spec_idx].type.?;
}

/// Reports the first infer parameter of the parameter at `idx` that its argument did not bind.
fn reportCanNotInfer(c: *cy.Chunk, template: *cy.sym.FuncTemplate, ctx: *sema_resolve.ResolveContext, idx: usize, arg_n: *ast.Node) anyerror {
    const param_name = template.func_params[idx].name_type.as_name();
    if (firstInferParam(paramTypeSpec(template, idx), ctx)) |infer_n| {
        const name = infer_n.cast(.infer_param).name.as_name();
        return c.reportErrorFmt("Cannot infer the template parameter `{}` from the argument for `{}`. Declare it as its own parameter (`%{} type`) and pass the type in the call.", &.{v(name), v(param_name), v(name)}, arg_n);
    }
    return c.reportErrorFmt("Cannot infer a template parameter from the argument for `{}`. Declare it as its own parameter (`%T type`) and pass the type in the call.", &.{v(param_name)}, arg_n);
}

/// The signature of a function type: `fn(T) -> U`, `Func[fn(T) -> U]`, `&OpaqueFunc[fn(T) -> U]`.
pub fn funcSigOfType(type_: *cy.Type) ?*cy.FuncSig {
    switch (type_.kind()) {
        .func_ptr => return type_.cast(.func_ptr).sig,
        .func => return type_.cast(.func).sig,
        .borrow => {
            const child_t = type_.cast(.borrow).child_t;
            if (child_t.kind() == .func) {
                return child_t.cast(.func).sig;
            }
            return null;
        },
        else => return null,
    }
}

/// Resolves an inferred lambda (`|x| expr`) that is the argument of a parameter with infer parameters still to bind
/// (`f fn(T) -> %U`). Returns `null` when the argument is not such a lambda.
/// The parameters of the lambda take their types from the function type. The arguments before the lambda must give
/// those types. The result type is the type of the body. The caller then infers the parameter from the function type
/// of the lambda, like from any other function.
/// With `soft`, a lambda that the parameter cannot take is `error.InferMismatch` instead of a report.
fn resolveInferLambdaArg(c: *cy.Chunk, arg: Argument, template: *cy.sym.FuncTemplate, ctx: *sema_resolve.ResolveContext, idx: usize, soft: bool) !?sema.ExprResult {
    if (arg.type != .standard) {
        return null;
    }
    var block_lambda = false;
    var lambda_n = arg.node;
    if (lambda_n.type() == .lambda_cont_expr) {
        lambda_n = lambda_n.cast(.lambda_cont_expr).child;
    }
    switch (lambda_n.type()) {
        .lambda_expr => {
            if (lambda_n.cast(.lambda_expr).sig_t != .infer) return null;
        },
        .lambda_multi => {
            if (lambda_n.cast(.lambda_multi).sig_t != .infer) return null;
            block_lambda = true;
        },
        .lambda_cont => {
            if (lambda_n.cast(.lambda_cont).sig_t != .infer) return null;
            block_lambda = true;
        },
        else => return null,
    }

    const param_name = template.func_params[idx].name_type.as_name();
    const infer_n = firstInferParam(paramTypeSpec(template, idx), ctx) orelse return null;
    const name = infer_n.cast(.infer_param).name.as_name();

    const hint_t = (try evalParamTypeHint(c, template, ctx, idx)) orelse return null;
    const sig = funcSigOfType(hint_t) orelse return null;
    const lambda_params: []const *ast.FuncParam = if (block_lambda) lambdaMultiOf(lambda_n).params else lambda_n.cast(.lambda_expr).params;
    // The same count as `sema_expr.inferLambdaSig`. `|_|` is the lambda without parameters.
    var nparams: usize = 0;
    for (lambda_params) |param| {
        if (!param.template_param) nparams += 1;
    }
    if (sig.params().len == 0 and nparams == 1 and std.mem.eql(u8, lambda_params[0].name_type.as_name(), "_")) {
        nparams = 0;
    }
    if (soft and nparams != sig.params().len) {
        return error.InferMismatch;
    }
    if (nparams != sig.params().len) {
        return c.reportErrorFmt("Expected a lambda with `{}` parameter(s) for `{}`, found `{}`.", &.{v(sig.params().len), v(param_name), v(nparams)}, arg.node);
    }
    for (sig.params(), 0..) |param, i| {
        if (cy.template.usesInferPlaceholder(param.get_type())) {
            const lambda_param = lambda_params[i].name_type.as_name();
            return c.reportErrorFmt("Cannot infer the template parameter `{}` from the lambda for `{}`. The arguments before the lambda must give the type of the lambda parameter `{}`. Declare the types of the lambda (`fn(x T) -> U: ...`), or declare `%{} type` as its own parameter and pass the type in the call.", &.{v(name), v(param_name), v(lambda_param), v(name)}, arg.node);
        }
    }
    // Among overloads, a lambda must have the form of the parameter itself, like a function. A lambda that returns
    // `float` does not match `f fn(T) -> ?%U`, and the call goes on to the next overload.
    const form: sema_expr.InferRetForm = if (soft or c.rematch_template == template) .plain else inferRetForm(paramTypeSpec(template, idx));
    if (block_lambda) {
        if (lambda_n.type() == .lambda_cont) {
            // The block of the statement (`retry(p, |_|):`). Its statements clear `cur_cont_expr`.
            const cont_expr = c.cur_cont_expr orelse {
                return c.reportError("Expected a body for the lambda.", lambda_n);
            };
            defer c.cur_cont_expr = cont_expr;
            return try sema_expr.semaLambdaMultiInferRet(c, lambda_n, cont_expr.stmts, sig.params(), form, soft);
        }
        return try sema_expr.semaLambdaMultiInferRet(c, lambda_n, lambda_n.cast(.lambda_multi).stmts, sig.params(), form, soft);
    }
    return try sema_expr.semaLambdaInferRet(c, lambda_n, sig.params(), form);
}

/// The form around the result type of the function type in a parameter type (`f fn(T) -> !%U`,
/// `f &OpaqueFunc[fn() -> ?%T]`). A type alias (`f MapFn[T, %U]`) is not looked into.
fn inferRetForm(spec: *ast.Node) sema_expr.InferRetForm {
    var node = spec;
    while (true) {
        switch (node.type()) {
            .borrow => node = node.cast(.borrow).child,
            .ex_borrow => node = node.cast(.ex_borrow).child,
            .index_expr => {
                // `Func[fn(...)]`, `OpaqueFunc[fn(...)]`.
                const args = node.cast(.index_expr).args.slice();
                if (args.len != 1) return .plain;
                node = args[0];
            },
            .fn_type => {
                const ret = node.cast(.fn_type).ret orelse return .plain;
                return switch (ret.type()) {
                    // `!%U`, read as a unary `!`. Not `E!%U`: a lambda gets an open `!U`, which is not an `E!U`.
                    .unary_expr => if (ret.cast(.unary_expr).op == .lnot) .result else .plain,
                    // `%E!%U` takes the open `!U` too: `E` is bound to `error`.
                    .error_union => if (ret.cast(.error_union).err.type() == .infer_param) .result else .plain,
                    .option_type => .option,
                    else => .plain,
                };
            },
            else => return .plain,
        }
    }
}

fn lambdaMultiOf(node: *ast.Node) *ast.LambdaMulti {
    return if (node.type() == .lambda_cont) node.cast(.lambda_cont) else node.cast(.lambda_multi);
}

/// The first infer parameter (`%T`) in a type specifier that is not bound in `ctx`.
/// Visits the same nodes as `sema_type.findInferParams`.
fn firstInferParam(node: *ast.Node, ctx: ?*sema_resolve.ResolveContext) ?*ast.Node {
    switch (node.type()) {
        .infer_param => {
            if (ctx) |ctx_| {
                if (ctx_.hasCtParam(node.cast(.infer_param).name.as_name())) return null;
            }
            return node;
        },
        .index_expr => {
            for (node.cast(.index_expr).args.slice()) |arg| {
                if (firstInferParam(arg, ctx)) |res| return res;
            }
            return null;
        },
        .ref => return firstInferParam(node.cast(.ref).child, ctx),
        .borrow => return firstInferParam(node.cast(.borrow).child, ctx),
        .ex_borrow => return firstInferParam(node.cast(.ex_borrow).child, ctx),
        .option_type => return firstInferParam(node.cast(.option_type).child, ctx),
        .error_union => {
            const eu = node.cast(.error_union);
            return firstInferParam(eu.err, ctx) orelse firstInferParam(eu.child, ctx);
        },
        .unary_expr => {
            const unary = node.cast(.unary_expr);
            if (unary.op != .lnot) return null;
            return firstInferParam(unary.child, ctx);
        },
        .span_type => return firstInferParam(node.cast(.span_type).child, ctx),
        .slice_type => return firstInferParam(node.cast(.slice_type).child, ctx),
        .vector_type => {
            const vector_t = node.cast(.vector_type);
            return firstInferParam(vector_t.child, ctx) orelse firstInferParam(vector_t.n, ctx);
        },
        .partial_vector_type => {
            const vector_t = node.cast(.partial_vector_type);
            return firstInferParam(vector_t.child, ctx) orelse firstInferParam(vector_t.n, ctx);
        },
        .binExpr => {
            const bin = node.cast(.binExpr);
            return firstInferParam(bin.left, ctx) orelse firstInferParam(bin.right, ctx);
        },
        .fn_type => {
            const func_type = node.cast(.fn_type);
            for (func_type.params.slice()) |param| {
                if (firstInferParam(param.type orelse param.name_type, ctx)) |res| return res;
            }
            if (func_type.ret) |ret| {
                return firstInferParam(ret, ctx);
            }
            return null;
        },
        else => return null,
    }
}

/// Resolves an argument of a compile-time call for the template parameter at `param_idx`, and binds the infer
/// parameters of its type. With `overloaded`, an argument that does not fit is returned as `.incompat` instead of
/// reported: it does not have the type of its parameter, or its type does not have the form that the infer parameters
/// are bound from.
fn matchTemplateArgCt(c: *cy.Chunk, param: sema.FuncParam, arg: Argument, template: *cy.sym.FuncTemplate,
    template_ctx: *sema_resolve.ResolveContext, param_idx: usize, overloaded: bool) !Argument {

    const param_t = param.get_type();
    const ast_param = template.func_params[param_idx];

    if (ast_param.template_param) {
        // (%T type)
        var tparam_t: *cy.Type = undefined;
        {
            try sema_resolve.pushSavedResolveContext(c, template_ctx.*);
            defer template_ctx.* = sema_resolve.saveResolveContext(c);
            const type_idx = sema_resolve.indexOfTypedParam(template.func_params, param_idx).?;
            const type_node = template.func_params[type_idx].type.?;
            tparam_t = try cte.eval_type2(c, false, type_node);
            // The instance cache can only hash some types (N-189).
            try cy.template.check_ct_param_type(c, tparam_t, type_node);
        }

        const ct_value = if (arg.type == .ct_once)
            (try fitOnceArg(c, arg, tparam_t)) orelse return incompatArg(arg)
        else
            (try evalCtArg(c, arg.node, tparam_t, overloaded)) orelse return incompatArg(arg);
        var new_arg = arg;
        new_arg.resolve_t = .template;
        new_arg.res = .{ .template = ct_value };
        return new_arg;
    }
    var infer = param_t.id() == bt.Infer;
    var dep_target_t: ?*cy.Type = null;
    if (param_t.id() == bt.Dependent) {
        dep_target_t = try evalParamType(c, template, template_ctx, param_idx, true);
        // The type declares an infer parameter that is not bound yet (`p Pair[T, %U]`).
        infer = dep_target_t == null;
    }
    if (!infer) {
        const target_t: *cy.Type = dep_target_t orelse param_t;
        var ct_value: cy.TypeValue = undefined;

        switch (arg.type) {
            .receiver => {
                if (arg.data.receiver.type.id() != target_t.id()) {
                    if (target_t.kind() == .borrow) {
                        const borrow_target_t = target_t.cast(.borrow);
                        if (arg.data.receiver.type.id() == borrow_target_t.child_t.id()) {
                            // T -> &T.
                            if (arg.data.receiver.type.is_cte_boxed()) {
                                const ref = arg.data.receiver.data.ct_value.value;
                                ct_value = cy.TypeValue.init(target_t, ref);
                                var new_arg = arg;
                                new_arg.resolve_t = .ct;
                                new_arg.res = .{ .ct = ct_value };
                                return new_arg;
                            } else {
                                return c.reportError("TODO", arg.node);
                            }
                        }
                    }
                    return c.reportError("TODO", arg.node);
                } else {
                    // A copy, like `matchPreArgCt`: a user function owns its arguments and destructs them. Passing the
                    // receiver's value itself freed it twice.
                    ct_value = try c.heap.copy_value(arg.data.receiver.data.ct_value);
                    var new_arg = arg;
                    new_arg.resolve_t = .ct;
                    new_arg.res = .{ .ct = ct_value };
                    return new_arg;
                }
            },
            else => {
                if (target_t == c.sema.code_t) {
                    const val = cy.Value.initPtr(arg.node);
                    ct_value = cy.TypeValue.init(c.sema.code_t, val);
                } else if (arg.type == .ct_once) {
                    ct_value = (try fitOnceArg(c, arg, target_t)) orelse return incompatArg(arg);
                } else {
                    ct_value = (try evalCtArg(c, arg.node, target_t, overloaded)) orelse return incompatArg(arg);
                }
                var new_arg = arg;
                new_arg.resolve_t = .ct;
                new_arg.res = .{ .ct = ct_value };
                return new_arg;
            }
        }
    }

    // An argument evaluated once infers from the type of its value (N-275).
    const ct_value = if (arg.type == .ct_once) try c.heap.copy_value(try onceArgValue(c, arg)) else try cte.eval(c, arg.node);
    var keep = false;
    defer if (!keep) c.heap.destructValue(ct_value);
    const targ = cy.TypeValue.init(c.sema.type_t, Value.initPtr(ct_value.type));
    const prev_spec = c.infer_param_spec;
    c.infer_param_spec = paramTypeSpec(template, param_idx);
    defer c.infer_param_spec = prev_spec;
    inferCtArgs(c, targ, template, template_ctx, paramTypeSpec(template, param_idx), null, overloaded, arg.node) catch |err| {
        if (err == error.InferMismatch) {
            return incompatArg(arg);
        }
        return err;
    };
    // The parts of the parameter type that are not inferred are checked against the argument here.
    const target_t = (try evalParamType(c, template, template_ctx, param_idx, true)) orelse {
        return reportCanNotInfer(c, template, template_ctx, param_idx, arg.node);
    };
    if (ct_value.type.id() != target_t.id()) {
        if (overloaded) {
            return incompatArg(arg);
        }
        return sema_expr.reportIncompatType(c, target_t, ct_value.type, arg.node);
    }
    keep = true;

    var new_arg = arg;
    new_arg.resolve_t = .ct;
    new_arg.res = .{ .ct = ct_value };
    return new_arg;
}

/// `#[view] fn print(x %T)`: an argument that cannot be copied is borrowed, not moved.
fn hasViewAttr(template: *cy.sym.FuncTemplate) bool {
    if (template.decl.type() != .funcDecl) return false;
    for (template.decl.cast(.funcDecl).attrs.slice()) |attr| {
        if (attr.type == .view) return true;
    }
    return false;
}

/// Matches the argument `arg` to the parameter `param_idx` of `template` and returns it resolved.
///
/// With `overloaded`, an argument that the parameter cannot take is not reported: it is returned as `.incompat`.
/// That is an argument that does not have the type of the parameter, an inferred lambda whose body does not
/// have the result type of the parameter, a literal that cannot be made for the parameter, and an argument
/// whose type does not have the form that the infer parameters are bound from (`inferCtArgs`).
/// An error inside the argument is reported, and so is an error of the declaration. The argument of a compile-time
/// parameter (`%T type`) is the exception: one that fails to evaluate is `.incompat` (`evalCtArg`).
fn matchTemplateArg(c: *cy.Chunk, param: sema.FuncParam, arg: Argument, template: *cy.sym.FuncTemplate,
    template_ctx: *sema_resolve.ResolveContext, param_idx: usize, overloaded: bool, comptime sema_func: bool) !Argument {

    const param_t = param.get_type();
    const ast_param = template.func_params[param_idx];

    if (ast_param.template_param) {
        var tparam_t: *cy.Type = undefined;
        {
            try sema_resolve.pushSavedResolveContext(c, template_ctx.*);
            defer template_ctx.* = sema_resolve.saveResolveContext(c);
            const type_idx = sema_resolve.indexOfTypedParam(template.func_params, param_idx).?;
            const type_node = template.func_params[type_idx].type.?;
            tparam_t = try cte.eval_type2(c, false, type_node);
            // The instance cache can only hash some types (N-189).
            try cy.template.check_ct_param_type(c, tparam_t, type_node);
        }

        var ct_value: cy.TypeValue = undefined;
        if (arg.type == .pre_resolved and arg.data.pre_resolved.resType == .ct_value) {
            ct_value = arg.data.pre_resolved.data.ct_value;
            if (ct_value.type.id() != tparam_t.id()) {
                if (overloaded) {
                    return incompatArg(arg);
                }
                return sema_expr.reportIncompatType(c, tparam_t, ct_value.type, arg.node);
            }
            ct_value = try c.heap.copy_value(ct_value);
        } else {
            ct_value = (try evalCtArg(c, arg.node, tparam_t, overloaded)) orelse return incompatArg(arg);
        }
        var new_arg = arg;
        new_arg.resolve_t = .template;
        new_arg.res = .{ .template = ct_value };
        return new_arg;
    }

    var target: ?sema.FuncParam = null;

    var infer = param_t.id() == bt.Infer;
    if (param_t.id() == bt.Dependent) {
        if (try evalParamType(c, template, template_ctx, param_idx, true)) |target_t| {
            target = sema.FuncParam.init(target_t);
        } else {
            // The type declares an infer parameter that is not bound yet (`f fn(T) -> %U`).
            infer = true;
        }
    } else if (!infer) {
        target = param;
    }
    var res: sema.ExprResult = undefined;
    // A lambda that is checked here and then does not have the form of the parameter is dropped.
    const lambda_mark = sema_local.LambdaMark.take(c);
    if (infer) {
        const opt_res = resolveInferLambdaArg(c, arg, template, template_ctx, param_idx, overloaded) catch |err| {
            if (err == error.InferMismatch) {
                return incompatArg(arg);
            }
            return err;
        };
        res = opt_res orelse try resolveRtArg(c, arg, arg.node, null, overloaded, true);
        if (hasViewAttr(template)) {
            res = try sema_borrow.semaViewArg(c, res, arg.node);
        }
    } else {
        res = try resolveRtArg(c, arg, arg.node, target, overloaded, true);
    }
    if (res.resType == .infer_error) {
        // Only with `overloaded`.
        return incompatArg(arg);
    }

    if (infer) {
        if (cy.types.errSetOf(res.type) != null and paramTypeSpec(template, param_idx).type() == .infer_param) {
            // Generic code sees an error set as `error` (`print(err)`, `T == error`). There is no `%E`.
            res = try cy.sema_err.toOpenError(c, res, arg.node);
        }
        // Infer template params.
        const targ = cy.TypeValue.init(c.sema.type_t, Value.initPtr(res.type));
        const prev_spec = c.infer_param_spec;
        c.infer_param_spec = paramTypeSpec(template, param_idx);
        defer c.infer_param_spec = prev_spec;
        inferCtArgs(c, targ, template, template_ctx, paramTypeSpec(template, param_idx), null, overloaded, arg.node) catch |err| {
            if (err == error.InferMismatch) {
                try sema_local.dropLambdas(c, lambda_mark);
                return incompatArg(arg);
            }
            return err;
        };
        try sema_type.ensure_resolved_type(c, res.type, arg.node);

        // The parts of the parameter type that are not inferred (`T` in `f fn(T) -> %U`) are checked against
        // the argument below, with the type that the parameter has now.
        const target_t = (try evalParamType(c, template, template_ctx, param_idx, true)) orelse {
            return reportCanNotInfer(c, template, template_ctx, param_idx, arg.node);
        };
        if (res.type.id() != target_t.id()) {
            // A function for a `Func[fn(T) -> %U]` parameter.
            if (try sema_lit.semaFitTarget(c, res, target_t, arg.node)) |new| {
                res = new;
            } else if (!param.sink) {
                if (try spanArg(c, res, target_t, arg.node)) |span| res = span;
            }
        }
        target = sema.FuncParam.init(target_t);
    }
    if (!sema_func) {
        if (overloaded and res.resType != .infer_error and sema_move.ownCopiesNoCopy(c, res)) {
            return incompatArg(arg);
        }
        // A parameter whose type is inferred (`sink x %T`) or computed (`sink x T`) has no target above.
        if (param.sink) res = try sinkLocal(c, res, arg.node);
        res = try ownOrManageArg(c, res, param.sink, arg.node);
    }

    if (param_t.is_generic()) {
        var buf: [2]u8 = undefined;
        const anonymous_name = try std.mem.print(&buf, "{}", .{param_idx});
        const idx = template.indexOfParam(anonymous_name).?;
        try template_ctx.initCtParam2(c.alloc, template.params[idx].name, c.sema.type_t, Value.initPtr(res.type));
        if (!try sema_type.implements(c, res.type, param.get_type().cast(.generic_trait), arg.node)) {
            if (overloaded) {
                return incompatArg(arg);
            }
            return sema_expr.reportIncompatType(c, param.get_type(), res.type, arg.node);
        }
    } else {
        const ct_compat = cy.types.isTypeCompat(c.compiler, res.type, target.?.get_type());
        if (!ct_compat) {
            if (overloaded) {
                return incompatArg(arg);
            }
            if (arg.type == .receiver) {
                var hint_buf: [256]u8 = undefined;
                const hint = refReceiverHint(c, target.?.get_type(), res.type, arg.node, if (res.resType == .value or res.resType == .value_field) res.ir else null, template.head.name(), &hint_buf);
                if (hint.len > 0) {
                    const exp_name = try c.sema.allocTypeName(target.?.get_type());
                    defer c.alloc.free(exp_name);
                    const act_name = try c.sema.allocTypeName(res.type);
                    defer c.alloc.free(act_name);
                    return c.reportErrorFmt("Expected type `{}`, found `{}`.{}", &.{v(exp_name), v(act_name), v(hint)}, arg.node);
                }
            }
            // A parameter that infers template parameters (`f Func[fn(T) -> %U]`) is named as it is written.
            const closure_hint = if (infer)
                try sema_hint.funcTemplateParamHint(c, target.?.get_type(), c.nodeString(paramTypeSpec(template, param_idx)), res.type, arg.node)
            else
                try sema_hint.funcValueHint(c, target.?.get_type(), res.type, arg.node, .param);
            if (closure_hint.len > 0) {
                const exp_name = try c.sema.allocTypeName(target.?.get_type());
                defer c.alloc.free(exp_name);
                const act_name = try c.sema.allocTypeName(res.type);
                defer c.alloc.free(act_name);
                return c.reportErrorFmt("Expected type `{}`, found `{}`.{}", &.{v(exp_name), v(act_name), v(closure_hint)}, arg.node);
            }
            return sema_expr.reportIncompatType(c, target.?.get_type(), res.type, arg.node);
        }
    }

    var resolved_arg = arg;
    resolved_arg.res = .{ .rt = res };
    resolved_arg.resolve_t = .rt;
    return resolved_arg;
}

/// Evaluates a compile-time argument for a parameter of type `target_t`. With `overloaded`, an argument of another
/// type is null instead of a type error. So is an argument that cannot be evaluated at compile time, such as a local, a
/// lambda or an initializer that the parameter's type cannot be made from (N-186): the next overload takes it at run
/// time. An argument whose evaluation fails (`10 / K` with `K` zero, a call
/// that panics) is reported, and so is an error that the evaluation runs into outside of the argument, such as a
/// template that does not expand.
fn evalCtArg(c: *cy.Chunk, node: *ast.Node, target_t: *cy.Type, overloaded: bool) !?cy.TypeValue {
    if (!overloaded) {
        return try cte.evalCheck(c, node, target_t);
    }
    var cstr = cte.ExprCstr.init_check(target_t);
    cstr.check = false;
    const report_start = c.compiler.reports.items.len;
    const saved_unevaluable = c.compiler.ct_unevaluable;
    c.compiler.ct_unevaluable = null;
    defer c.compiler.ct_unevaluable = saved_unevaluable;
    const expr = cte.evalExpr(c, node, cstr) catch |err| {
        if (err != error.CompileError or c.compiler.ct_limit_reached or !isUnevaluableReport(c, report_start, node)) return err;
        c.compiler.dropReportsFrom(report_start);
        return null;
    };
    const val = try cte.exprToValue(c, expr, node);
    if (val.type.id() != target_t.id()) {
        c.heap.destructValue(val);
        return null;
    }
    return val;
}

/// Whether the last report since `report_start` says that a part of the argument `arg_n` cannot be evaluated at compile
/// time (`Compiler.ct_unevaluable`).
fn isUnevaluableReport(c: *cy.Chunk, report_start: usize, arg_n: *ast.Node) bool {
    const marked = c.compiler.ct_unevaluable orelse return false;
    const num_reports = c.compiler.reports.items.len;
    if (num_reports == 0 or marked.report != num_reports - 1 or marked.report < report_start) return false;
    const n = marked.node;
    return n.src() == arg_n.src() and n.pos() >= arg_n.pos() and n.end() <= arg_n.end();
}

/// Returns `arg` marked as an argument that the overload does not take (`matchTemplateArg`).
fn incompatArg(arg: Argument) Argument {
    var incompat_arg = arg;
    incompat_arg.resolve_t = .incompat;
    incompat_arg.res = .{ .incompat = {} };
    return incompat_arg;
}

// Returns an owned copy of the argument, unless it obtains a borrow to a receiver.
fn matchPreArgCt(c: *cy.Chunk, arg: Argument, param: sema.FuncParam, req_value: bool, out_match: *bool) !cy.TypeValue {
    const param_t = param.get_type();
    var ct_value: cy.TypeValue = undefined;
    if (arg.type == .receiver) {
        if (arg.data.receiver.resType != .ct_value) {
            return c.reportErrorFmt("Expected a compile-time value.", &.{}, arg.node);
        }
        const rec = arg.data.receiver.data.ct_value;

        // T -> T
        if (rec.type.id() == param_t.id()) {
            out_match.* = true;
            return c.heap.copy_value(rec);
        }

        if (param_t.kind() == .borrow or param_t.kind() == .ex_borrow) {
            const param_child_t = param_t.getRefLikeChild().?;

            if (param_child_t.id() == rec.type.id()) {
                // T -> &T, T -> &&T: the method changes the value in its box (a compile-time local).
                out_match.* = true;
                if (param_child_t.is_cte_boxed()) {
                    return cy.TypeValue.init(param_t, rec.value);
                } else {
                    // Find some way to have a stable primitive argument.
                    const type_name = try c.sema.allocTypeName(param_t);
                    defer c.alloc.free(type_name);
                    return c.reportErrorFmt("A `{}` receiver is not supported at compile time. A struct, a vector or a choice can be borrowed there.", &.{v(type_name)}, arg.node);
                }
            }

            // ^T -> &T
            // *T -> &T
            if (rec.type.kind() == .pointer) {
                const ptr_t = rec.type.cast(.pointer);
                if (param_child_t.id() == ptr_t.child_t.id()) {
                    if (!ptr_t.ref) {
                        // Borrowing through a `Ptr` receiver would read the compiler's memory (N-41).
                        const type_name = try c.sema.allocTypeName(rec.type);
                        defer c.alloc.free(type_name);
                        return c.reportErrorFmt("Cannot dereference `{}` at compile time.", &.{v(type_name)}, arg.node);
                    }
                    out_match.* = true;
                    return cy.TypeValue.init(param_t, rec.value);
                }
            }
        }
        // A borrow passes on as a borrow of the same value (`&&T -> &T`), or as a copy of the value (`&T -> T`):
        // `self.getx()` and `self.own()` in a `&&self` method.
        if (rec.type.kind() == .borrow or rec.type.kind() == .ex_borrow) {
            const rec_child_t = rec.type.getRefLikeChild().?;
            if (param_t.kind() == .borrow and param_t.getRefLikeChild().?.id() == rec_child_t.id()) {
                out_match.* = true;
                return cy.TypeValue.init(param_t, rec.value);
            }
            if (param_t.id() == rec_child_t.id() and rec_child_t.is_cte_boxed()) {
                out_match.* = true;
                return cy.TypeValue.init(param_t, try c.heap.copyValue3(param_t, rec.value.asBytes()));
            }
        }
        // Not a match: no value is passed on. Falling through to the end would pass an undefined value as a match,
        // which made a `&&T` receiver panic (findings N-37).
        out_match.* = false;
        return cy.TypeValue.init(rec.type, undefined);
    } else if (arg.type == .pre_resolved) {
        if (arg.data.pre_resolved.resType != .ct_value) {
            return c.reportErrorFmt("Expected a compile-time value.", &.{}, arg.node);
        }
        if (arg.data.pre_resolved.type.id() != param_t.id()) {
            out_match.* = false;
            return arg.data.pre_resolved.data.ct_value;
        }
        ct_value = try c.heap.copy_value(arg.data.pre_resolved.data.ct_value);
    } else if (arg.type == .ct_once) {
        // A call argument evaluated once (`ctOnceArgs`). It fits the parameter as the result of the call fits its
        // target, also only exactly in the exact pass. A `Code` parameter takes the expression without evaluating it.
        if (param_t == c.sema.code_t) {
            out_match.* = true;
            return cy.TypeValue.init(c.sema.code_t, cy.Value.initPtr(arg.node));
        }
        ct_value = (try fitOnceArg(c, arg, param_t)) orelse {
            out_match.* = false;
            return cy.TypeValue.init(arg.data.once.val.?.type, undefined);
        };
    } else if (arg.type == .standard) {
        if (req_value) {
            // As an argument after the receiver, also for one that `ctOnceArgs` moved to the front: a `Code`
            // parameter takes the expression, and a mismatch keeps the type of the argument for the error.
            return matchArgCt(c, arg.node, param, req_value, out_match);
        } else {
            const res = try c.semaExprTarget(arg.node, param_t);
            if (res.type.id() != param_t.id()) {
                out_match.* = false;
                return cy.TypeValue.init(param_t, undefined);
            }
            const val = cy.Value.initPtr(res.ir);
            ct_value = cy.TypeValue.init(param_t, val);
        }
    } else {
        return c.reportErrorFmt("TODO: {}", &.{v(arg.type)}, arg.node);
        // ct_value = cy.TypeValue.init(c.sema.void_t, cy.Value.Void);
        // out_match.* = false;
        // return ct_value;
    }
    out_match.* = true;
    return ct_value;
}

/// Evaluates the argument of a compile-time call for `param_t`. In the exact pass of an overloaded call
/// (`Chunk.ct_exact_pass`), the argument itself is not wrapped in an option. The result is null for a literal that is
/// not an exact match, such as a string literal for an integer parameter, where it would be a rune. The calls inside
/// the argument match as usual.
fn evalCtCallArg(c: *cy.Chunk, arg: *ast.Node, param_t: *cy.Type) !?cy.TypeValue {
    const saved_exact = c.ct_exact_pass;
    const saved_arg = c.ct_exact_arg;
    if (saved_exact and !literal_fits_exact(arg, param_t)) {
        // A string literal is a string first, also at compile time (findings N-32).
        return null;
    }
    c.ct_exact_arg = if (saved_exact) arg else null;
    c.ct_exact_pass = false;
    defer {
        c.ct_exact_pass = saved_exact;
        c.ct_exact_arg = saved_arg;
    }
    return try cte.evalTarget(c, arg, param_t);
}

fn matchArgCt(c: *cy.Chunk, arg: *ast.Node, param: sema.FuncParam, req_value: bool, out_match: *bool) !cy.TypeValue {
    const param_t = param.get_type();
    _ = req_value;
    var ct_value: cy.TypeValue = undefined;
    if (param_t == c.sema.code_t) {
        const val = cy.Value.initPtr(arg);
        ct_value = cy.TypeValue.init(c.sema.code_t, val);
    } else {
        ct_value = (try evalCtCallArg(c, arg, param_t)) orelse {
            out_match.* = false;
            return cy.TypeValue.init(param_t, undefined);
        };
        if (ct_value.type != param_t) {
            // Only the type is kept for the error message. The value is released here.
            const arg_t = ct_value.type;
            c.heap.destructValue(ct_value);
            out_match.* = false;
            return cy.TypeValue.init(arg_t, undefined);
        }
    }
    out_match.* = true;
    return ct_value;
}

/// Checks the receiver `rec_ir` that a `scope &self` method `callee` takes by an implicit borrow: a method of a payload in
/// place returns a borrow into it (`w.?.slot()`, `sema_borrow.checkPayloadSlotBorrow`). A method of a span borrows into
/// its buffer, not the span itself (`o.?.span()` of `o ?[&]int`). A builtin element access (`w.?[0]`) is checked where
/// a borrow of it is taken (`&w.?[0]`).
fn checkScopeReceiver(c: *cy.Chunk, callee: ?*cy.Func, rec_ir: *ir.Expr, param_t: *cy.Type) !void {
    if (rec_ir.code != .address_of or param_t.kind() != .borrow) return;
    const rec = rec_ir.cast(.address_of).expr;
    if (rec.type.isInstanceOf(c.sema.span_tmpl) or rec.type.isInstanceOf(c.sema.const_span_tmpl)) return;
    if (callee) |f| {
        if (cy.sema_alias.builtinFunc(c, f, "@index") or cy.sema_alias.builtinFunc(c, f, "@index_addr")) return;
    }
    try sema_borrow.checkPayloadSlotBorrow(c, rec, rec.node, false);
}

/// A borrow into a case payload of an element of a vector (`switch arr[0]: case .s |&x|`) has no mark, unlike one into
/// the buffer of a list. A span of the vector (`arr[..]`, `arr.span()`, `f(arr)` for `[&]T`) and a method that
/// reorders the elements in place (`arr.reverse()`) could change the case under it, so they need exclusive access to
/// the vector when its elements hold a case (N-233).
fn checkCaseVectorReorder(c: *cy.Chunk, callee: ?*cy.Func, rec: sema.ExprResult, node: *ast.Node) !void {
    const f = callee orelse return;
    const rec_t = rec.type.getRefLikeChild() orelse rec.type;
    if (rec_t.kind() != .vector) return;
    if (!rec_t.cast(.vector).elem_t.holdsUnsafeCase(0)) return;
    const names = [_][]const u8{ "@slice", "span", "reverse", "sort", "sort_by_key" };
    for (names) |name| {
        if (!cy.sema_alias.builtinFunc(c, f, name)) continue;
        if (rec.recParentLocal()) |local| try sema_borrow.checkExclusiveBorrowOf(c, local, node);
        return;
    }
}

fn matchArg(c: *cy.Chunk, arg: Argument, param: sema.FuncParam, overloaded: bool, exact: bool, out_match: *bool) !sema.ExprResult {
    if (exact and arg.type == .standard and !literal_fits_exact(arg.node, param.get_type())) {
        // An integer literal is an exact match only for integer parameters. It still fits `float` in the second pass.
        // A string literal is not one for an integer parameter: it is a string first, and a rune only where no
        // string fits (findings N-32).
        out_match.* = false;
        return sema.ExprResult.initVoid(c.sema.i64_t);
    }
    var res = try resolveRtArg(c, arg, arg.node, param, overloaded, !exact);
    if (res.resType == .infer_error) {
        // Only set for an overload: the argument cannot take the type of the parameter.
        out_match.* = false;
        return res;
    }
    if (exact and res.resType == .const_ and param.get_type().kind() == .option and
        res.data.const_.cast(.const_).type.kind() != .option) {
        // A constant that is wrapped in an option is not an exact match, and neither is its literal. So `f(S)` for
        // `const S = 'abc'` takes `fn f(a str)` over `fn f(a ?str)`.
        out_match.* = false;
        return res;
    }
    if (overloaded and (!cy.types.isTypeCompat(c.compiler, res.type, param.get_type()) or sema_move.ownCopiesNoCopy(c, res))) {
        // This overload does not match. That includes an argument that cannot be copied (`self.arr` of a `NoCopy`
        // type): it is not owned for the overload.
        out_match.* = false;
        return res;
    }
    res = try ownOrManageArg(c, res, param.sink, arg.node);

    const ct_compat = cy.types.isTypeCompat(c.compiler, res.type, param.get_type());
    if (!ct_compat) {
        // Check to fit
        out_match.* = false;
        return res;
    }

    out_match.* = true;
    return res;
}

pub fn literal_fits_exact(node: *ast.Node, param_t: *cy.Type) bool {
    switch (node.type()) {
        // The first branch gives the type of an `if` expression without a target, so it is the one that must fit
        // exactly: `h(if (c) 1 else 2)` is `h(1)`, and `h(if (c) 1.5 else 2)` is `h(1.5)` (N-243).
        .if_expr => return literal_fits_exact(node.cast(.if_expr).body, param_t),
        .decLit, .binLit, .octLit, .hexLit => {
            return param_t.kind() == .int or param_t.kind() == .raw;
        },
        .string_lit, .sq_string_lit, .string_multi_lit, .sq_string_multi_lit => {
            return param_t.kind() != .int and param_t.kind() != .raw;
        },
        // `7 / 2` is an integer first, like `7`.
        .group, .unary_expr, .binExpr => {
            // `(if (c) 1 else 2)` and `('a')` are as without the parentheses (N-244).
            if (node.type() == .group and sema_lit.numberLit(node) == null) {
                return literal_fits_exact(node.cast(.group).child, param_t);
            }
            if (sema_lit.numberLit(node) != .int) return true;
            return param_t.kind() == .int or param_t.kind() == .raw;
        },
        else => return true,
    }
}

/// Whether the mismatch of `func` is reported instead of the mismatch of `best`: `func` got further through the
/// arguments, or it got as far and is declared first. The declaration order is compared here because the candidates
/// are not tried in that order where a literal is a string first (`lit_rounds`). The error names the first declared
/// among the candidates that got the furthest.
fn betterMismatch(func_sym: *cy.sym.FuncSym, func: *cy.Func, err: FuncMatchError, span: bool, best: *cy.Func,
    best_err: FuncMatchError, best_span: bool) bool {
    if (err.arg != best_err.arg) return err.arg > best_err.arg;
    // The mismatch of an earlier pass stays, and so does an earlier mismatch of the same candidate.
    if (span != best_span or func == best) return false;
    var next: ?*cy.Func = func_sym.first;
    while (next) |f| : (next = f.next) {
        if (f == func) return true;
        if (f == best) return false;
    }
    return false;
}

fn isRuneInt(t: *cy.Type) bool {
    return t.kind() == .int or t.kind() == .raw;
}

/// The literal that decides how `node` matches a parameter: the first branch of an `if` expression, which gives its
/// type without a target (`literal_fits_exact`), inside any parentheses (N-244). Otherwise `node`.
fn literalArg(node: *ast.Node) *ast.Node {
    var cur = node;
    while (true) {
        switch (cur.type()) {
            .group => cur = cur.cast(.group).child,
            .if_expr => cur = cur.cast(.if_expr).body,
            else => return cur,
        }
    }
}

/// A string literal that can be a rune where an integer is expected (`sema_lit.semaStringTarget`).
fn isRuneableLit(node_: *ast.Node) bool {
    const node = literalArg(node_);
    return switch (node.type()) {
        .string_lit, .sq_string_lit, .string_multi_lit, .sq_string_multi_lit => true,
        else => false,
    };
}

/// `T` of `?T` and `!T`, or `t`.
fn unwrapOptResult(t: *cy.Type) *cy.Type {
    return switch (t.kind()) {
        .option => t.cast(.option).child_t,
        .result => t.cast(.result).child_t,
        else => t,
    };
}

/// The round in which `func` is tried in a pass, by the literal arguments that it would take as their second choice. A
/// parameter type also counts inside `?T` or `!T`. The round adds up the kinds that occur, each counted once:
/// - 2 for a string literal as a rune for an integer (findings N-32)
/// - 1 for an integer literal expression as a float (`7 / 2`, findings N-150)
/// So a string literal decides before a number.
fn literalRound(func: *cy.Func, pos: LitPositions, pre_args: []const Argument, end_args: []const *ast.Node) u2 {
    if (func.type == .unresolved) return 0;
    var rune = false;
    var float = false;
    const params = func.sig.params();
    for (params, 0..) |param, i| {
        const arg_n = if (i < pre_args.len) b: {
            if (pre_args[i].type != .standard) continue;
            break :b pre_args[i].node;
        } else if (i - pre_args.len < end_args.len) end_args[i - pre_args.len] else break;
        if (!pos.isSet(i)) continue;
        switch (unwrapOptResult(param.get_type()).kind()) {
            .float => if (sema_lit.numberLit(literalArg(arg_n)) == .int) {
                float = true;
            },
            .int, .raw => if (isRuneableLit(arg_n)) {
                rune = true;
            },
            else => {},
        }
    }
    return @as(u2, @intFromBool(rune)) * 2 + @intFromBool(float);
}

const LitPositions = std.bit_set.Integer(256);

/// The positions of the literal arguments that decide the rounds (`literalRound`). A position where a template
/// candidate infers the parameter type (`%T`, `?T` of an inferred `T`, a generic trait, a compile-time parameter) is
/// left out: the template takes the literal as its own type, and the declaration order decides there (`byte('/')`).
/// Null when no position is left, or when a candidate is compile-time only or not resolved.
fn literalRoundPositions(func_sym: *cy.sym.FuncSym, pre_args: []const Argument, end_args: []const *ast.Node) ?LitPositions {
    if (!hasLiteralRounds(pre_args, end_args)) return null;
    const nargs = pre_args.len + end_args.len;
    if (nargs > 256) return null;
    var pos: LitPositions = .empty;
    for (0..nargs) |i| {
        const arg_n = if (i < pre_args.len) b: {
            if (pre_args[i].type != .standard) continue;
            break :b pre_args[i].node;
        } else end_args[i - pre_args.len];
        if (isRuneableLit(arg_n) or sema_lit.numberLit(literalArg(arg_n)) == .int) pos.set(i);
    }
    var next: ?*cy.Func = func_sym.first;
    while (next) |func| : (next = func.next) {
        // A candidate that cannot take this many arguments does not count (`fn x(t type)` beside `fn x(a %T, b str)`).
        if (declParamCount(func)) |n| if (n != nargs) continue;
        if (func.info.const_eval_only) return null;
        switch (func.type) {
            .unresolved => return null,
            .generic => {},
            else => continue,
        }
        const template = func.data.generic;
        const params = func.sig.params();
        if (params.len != nargs or template.func_params.len != nargs) continue;
        for (params, 0..) |param, i| {
            const t = param.get_type();
            if (template.func_params[i].template_param or t.id() == bt.Infer or t.id() == bt.Dependent or t.is_generic()) {
                pos.unset(i);
            }
        }
    }
    if (pos.count() == 0) return null;
    return pos;
}

/// The number of parameters that the declaration of the function `func` has. Null for a method, or when it is not
/// known from a declaration.
fn declParamCount(func: *cy.Func) ?usize {
    const decl = func.decl orelse return null;
    if (decl.type() != .funcDecl) return null;
    const func_decl = decl.cast(.funcDecl);
    if (func_decl.parent != null) return null;
    return func_decl.params.slice().len;
}

/// Whether an argument is a literal that a parameter could take as its second choice (`literalRound`).
fn hasLiteralRounds(pre_args: []const Argument, end_args: []const *ast.Node) bool {
    for (pre_args) |arg| {
        if (arg.type == .standard and (isRuneableLit(arg.node) or sema_lit.numberLit(literalArg(arg.node)) == .int)) return true;
    }
    for (end_args) |arg| {
        if (isRuneableLit(arg) or sema_lit.numberLit(literalArg(arg)) == .int) return true;
    }
    return false;
}

pub fn reportCallFuncMismatch2(c: *cy.Chunk, pre_args: []const Argument, end_args: []const *ast.Node, func_: *cy.Func, match_err: FuncMatchError, node: *ast.Node) anyerror {
    var func = func_;
    if (c.reuse_call) |reuse| {
        if (reuse.node == node) {
            // The script wrote the new-list method.
            func = reuse.writtenFunc(func) orelse func;
        }
    }
    return reportCallFuncMismatch3(c, pre_args, end_args, func.name(), func.sig, func, match_err, node);
}

/// The hint that names the `.*` form when a method that changes its receiver in place (`&&T`) is called on a `^T`.
/// `^T` does not turn into `&&T` on its own, since other references may share the value.
/// `rec_ir` tells how many `.*` the call already took on its own (`c.set(3)` of `c &&^H`, `sema_expr.derefToOneRef`).
fn refReceiverHint(c: *cy.Chunk, param_t: *cy.Type, arg_t: *cy.Type, rec_n: *ast.Node, rec_ir: ?*cy.ir.Expr, func_name: []const u8, buf: []u8) []const u8 {
    if (param_t.kind() != .ex_borrow or arg_t.kind() != .pointer) return "";
    const pointer = arg_t.cast(.pointer);
    if (!pointer.ref or pointer.child_t != param_t.cast(.ex_borrow).child_t) return "";
    const rec_src = c.nodeString(rec_n);
    if (!isShortSrc(rec_src)) return "";
    var derefs: usize = 1;
    var cur = rec_ir;
    while (cur) |e| {
        if (e.code != .deref or e.node != rec_n) break;
        derefs += 1;
        cur = e.cast(.deref).expr;
    }
    // A written `c.*` is in the source already and has the same node.
    if (rec_n.type() == .deref and derefs > 1) derefs -= 1;
    const stars = ".*.*.*.*.*.*.*.*";
    if (derefs * 2 > stars.len) return "";
    return std.fmt.bufPrint(buf, " To change the value that `{s}` points to, write `{s}{s}.{s}(...)`.", .{rec_src, rec_src, stars[0 .. derefs * 2], func_name}) catch "";
}

pub fn reportCallFuncMismatch(c: *cy.Chunk, pre_args: []const Argument, end_args: []const *ast.Node, func_name: []const u8, sig: *cy.FuncSig, match_err: FuncMatchError, node: *ast.Node) anyerror {
    return reportCallFuncMismatch3(c, pre_args, end_args, func_name, sig, null, match_err, node);
}

fn reportCallFuncMismatch3(c: *cy.Chunk, pre_args: []const Argument, end_args: []const *ast.Node, func_name: []const u8, sig: *cy.FuncSig, func: ?*cy.Func, match_err: FuncMatchError, node: *ast.Node) anyerror {
    const sig_str = try c.sema.allocFuncSigStr(sig, true, c);
    defer c.alloc.free(sig_str);

    const num_call_args = pre_args.len + end_args.len;
    // if (err_arg == num_call_args) {
    //     std.debug.assert(err_arg > 0);
    //     const arg_idx = err_arg - 1;
    //     const err_node = if (arg_idx < pre_args.len) pre_args[arg_idx].node else end_args[arg_idx];
    //     return c.reportErrorFmt("Missing subsequent argument to match the function `fn {}{}`", &.{v(name), v(sig_str)}, err_node);
    // }

    if (match_err.arg == 0) {
        return c.reportErrorFmt("Expected `{}` arguments, found `{}`, when calling the function `fn {}{}`.", &.{v(sig.params_len), v(num_call_args), v(func_name), v(sig_str)}, node);
    }

    const arg_idx = match_err.arg - 1;
    const err_node = if (arg_idx < pre_args.len) pre_args[arg_idx].node else end_args[arg_idx-pre_args.len];

    const paramt_name = try c.sema.allocTypeName(match_err.param.get_type());
    defer c.alloc.free(paramt_name);
    const argt_name = try c.sema.allocTypeName(match_err.arg_t);
    defer c.alloc.free(argt_name);
    if (match_err.arg_t.id() == bt.Never and std.mem.eql(u8, func_name, "@init")) {
        const ret_name = try c.sema.allocTypeName(sig.ret);
        defer c.alloc.free(ret_name);
        return c.reportErrorFmt("Cannot convert `never` to `{}`.", &.{v(ret_name)}, err_node);
    }
    if (arg_idx > 0) {
        // `a[i]` and `a[i..j]` call `@index` and `@slice`. Name what the script wrote, not the hook.
        const what: ?[]const u8 = if (std.mem.eql(u8, func_name, "@slice"))
            "A slice bound"
        else if (arg_idx == 1 and (std.mem.eql(u8, func_name, "@index") or std.mem.eql(u8, func_name, "@set_index") or std.mem.eql(u8, func_name, "@index_addr")))
            "An index"
        else
            null;
        if (what == null and arg_idx == 2 and std.mem.eql(u8, func_name, "@set_index")) {
            // `a[i] = v`: name the container and its element type.
            var rec_t = sig.params()[0].get_type();
            switch (rec_t.kind()) {
                .pointer => rec_t = rec_t.cast(.pointer).child_t,
                .borrow => rec_t = rec_t.cast(.borrow).child_t,
                .ex_borrow => rec_t = rec_t.cast(.ex_borrow).child_t,
                else => {},
            }
            const rec_name = try c.sema.allocTypeName(rec_t);
            defer c.alloc.free(rec_name);
            var type_hint_buf: [512]u8 = undefined;
            const hint: []const u8 = switch (match_err.arg_t.kind()) {
                .option => " Unwrap it first: `if x |v|:` or `x.?`.",
                .result => " Unwrap it with `!` first, or handle the error with `!else` or `try`.",
                else => sema_hint.redeclaredTypeHint(match_err.param.get_type(), match_err.arg_t, .expected_found, &type_hint_buf),
            };
            return c.reportErrorFmt("An element of `{}` must be `{}`, found `{}`.{}", &.{v(rec_name), v(paramt_name), v(argt_name), v(hint)}, err_node);
        }
        if (what) |what_| {
            const hint: []const u8 = switch (match_err.arg_t.kind()) {
                .option => " Unwrap it first: `if s.index(x) |i|:` or `x.?`.",
                .result => " Unwrap it with `!` first, or handle the error with `!else` or `try`.",
                else => "",
            };
            return c.reportErrorFmt("{} must be `{}`, found `{}`.{}", &.{v(what_), v(paramt_name), v(argt_name), v(hint)}, err_node);
        }
    }
    if (arg_idx == 1 and pre_args.len > 0 and sig.params_len == 2) {
        if (binaryOpVerb(func_name)) |verb| {
            try sema_expr.checkNeverOperand(c, match_err.arg_t, func_name, err_node);
            // `a > b` calls `fn >(T, T)`. Name the operator, not the function.
            const left_n = pre_args[0].node;
            var left_t = sig.params()[0].get_type();
            switch (left_t.kind()) {
                .borrow => left_t = left_t.cast(.borrow).child_t,
                .ex_borrow => left_t = left_t.cast(.ex_borrow).child_t,
                else => {},
            }
            const left_name = try c.sema.allocTypeName(left_t);
            defer c.alloc.free(left_name);
            var hint: []const u8 = " Convert one side so that both have the same type.";
            var type_hint_buf: [512]u8 = undefined;
            const type_hint = sema_hint.redeclaredTypeHint(left_t, match_err.arg_t, .left_right, &type_hint_buf);
            if (type_hint.len > 0) hint = type_hint;
            const left_src = c.nodeString(left_n);
            const right_src = c.nodeString(err_node);
            if (left_t.id() == bt.Str and isNumberType(match_err.arg_t) and isShortSrc(left_src) and isShortSrc(right_src)) {
                if (std.mem.eql(u8, func_name, "+")) {
                    if (plainStrLitText(left_src)) |text| {
                        // `'0' + d`: the literal becomes the text of the template.
                        hint = std.fmt.bufPrint(&op_hint_buf, " To join them, write `'{s}%{{{s}}}'`.", .{text, right_src}) catch hint;
                    } else {
                        hint = std.fmt.bufPrint(&op_hint_buf, " To join them, write `'%{{{s}}}%{{{s}}}'`.", .{left_src, right_src}) catch hint;
                    }
                } else {
                    hint = std.fmt.bufPrint(&op_hint_buf, " Convert one side: `{s}({s})` or `'%{{{s}}}'`.", .{argt_name, left_src, right_src}) catch hint;
                }
            }
            if (verb == .compare) {
                return c.reportErrorFmt("Cannot compare `{}` with `{}`.{}", &.{v(left_name), v(argt_name), v(hint)}, err_node);
            }
            return c.reportErrorFmt("Cannot apply `{}` to `{}` and `{}`.{}", &.{v(func_name), v(left_name), v(argt_name), v(hint)}, err_node);
        }
    }
    // A text and bytes pair (`os.write_file` and `os.write_file_bytes`): name the other function.
    // A value from the other function of the pair (`os.read_file(p)!` for `[]byte`) is named first.
    var hint = try sema_hint.resultTypeHint(c, match_err.param.get_type(), match_err.arg_t, err_node);
    var rec_hint_buf: [256]u8 = undefined;
    if (hint.len == 0 and arg_idx == 0 and pre_args.len > 0 and pre_args[0].type == .receiver) {
        const rec_res = pre_args[0].data.receiver;
        const rec_ir: ?*cy.ir.Expr = if (rec_res.resType == .value or rec_res.resType == .value_field) rec_res.ir else null;
        hint = refReceiverHint(c, match_err.param.get_type(), match_err.arg_t, err_node, rec_ir, func_name, &rec_hint_buf);
    }
    if (hint.len == 0) {
        if (func) |f| hint = try sema_hint.callArgHint(c, f, match_err.arg_t);
    }
    if (hint.len == 0) {
        hint = try sema_hint.funcValueHint(c, match_err.param.get_type(), match_err.arg_t, err_node, .param);
    }
    var type_hint_buf: [512]u8 = undefined;
    if (hint.len == 0) hint = sema_hint.redeclaredTypeHint(match_err.param.get_type(), match_err.arg_t, .expected_found, &type_hint_buf);
    return c.reportErrorFmt("Expected argument `{}`, found `{}`, when calling `fn {}{}`.{}", &.{v(paramt_name), v(argt_name), v(func_name), v(sig_str), v(hint)}, err_node);
}

var op_hint_buf: [256]u8 = undefined;

const OpVerb = enum { compare, apply };

/// The verb for a binary operator function, or null for any other function.
fn binaryOpVerb(name: []const u8) ?OpVerb {
    const compare = [_][]const u8{ "<", "<=", ">", ">=" };
    for (compare) |op| {
        if (std.mem.eql(u8, name, op)) return .compare;
    }
    const apply = [_][]const u8{ "+", "-", "*", "/", "%", "**", "&&", "||", "~", "<<", ">>" };
    for (apply) |op| {
        if (std.mem.eql(u8, name, op)) return .apply;
    }
    return null;
}

fn isNumberType(t: *cy.Type) bool {
    return t.kind() == .int or t.kind() == .float;
}

/// A number type or a raw integer that is not a name (`symbol` and `error` are distinct raw types).
fn isNumberOrRaw(t: *cy.Type) bool {
    return isNumberType(t) or (t.kind() == .raw and !t.cast(.raw).distinct);
}

fn isShortSrc(src: []const u8) bool {
    return src.len > 0 and src.len <= 30 and std.mem.indexOfScalar(u8, src, '\n') == null;
}

fn expectTypeFromTemplate(c: *cy.Chunk, type_: *cy.Type, exp: *cy.sym.Template, soft: bool, node: *ast.Node) !*cy.Instance {
    const variant = type_.sym().instance orelse {
        if (soft) return error.InferMismatch;
        const name = try c.sema.allocTypeName(type_);
        defer c.alloc.free(name);
        return c.reportErrorFmt("Expected `{}` to be an instance of a template.", &.{v(name)}, node);
    };

    if (variant.type != .sym or variant.data.sym.template != exp) {
        if (soft) return error.InferMismatch;
        return c.reportErrorFmt("Expected the template `{}`, found `{}`.", &.{v(exp.head.name()), v(variant.data.sym.template.head.name())}, node);
    }
    return variant;
}

/// The arguments of a type alias template while its target is matched: `T` and `%U` of `f MapFn[T, %U]`
/// for the target `fn(A) -> B` of `type MapFn[A Any, B Any] = fn(A) -> B`.
const AliasArgs = struct {
    template: *cy.sym.Template,
    args: []const *ast.Node,
    /// The alias arguments that `args` are written in. `null` for the signature of the function template.
    parent: ?*const AliasArgs,

    fn find(self: *const AliasArgs, name: []const u8) ?*ast.Node {
        for (self.template.decl.params, 0..) |param, i| {
            if (std.mem.eql(u8, param.name_type.as_name(), name)) {
                return self.args[i];
            }
        }
        return null;
    }
};

/// The symbol that a node of a parameter type names, looked up where the node is written.
fn evalInferSym(c: *cy.Chunk, template_ctx: *sema_resolve.ResolveContext, alias: ?*const AliasArgs, node: *ast.Node) !*cy.Sym {
    if (alias) |alias_| {
        try sema_resolve.pushSymResolveContext(c, @ptrCast(alias_.template), node);
        defer sema_resolve.popResolveContext(c);
        return cte.evalSym(c, node);
    }
    try sema_resolve.pushSavedResolveContext(c, template_ctx.*);
    defer template_ctx.* = sema_resolve.saveResolveContext(c);
    return cte.evalSym(c, node);
}

fn expectTypeArg(c: *cy.Chunk, arg: cy.TypeValue, soft: bool, node: *ast.Node) !*cy.Type {
    if (arg.type.id() != bt.Type) {
        if (soft) return error.InferMismatch;
        return c.reportErrorFmt("Expected a type.", &.{}, node);
    }
    return arg.value.asPtr(*cy.Type);
}

/// Binds the infer parameters (`%T`) of the type specifier `template_n` from the type of an argument.
/// The specifier and the type are walked together: `[]%T` binds `T` from the element type of a slice,
/// `fn(T) -> %U` binds `U` from the return type of a function.
/// The parts of the specifier that declare no infer parameter are not checked here. The caller evaluates
/// the specifier once its parameters are bound and checks the argument against that type.
/// `alias` is set while `template_n` is a node of the target of a type alias template.
/// With `soft`, an argument type that does not have the form of the specifier (`float` for `?%T`, a closure
/// for `fn(T) -> %U`) is `error.InferMismatch` instead of a report. The call then does not match the overload.
fn inferCtArgs(c: *cy.Chunk, arg: cy.TypeValue, template: *cy.sym.FuncTemplate, template_ctx: *sema_resolve.ResolveContext, template_n: *ast.Node, alias: ?*const AliasArgs, soft: bool, node: *ast.Node) !void {
    switch (template_n.type()) {
        .infer_param => {
            const name = template_n.cast(.infer_param).name.as_name();
            if (template_ctx.hasCtParam(name)) {
                // Bound by an earlier use: `f Bin[%T]` for `type Bin[A Any] = fn(A, A) -> A`.
                return;
            }
            const new = try c.heap.copyValue2(arg.type, arg.value);
            try template_ctx.initCtParam(c.alloc, name, cy.TypeValue.init(arg.type, new));
        },
        .ident => {
            if (alias) |alias_| {
                if (alias_.find(template_n.as_name())) |alias_arg| {
                    // A parameter of the alias. Continue with the argument that it stands for.
                    try inferCtArgs(c, arg, template, template_ctx, alias_arg, alias_.parent, soft, node);
                }
            }
        },
        .span_type => {
            const span_type = template_n.cast(.span_type);
            const arg_t = try expectTypeArg(c, arg, soft, node);
            // A slice, an array and a vector are passed as a span of their elements: `[&]%T` binds `T`
            // from `[]int`, `Array[int]` and `[3]int`. `[&const]%T` also binds it from a `[&]T`.
            if (arg_t.isInstanceOf(c.sema.slice_tmpl) or arg_t.isInstanceOf(c.sema.array_tmpl)) {
                const elem = arg_t.sym().instance.?.getParamAt(0);
                return inferCtArgs(c, elem, template, template_ctx, span_type.child, alias, soft, node);
            }
            if (arg_t.kind() == .vector) {
                const elem_t = arg_t.cast(.vector).elem_t;
                return inferCtArgs(c, cy.TypeValue.init(c.sema.type_t, cy.Value.initPtr(elem_t)), template, template_ctx, span_type.child, alias, soft, node);
            }
            if (span_type.is_const and arg_t.isInstanceOf(c.sema.span_tmpl)) {
                return inferCtArgs(c, arg_t.sym().instance.?.getParamAt(0), template, template_ctx, span_type.child, alias, soft, node);
            }
            const span_tmpl = if (span_type.is_const) c.sema.const_span_tmpl else c.sema.span_tmpl;
            const variant = try expectTypeFromTemplate(c, arg_t, span_tmpl, soft, node);
            try inferCtArgs(c, variant.getParamAt(0), template, template_ctx, span_type.child, alias, soft, node);
        },
        .slice_type => {
            const slice_type = template_n.cast(.slice_type);
            const arg_t = try expectTypeArg(c, arg, soft, node);
            const variant = try expectTypeFromTemplate(c, arg_t, c.sema.slice_tmpl, soft, node);
            try inferCtArgs(c, variant.getParamAt(0), template, template_ctx, slice_type.child, alias, soft, node);
        },
        .vector_type => {
            const vector_t = template_n.cast(.vector_type);
            const arg_t = try expectTypeArg(c, arg, soft, node);
            const variant = try expectTypeFromTemplate(c, arg_t, c.sema.vector_tmpl, soft, node);
            try inferCtArgs(c, variant.getParamAt(0), template, template_ctx, vector_t.child, alias, soft, node);
            try inferCtArgs(c, variant.getParamAt(1), template, template_ctx, vector_t.n, alias, soft, node);
        },
        .partial_vector_type => {
            const vector_t = template_n.cast(.partial_vector_type);
            const arg_t = try expectTypeArg(c, arg, soft, node);
            const variant = try expectTypeFromTemplate(c, arg_t, c.sema.partial_vector_tmpl, soft, node);
            try inferCtArgs(c, variant.getParamAt(0), template, template_ctx, vector_t.child, alias, soft, node);
            try inferCtArgs(c, variant.getParamAt(1), template, template_ctx, vector_t.n, alias, soft, node);
        },
        .ref => {
            const ref = template_n.cast(.ref);
            const arg_t = try expectTypeArg(c, arg, soft, node);
            const variant = try expectTypeFromTemplate(c, arg_t, c.sema.ref_tmpl, soft, node);
            try inferCtArgs(c, variant.getParamAt(0), template, template_ctx, ref.child, alias, soft, node);
        },
        .option_type => {
            const option_type = template_n.cast(.option_type);
            const arg_t = try expectTypeArg(c, arg, soft, node);
            if (!soft and !arg_t.isInstanceOf(c.sema.option_tmpl) and arg_t.id() != bt.Infer) {
                // A value for `?%T` binds `T` from its own type and is wrapped, like a value for `?int`: `f(node)` with
                // `fn f(n ?^Node[%T])`. An overloaded function still takes only an option here, so the
                // overload that is picked does not change.
                return inferCtArgs(c, arg, template, template_ctx, option_type.child, alias, soft, node);
            }
            const variant = try expectTypeFromTemplate(c, arg_t, c.sema.option_tmpl, soft, node);
            try inferCtArgs(c, variant.getParamAt(0), template, template_ctx, option_type.child, alias, soft, node);
        },
        .error_union => {
            // `E!%T`: `T` is the payload type of the result. The error set is checked when the argument is
            // converted to the parameter type.
            const eu = template_n.cast(.error_union);
            const arg_t = try expectTypeArg(c, arg, soft, node);
            const variant = try expectTypeFromTemplate(c, arg_t, c.sema.result_tmpl, soft, node);
            if (eu.err.type() == .infer_param or (eu.err.type() == .ident and alias != null)) {
                // `%E!%T`: `E` is the error set of the result, or `error` for an open `!T`. Also `E!T` in the target
                // of a type alias whose `E` is `%E` (`type Op[E Any, T Any] = fn() -> E!T`, `f Op[%E, %T]`).
                try inferCtArgs(c, variant.getParamAt(1), template, template_ctx, eu.err, alias, soft, node);
            }
            try inferCtArgs(c, variant.getParamAt(0), template, template_ctx, eu.child, alias, soft, node);
        },
        .unary_expr => {
            // `!%T`. The result type is parsed as a unary expression. Any other unary expression is a
            // value (`not flag`) that declares no infer parameter.
            const unary = template_n.cast(.unary_expr);
            if (unary.op != .lnot or arg.type.id() != bt.Type) {
                return;
            }
            const arg_t = arg.value.asPtr(*cy.Type);
            const variant = try expectTypeFromTemplate(c, arg_t, c.sema.result_tmpl, soft, node);
            try inferCtArgs(c, variant.getParamAt(0), template, template_ctx, unary.child, alias, soft, node);
        },
        .borrow => {
            const borrow = template_n.cast(.borrow);
            const arg_t = try expectTypeArg(c, arg, soft, node);
            if (arg_t.kind() == .func_ptr or arg_t.kind() == .func) {
                // A function or a closure for a `&OpaqueFunc[fn(T) -> %U]` parameter. It is borrowed once
                // the parameter type is known.
                return inferCtArgs(c, arg, template, template_ctx, borrow.child, alias, soft, node);
            }
            const variant = try expectTypeFromTemplate(c, arg_t, c.sema.borrow_tmpl, soft, node);
            try inferCtArgs(c, variant.getParamAt(0), template, template_ctx, borrow.child, alias, soft, node);
        },
        .ex_borrow => {
            // `&&[]%T`: the argument is an exclusive borrow (`&&xs`).
            const borrow = template_n.cast(.ex_borrow);
            const arg_t = try expectTypeArg(c, arg, soft, node);
            const variant = try expectTypeFromTemplate(c, arg_t, c.sema.ex_borrow_tmpl, soft, node);
            try inferCtArgs(c, variant.getParamAt(0), template, template_ctx, borrow.child, alias, soft, node);
        },
        .fn_type => {
            // `fn(T) -> %U`. Each parameter type and the return type are matched with those of the function.
            const func_type = template_n.cast(.fn_type);
            const arg_t = try expectTypeArg(c, arg, soft, node);
            if (arg_t.kind() != .func_ptr) {
                if (soft) return error.InferMismatch;
                const name = try c.sema.allocTypeName(arg_t);
                defer c.alloc.free(name);
                if (arg_t.kind() == .func) {
                    // In an alias (`f MapFn[T, %U]`) the function type is written in the names of the alias, so the
                    // hint names the type of the parameter as it is written.
                    const spec_src = if (alias != null and c.infer_param_spec != null) c.nodeString(c.infer_param_spec.?) else c.nodeString(template_n);
                    const hint = try sema_hint.funcTemplateArgHint(c, spec_src, arg_t, node);
                    return c.reportErrorFmt("Expected a function for `{}`, found `{}`.{}", &.{v(c.nodeString(template_n)), v(name), v(hint)}, node);
                }
                return c.reportErrorFmt("Expected a function for `{}`, found `{}`.", &.{v(c.nodeString(template_n)), v(name)}, node);
            }
            const sig = arg_t.cast(.func_ptr).sig;
            const params = sig.params();
            if (params.len != func_type.params.len) {
                if (soft) return error.InferMismatch;
                const name = try c.sema.allocTypeName(arg_t);
                defer c.alloc.free(name);
                return c.reportErrorFmt("Expected a function with `{}` parameter(s) for `{}`, found `{}`.", &.{v(func_type.params.len), v(c.nodeString(template_n)), v(name)}, node);
            }
            for (func_type.params.slice(), 0..) |param, i| {
                const param_arg = cy.TypeValue.init(c.sema.type_t, Value.initPtr(params[i].get_type()));
                try inferCtArgs(c, param_arg, template, template_ctx, param.type orelse param.name_type, alias, soft, node);
            }
            if (func_type.ret) |ret| {
                const ret_arg = cy.TypeValue.init(c.sema.type_t, Value.initPtr(sig.ret));
                try inferCtArgs(c, ret_arg, template, template_ctx, ret, alias, soft, node);
            }
        },
        .index_expr => {
            // Infer nested. (e.g. `A[%T]`)
            const index_expr = template_n.cast(.index_expr);
            const template_t = try evalInferSym(c, template_ctx, alias, index_expr.left);
            if (template_t.type != .template) {
                return c.reportErrorFmt("Expected a template, found `{}`.", &.{v(template_t.type)}, index_expr.left);
            }
            const exp_template = template_t.cast(.template);

            if (exp_template.kind == .type_alias and exp_template.decl.child_decl.type() == .type_alias_decl) {
                // `MapFn[T, %U]`. An alias has no type of its own: match the target with the alias arguments.
                if (exp_template.decl.params.len != index_expr.args.len) {
                    return c.reportErrorFmt("Expected `{}` arguments, found `{}`.", &.{v(exp_template.decl.params.len), v(index_expr.args.len)}, template_n);
                }
                const alias_args = AliasArgs{
                    .template = exp_template,
                    .args = index_expr.args.slice(),
                    .parent = alias,
                };
                const target_n = exp_template.decl.child_decl.cast(.type_alias_decl).target;
                return inferCtArgs(c, arg, template, template_ctx, target_n, &alias_args, soft, node);
            }

            if (arg.type.id() == bt.Type) {
                const arg_t = arg.value.asPtr(*cy.Type);

                if (arg_t.kind() == .func_ptr and index_expr.args.len == 1) {
                    if (exp_template == c.sema.func_tmpl or exp_template == c.sema.opaque_func_tmpl) {
                        // A function for a `Func[fn(T) -> %U]` parameter. It is wrapped once the parameter
                        // type is known.
                        return inferCtArgs(c, arg, template, template_ctx, index_expr.args.ptr[0], alias, soft, node);
                    }
                }

                const variant = arg_t.sym().instance orelse {
                    if (soft) return error.InferMismatch;
                    const name = try c.sema.allocTypeName(arg_t);
                    defer c.alloc.free(name);
                    return c.reportErrorFmt("Expected `{}` to be an instance of a template.", &.{v(name)}, node);
                };

                if (variant.type != .sym) {
                    if (soft) return error.InferMismatch;
                    const name = try c.sema.allocTypeName(arg_t);
                    defer c.alloc.free(name);
                    return c.reportErrorFmt("Expected the template `{}`, found `{}`.", &.{v(template_t.name()), v(name)}, node);
                }
                if (variant.data.sym.template != exp_template) {
                    const is_func = exp_template == c.sema.func_tmpl or exp_template == c.sema.opaque_func_tmpl;
                    if (is_func and arg_t.kind() == .func and index_expr.args.len == 1) {
                        // A `Func` closure for an `OpaqueFunc` parameter. Both hold the same function type.
                        return inferCtArgs(c, variant.getParamAt(0), template, template_ctx, index_expr.args.ptr[0], alias, soft, node);
                    }
                    if (soft) return error.InferMismatch;
                    return c.reportErrorFmt("Expected the template `{}`, found `{}`.", &.{v(template_t.name()), v(variant.data.sym.template.head.name())}, node);
                }
                if (variant.params.len != index_expr.args.len) {
                    return c.reportErrorFmt("Expected `{}` arguments, found `{}`.", &.{v(variant.params.len), v(index_expr.args.len)}, template_n);
                }
                for (0..variant.params.len) |i| {
                    try inferCtArgs(c, variant.getParamAt(i), template, template_ctx, index_expr.args.ptr[i], alias, soft, node);
                }
            } else {
               return c.reportErrorFmt("TODO: {}.", &.{v(arg.type.name())}, node);
            }
        },
        else => {
            // A type form that is not walked. It is fine when it declares no infer parameter (`int`, `?T`):
            // the caller checks it with the whole parameter type.
        }
    }
}

