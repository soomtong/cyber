const std = @import("std");
const stdx = @import("stdx");
const builtin = @import("builtin");
const build_config = @import("build_config");
const cy = @import("../cyber.zig");
const C = @import("../capi.zig");
const bt = cy.types.BuiltinTypes;
const zErrFunc = cy.core.zErrFunc;
const cFunc = cy.core.cFunc;
const zErrConstEvalFunc = cy.core.zErrConstEvalFunc;
const zErrBuiltinFunc = cy.core.zErrBuiltinFunc;
const sema = cy.sema;
const sema_access = cy.sema_access;
const sema_expr = cy.sema_expr;
const sema_init = cy.sema_init;
const sema_local = cy.sema_local;
const sema_move = cy.sema_move;
const sema_resolve = cy.sema_resolve;
const sema_type = cy.sema_type;
const ir = cy.ir;
const v = cy.fmt.v;
const ast = cy.ast;
const cte = cy.cte;
const Value = cy.Value;
const TypeValue = cy.TypeValue;

const Src = @embedFile("meta.cy");

const types = [_]struct{[]const u8, C.BindType}{
    .{"type",           C.TYPE_CREATE(createTypeType)},
    .{"PartialStructLayout", C.TYPE_CREATE(create_partial_struct_layout_type)},
    .{"Code",           C.TYPE_CREATE(createCodeType)},

    .{"CasePayload",    C.TYPE_ALIAS(resolveCasePayload)},

    // #[bind]
    // type OptionChild[OptionT Any] = _
    // .{"OptionChild",    C.TYPE_ALIAS(resolveOptionChild)},

    // #[bind]
    // type ResultChild[Result Any] = _
    // .{"ResultChild",    C.TYPE_ALIAS(resolveResultChild)},
};

const funcs = [_]struct{[]const u8, C.BindFunc}{
    .{"stack_trace",     zErrFunc(stack_trace)},
    .{"consume",         zErrBuiltinFunc(cy.core.consume, null)},
    .{"get_closure_data", zErrFunc(get_closure_data)},
    .{"access",          zErrBuiltinFunc(access, null)},
    .{"access_result_payload", zErrBuiltinFunc(access_result_payload, null)},
    .{"access_result_error", zErrBuiltinFunc(access_result_error, null)},
    .{"access_choice_case", zErrBuiltinFunc(access_choice_case, null)},
    .{"access_option_payload", zErrBuiltinFunc(access_option_payload, null)},
    .{"event",           zErrFunc(event)},
    .{"choice_tag",      zErrBuiltinFunc(choice_tag, choice_tag_eval)},
    .{"init_choice",     zErrBuiltinFunc(init_choice, null)},
    .{"is_none",         zErrBuiltinFunc(is_none, null)},
    .{"is_result_error", zErrBuiltinFunc(is_result_error, null)},
    .{"enum_int_values", zErrConstEvalFunc(enum_int_values)},
    .{"enum_values",     zErrConstEvalFunc(enum_values)},
    .{"enum_case",       zErrConstEvalFunc(enum_case)},
    .{"eval",            zErrConstEvalFunc(eval)},
    .{"log",             zErrConstEvalFunc(log_)},
    .{"error",           zErrConstEvalFunc(error_)},
    .{"init_type",       zErrBuiltinFunc(init_type, init_type_eval)},
    .{"full_version",    zErrConstEvalFunc(full_version)},
    .{"build_flag",      zErrConstEvalFunc(build_flag)},
    .{"build_option",    zErrConstEvalFunc(build_option)},
    .{"build_mode",      zErrConstEvalFunc(build_mode)},
    .{"mod_uri",         zErrConstEvalFunc(mod_uri)},
    .{"load",            zErrConstEvalFunc(load_)},
    .{"cpu",             zErrConstEvalFunc(cpu)},
    .{"system",          zErrConstEvalFunc(system)},
    .{"is_vm_target",    zErrConstEvalFunc(is_vm_target)},
    .{"is_inline_eval",  zErrConstEvalFunc(is_inline_eval)},
    .{"new_struct",      zErrConstEvalFunc(new_struct)},
    .{"endian",          zErrConstEvalFunc(endian_)},
    .{"has_decl",        zErrConstEvalFunc(has_decl)},
    .{"has_field_default", zErrConstEvalFunc(has_field_default)},
    .{"field_default",   zErrBuiltinFunc(field_default, null)},
    .{"reachable",       zErrConstEvalFunc(reachable)},
    .{"dump_frame",      zErrFunc(dump_frame)},
    .{"trace_retains",   cFunc(trace_retains)},
    .{"trace_releases",  cFunc(trace_releases)},
    .{"pointer_width",   zErrConstEvalFunc(pointer_width)},
    .{"trace_enabled",   zErrConstEvalFunc(trace_enabled)},
    .{"enum_name_eval", zErrConstEvalFunc(enum_name_eval)},

    // PartialStructLayout
    .{"PartialStructLayout.is_field_active", zErrConstEvalFunc(PartialStructLayout_is_field_active)},
    .{"PartialStructLayout.field_layout", zErrConstEvalFunc(PartialStructLayout_field_layout)},

    // type
    .{"type.is_instance_of", zErrConstEvalFunc(type_is_instance_of)},
    .{"type.is_copyable",  zErrConstEvalFunc(type_is_copyable)},
    .{"type.is_const",     zErrConstEvalFunc(type_is_const)},
    .{"type.implements",   zErrConstEvalFunc(type_implements)},
    .{"type.id",           zErrConstEvalFunc(type_id_)},
    .{"type.size",         zErrConstEvalFunc(type_size)},
    .{"type.of",           zErrConstEvalFunc(type_of)},
    .{"type.@init",        zErrConstEvalFunc(type_init)},
    .{"type.info",         zErrConstEvalFunc(type_info)},
    .{"type.name",         zErrConstEvalFunc(type_name)},
    .{"type.name_rt",      zErrFunc(type_name_rt)},
    .{"type.fn_ret",       zErrConstEvalFunc(type_fn_ret)},
    .{"type.struct_state_len", zErrConstEvalFunc(type_struct_state_len)},
    .{"type.managed",      zErrConstEvalFunc(type_managed)},
    .{"type.borrow_marked", zErrConstEvalFunc(type_borrow_marked)},
    .{"type.runs_script",  zErrConstEvalFunc(type_runs_script)},
    .{"type.drops_script", zErrConstEvalFunc(type_drops_script)},
    .{"type.field",        zErrConstEvalFunc(type_field)},
};

comptime {
    @export(&bind, .{ .name = "cl_mod_bind_meta", .linkage = .strong });
}

pub fn bind(_: *C.VM, mod: *C.Sym) callconv(.c) C.Bytes {
    cy.core.markBuiltinModule(mod);
    for (funcs) |e| {
        C.mod_add_func(mod, e.@"0", e.@"1");
    }

    for (types) |e| {
        C.mod_add_type(mod, e.@"0", e.@"1");
    }

    return C.to_bytes(Src);
}

fn resolveCasePayload(c_: ?*C.VM, sym_: ?*C.Sym) callconv(.c) ?*C.Sym {
    const c: *cy.Chunk = @ptrCast(@alignCast(c_));
    _ = c;
    const sym: *cy.sym.TypeAlias = @ptrCast(@alignCast(sym_));
    const instance = sym.instance.?;
    const type_ = instance.getParamValue("ChoiceT").?.asPtr(*cy.Type);
    if (type_.kind() != .choice) {
        return null;
    }
    const tag = instance.getParamValue("Tag").?.asInt();

    const case = type_.cast(.choice).getCaseByTag(@intCast(tag));
    return @ptrCast(case.payload_t.sym());
}

fn resolveOptionChild(c_: ?*C.VM, sym_: ?*C.Sym) callconv(.c) ?*C.Sym {
    const c: *cy.Chunk = @ptrCast(@alignCast(c_));
    _ = c;
    const sym: *cy.sym.TypeAlias = @ptrCast(@alignCast(sym_));
    const instance = sym.instance.?;
    const type_ = instance.getParamValue("OptionT").?.asPtr(*cy.Type);
    if (type_.kind() != .option) {
        return null;
    }
    return @ptrCast(type_.cast(.option).child_t.sym());
}

fn resolveResultChild(c_: ?*C.VM, sym_: ?*C.Sym) callconv(.c) ?*C.Sym {
    const c: *cy.Chunk = @ptrCast(@alignCast(c_));
    _ = c;
    const sym: *cy.sym.TypeAlias = @ptrCast(@alignCast(sym_));
    const instance = sym.instance.?;
    const type_ = instance.getParamValue("Result").?.asPtr(*cy.Type);
    if (type_.kind() != .result) {
        return null;
    }
    return @ptrCast(type_.cast(.result).child_t.sym());
}

fn create_partial_struct_layout_type(vm: ?*C.VM, c_mod: ?*C.Sym, decl: ?*C.Node) callconv(.c) ?*C.Type {
    _ = vm;
    _ = decl;
    const chunk_sym = cy.Sym.fromC(c_mod).cast(.chunk);
    const c = chunk_sym.chunk;
    const new_t = c.sema.createTypeWithId(.pointer, bt.PartialStructLayout, .{ .ref = false, .child_t = c.sema.void_t }) catch |err| return cy.compiler.failCreateType(c, err);
    return @ptrCast(new_t);
}

fn createCodeType(vm: ?*C.VM, c_mod: ?*C.Sym, decl: ?*C.Node) callconv(.c) ?*C.Type {
    _ = vm;
    _ = decl;
    const chunk_sym = cy.Sym.fromC(c_mod).cast(.chunk);
    const c = chunk_sym.chunk;
    const new_t = c.sema.createTypeWithId(.pointer, bt.Code, .{ .ref = false, .child_t = c.sema.void_t }) catch |err| return cy.compiler.failCreateType(c, err);
    new_t.info.ct = true;
    return @ptrCast(new_t);
}

fn createTypeType(vm: ?*C.VM, c_mod: ?*C.Sym, decl: ?*C.Node) callconv(.c) ?*C.Type {
    _ = vm;
    _ = decl;
    const chunk_sym = cy.Sym.fromC(c_mod).cast(.chunk);
    const c = chunk_sym.chunk;

    const new_t = c.sema.createTypeWithId(.raw, bt.Type, .{ .bits = 64, .distinct = false }) catch |err| return cy.compiler.failCreateType(c, err);
    new_t.info.ct = true;
    return @ptrCast(new_t);
}

pub fn stack_trace(t: *cy.Thread) anyerror!C.Ret {
    // Record frames from the current call-site, innermost first.
    t.compact_trace.clearRetainingCapacity();
    try t.recordCurFrames();

    // Drop the innermost frame, the host frame of this `stack_trace` call. It is the first item. The last items are
    // the outermost frames (`main` and its callees), which stay.
    if (t.compact_trace.items.len > 0 and t.compact_trace.items[0].pc == null) {
        _ = t.compact_trace.orderedRemove(0);
    }

    // Each frame owns its name, so free them like the panic path does.
    var trace = cy.StackTrace{ .frames = try cy.debug.allocStackTrace(t.c.vm, t.c.stack(), t.compact_trace.items) };
    defer trace.deinit(t.alloc);

    var buf = std.Io.Writer.Allocating.init(t.alloc);
    defer buf.deinit();

    try cy.debug.writeStackFrames(t.c.vm, &buf.writer, trace.frames);

    // `init_str` copies the bytes.
    const ret = t.ret(cy.heap.Str);
    ret.* = try t.heap.init_str(buf.written());
    return C.RetOk;
}

pub fn get_closure_data(t: *cy.Thread) !C.Ret {
    const ret = t.ret(?*anyopaque);
    const func = t.param(*cy.heap.Func);
    if (func.kind == .closure) {
        ret.* = &func.data;
    } else {
        ret.* = null;
    }
    return C.RetOk;
}

pub fn access(c: *cy.Chunk, ctx: *cy.BuiltinContext, res: *sema.ExprResult) !void {
    const rec_n = ctx.args[0];
    const name_res = try cte.evalCheck(c, ctx.args[1], c.sema.eval_str_t);
    const name = name_res.value.as_eval_str();
    defer c.heap.release(name_res.value);
    res.* = try sema_access.semaMetaAccess(c, rec_n, name, ctx.node);
}

pub fn access_result_error(c: *cy.Chunk, ctx: *cy.BuiltinContext, res: *sema.ExprResult) !void {
    const result = try c.sema_expr_cstr_template(ctx.args[0], c.sema.result_tmpl);
    // `error`, or the error set of `E!T`.
    const err_t = result.type.cast(.result).err_t;

    const field = try c.ir.newExpr(.field, err_t, ctx.node, .{
        .idx = 1,
        .rec = result.ir,
    });
    const case = try c.ir.newExpr(.case, err_t, ctx.node, .{
        .union_t = result.type,
        .case = 1,
        .child = field,
    });
    res.* = sema.ExprResult.init2(case);
    res.addressable = result.addressable;
}

pub fn access_result_payload(c: *cy.Chunk, ctx: *cy.BuiltinContext, res: *sema.ExprResult) !void {
    const result = try c.sema_expr_cstr_template(ctx.args[0], c.sema.result_tmpl);
    const result_t = result.type.cast(.result);

    const field = try c.ir.newExpr(.field, result_t.child_t, ctx.node, .{
        .idx = 1,
        .rec = result.ir,
    });
    const case = try c.ir.newExpr(.case, result_t.child_t, ctx.node, .{
        .union_t = result.type,
        .case = 1,
        .child = field,
    });
    res.* = sema.ExprResult.init2(case);
    res.addressable = result.addressable;
}

pub fn access_option_payload(c: *cy.Chunk, ctx: *cy.BuiltinContext, res: *sema.ExprResult) !void {
    const option = try c.sema_expr_cstr_template(ctx.args[0], c.sema.option_tmpl);
    const option_t = option.type.cast(.option);
    if (option_t.zero_union) {
        res.* = try sema_expr.semaBitcast(c, option, option_t.child_t, ctx.node);
        res.addressable = option.addressable;
    } else {
        res.* = try sema_access.semaField(c, option, ctx.args[0], 1, option_t.child_t, ctx.node);
    }
}

pub fn access_choice_case(c: *cy.Chunk, ctx: *cy.BuiltinContext, res: *sema.ExprResult) !void {
    const choice = try c.semaExpr(ctx.args[0], .{});
    if (choice.type.kind() != .choice) {
        const name = try c.sema.allocTypeName(choice.type);
        defer c.alloc.free(name);
        return c.reportErrorFmt("Expected a choice type, found `{}`.", &.{v(name)}, ctx.node);
    }
    const choice_t = choice.type.cast(.choice);
    const tag = try cte.evalCheck(c, ctx.args[1], choice_t.tag_t);
    const payload_t = choice.type.cast(.choice).getCaseByTag(@intCast(tag.value.asInt())).payload_t;
    const expr = try c.ir.newExpr(.field, payload_t, ctx.node, .{
        .idx = 1,
        .rec = choice.ir,
    });
    res.* = sema.ExprResult.init2(expr);
    res.addressable = choice.addressable;
}

pub fn dump_frame(t: *cy.Thread) !C.Ret {
    _ = t.ret(void);

    const prev_pc = t.c.fp[1].retPcPtr;
    const prev_fp = t.c.fp[2].retFramePtr;

    const func_info = cy.debug.get_pc_func_metadata(t.c.vm, prev_pc);
    const frame = prev_fp[0..func_info.stack_size];

    var wa = std.Io.Writer.Allocating.init(t.alloc);
    defer wa.deinit();
    var w = &wa.writer;

    try w.writeAll("frame: ");
    for (0..func_info.ret_size) |i| {
        try w.print("%{}={}, ", .{i, frame[i].val});
    }
    try w.print("info={}, ret_pc={*}, ret_fp={*}\n", .{
        frame[func_info.ret_size].val,
        frame[func_info.ret_size+1].retPcPtr,
        frame[func_info.ret_size+2].retFramePtr,
    });
    try w.writeAll("  locals: ");
    for (func_info.ret_size+4..frame.len) |i| {
        try w.print("%{}={}, ", .{i, frame[i].val});
    }
    t.c.vm.log(wa.written());
    return C.RetOk;
}

pub fn event(t: *cy.Thread) !C.Ret {
    const ret = t.ret(i64);
    ret.* = @intCast(cy.event_id);
    return C.RetOk;
}

pub fn init_choice(c: *cy.Chunk, ctx: *cy.BuiltinContext, out: *sema.ExprResult) !void {
    const choice_t = try cte.evalType(c, ctx.args[0]);
    if (choice_t.kind() != .choice) {
        const name = try c.sema.allocTypeName(choice_t);
        defer c.alloc.free(name);
        return c.reportErrorFmt("Expected a choice type, found `{}`.", &.{v(name)}, ctx.node);
    }

    const tag_t = choice_t.cast(.choice).tag_t;
    const tagv = try cte.evalCheck(c, ctx.args[1], tag_t);
    const tag = tagv.value.asInt();

    const case = choice_t.cast(.choice).getCaseByTag(@intCast(tag));

    var payload = try c.semaExprCstr(ctx.args[2], case.payload_t);
    payload = try sema_move.semaOwn(c, payload, ctx.args[2]);
    out.* = try sema_init.semaInitChoice(c, case.type, case.idx, case.val, payload, ctx.node);
}

pub fn choice_tag_eval(c: *cy.Chunk, ctx: *cy.BuiltinContext) !cy.TypeValue {
    const argv = try cte.eval(c, ctx.args[0]);
    // The tag is a number: the choice is not kept (N-314).
    defer c.heap.destructValue(argv);
    if (argv.type.kind() != .choice) {
        const name = try c.sema.allocTypeName(argv.type);
        defer c.alloc.free(name);
        return c.reportErrorFmt("Expected a choice type, found `{}`.", &.{v(name)}, ctx.node);
    }
    const arg = argv.value.asPtr(*cy.heap.HeapObject);
    const tag_t = argv.type.cast(.choice).tag_t;
    return cy.TypeValue.init(tag_t, arg.object.getValuesPtr()[0]);
}

pub fn choice_tag(c: *cy.Chunk, ctx: *cy.BuiltinContext, out: *sema.ExprResult) !void {
    const rec = try c.semaExpr(ctx.args[0], .{});
    if (rec.type.kind() != .choice) {
        const name = try c.sema.allocTypeName(rec.type);
        defer c.alloc.free(name);
        return c.reportErrorFmt("Expected a choice type, found `{}`.", &.{v(name)}, ctx.node);
    }
    const tag_t = rec.type.cast(.choice).tag_t;
    const loc = try c.ir.newExpr(.field, tag_t, ctx.node, .{
        .idx = 0,
        .rec = rec.ir,
    });
    out.* = sema.ExprResult.init2(loc);
}

pub fn is_result_error(c: *cy.Chunk, ctx: *cy.BuiltinContext, out: *sema.ExprResult) !void {
    const res = try c.semaExpr(ctx.args[0], .{});
    const loc = try c.ir.newExpr(.field, c.sema.i64_t, ctx.node, .{
        .idx = 0,
        .rec = res.ir,
    });
    const tag = sema.ExprResult.init(loc, c.sema.i64_t);
    out.* = try c.semaIsZero(tag, ctx.node);
}

pub fn is_none(c: *cy.Chunk, ctx: *cy.BuiltinContext, out: *sema.ExprResult) !void {
    var res = try c.semaExpr(ctx.args[0], .{});
    res = try sema_move.semaManage(c, res, ctx.node);
    out.* = try c.semaIsNone(res, ctx.node);
}

pub fn enum_int_values(c: *cy.Chunk, ctx: *cy.ConstEvalContext) !cy.TypeValue {
    const enum_t = ctx.func.instance.?.params[0].asPtr(*cy.Type);
    if (enum_t.kind() != .enum_t) {
        return c.reportError("Expected an enum type.", ctx.node);
    }
    const cases = enum_t.cast(.enum_t).cases();
    const buffer_t = ctx.func.sig.ret;
    const res = try c.heap.new_eval_buffer_undef(buffer_t, cases.len);
    for (cases, 0..) |case, i| {
        var val = cy.Value.initInt(@intCast(case.val));
        try res.asHeapObject().eval_buffer.init_elem(c.heap, c.sema.i64_t, i, @ptrCast(&val));
    }
    return cy.TypeValue.init(ctx.func.sig.ret, res);
}

pub fn enum_values(c: *cy.Chunk, ctx: *cy.ConstEvalContext) !cy.TypeValue {
    const enum_t = ctx.func.instance.?.params[0].asPtr(*cy.Type);
    if (enum_t.kind() != .enum_t) {
        return c.reportError("Expected an enum type.", ctx.node);
    }
    const cases = enum_t.cast(.enum_t).cases();
    const buffer_t = ctx.func.sig.ret;
    const res = try c.heap.new_eval_buffer_undef(buffer_t, cases.len);
    for (cases, 0..) |case, i| {
        var val = cy.Value.initInt(@intCast(case.val));
        try res.asHeapObject().eval_buffer.init_elem(c.heap, enum_t, i, @ptrCast(&val));
    }
    return cy.TypeValue.init(ctx.func.sig.ret, res);
}

pub fn enum_case(c: *cy.Chunk, ctx: *cy.ConstEvalContext) !cy.TypeValue {
    const T = ctx.func.instance.?.params[0].asPtr(*cy.Type);
    if (T.kind() != .enum_t) {
        return c.reportError("Expected an enum type.", ctx.node);
    }
    const enum_val = ctx.args[0].asInt();

    const case = T.cast(.enum_t).getCaseByTag(@intCast(enum_val));
    const case_t = (try c.findResolvedType("meta.EnumCase", ctx.node)).?;
    const case_v = try c.heap.newInstance(case_t, &.{
        field_init("name", try c.heap.init_eval_str(case.head.name())),
    });
    return cy.TypeValue.init(case_t, case_v);
}

pub fn eval(c: *cy.Chunk, ctx: *cy.ConstEvalContext) !cy.TypeValue {
    // Not implemented. This used to abort the host.
    return c.reportError("`meta.eval` is not supported yet. Use the compile-time expression `#{}`.", ctx.node);
}

pub fn error_(c: *cy.Chunk, ctx: *cy.ConstEvalContext) !cy.TypeValue {
    const msg = ctx.args[0].as_eval_str();
    defer c.heap.release(ctx.args[0]);
    return c.reportError(msg, ctx.node);
}

pub fn log_(c: *cy.Chunk, ctx: *cy.ConstEvalContext) !cy.TypeValue {
    const val_t = ctx.func.instance.?.params[0].asPtr(*cy.Type);
    const val = ctx.args[0];
    // The call site releases the reference arguments of a function that the host evaluates (`matchGenericFuncCt`),
    // such as an `EvalStr`. Releasing them here too would free the string twice.
    defer if (!val_t.isObjectLike()) c.heap.destructValue2(val_t, val);

    var w = std.Io.Writer.Allocating.init(c.alloc);
    defer w.deinit();
    _ = try c.heap.writeValue(&w.writer, val_t.id(), val, false);
    try w.writer.writeByte('\n');
    c.vm.log(w.written());
    return cy.TypeValue.init(c.sema.void_t, cy.Value.Void);
}

pub fn init_type_eval(c: *cy.Chunk, ctx: *cy.BuiltinContext) !cy.TypeValue {
    const node = ctx.args[1];
    const type_ = try cte.evalType(c, ctx.args[0]);

    if (node.type() != .init_lit) {
        return c.reportErrorFmt("Expected an initializer literal, found `{}`.", &.{v(node.type())}, ctx.node);
    }

    const init_n = node.cast(.init_lit);
    switch (type_.kind()) {
        .struct_t => {
            const struct_t = type_.cast(.struct_t);
            const expr = try cy.cte.evalInitStruct(c, struct_t, init_n);
            return cy.cte.exprToValue(c, expr, ctx.node);
        },
        else => {
            return error.TODO;
        }
    }
}

pub fn init_type(c: *cy.Chunk, ctx: *cy.BuiltinContext, out: *sema.ExprResult) !void {
    const node = ctx.args[1];
    const type_ = try cte.evalType(c, ctx.args[0]);

    if (node.type() != .init_lit) {
        return c.reportErrorFmt("Expected an initializer literal, found `{}`.", &.{v(node.type())}, ctx.node);
    }

    const init_n = node.cast(.init_lit);
    switch (type_.kind()) {
        .struct_t => {
            const struct_t = type_.cast(.struct_t);

            if (init_n.array_like) {
                if (struct_t.tuple) {
                    out.* = try c.semaTupleInit(type_, struct_t.fields(), init_n);
                    return;
                } else {
                    return c.reportError("Expected an initializer with fields.", @ptrCast(init_n));
                }
            }
            out.* = try c.semaInitStruct(struct_t, init_n);
            return;
        },
        .enum_t => {
            return c.reportErrorFmt("An enum value is one of its cases. An initializer cannot make one.", &.{}, @ptrCast(init_n));
        },
        // .hostobj => {
        //     if (type_sym.getMod().getSym("$initPairs") == null) {
        //         const type_name = try c.sema.allocTypeName(type_);
        //         defer c.alloc.free(type_name);
        //         return c.reportErrorFmt("Can not initialize the type `{}`. `$initPairs` is not defined for the type.", &.{v(type_name)}, node.left);
        //     }
        //     return semaInitPairs(c, @ptrCast(type_.sym()), node.lit);
        // },
        .vector => {
            out.* = try c.semaInitFixedArray(type_.cast(.vector), init_n);
            return;
        },
        // .pointer => {
        //     if (type_sym.getMod().getSym("$initPairs") == null) {
        //         const type_name = try c.sema.allocTypeName(type_);
        //         defer c.alloc.free(type_name);
        //         return c.reportErrorFmt("Can not initialize the type `{}`. `$initPairs` is not defined for the type.", &.{v(type_name)}, node.left);
        //     }
        //     return semaInitPairs(c, @ptrCast(type_.sym()), node.lit);
        // },
        else => {
            return error.TODO;
        }
    }
}

pub fn build_mode(c: *cy.Chunk, ctx: *cy.ConstEvalContext) !cy.TypeValue {
    const res_t = (try c.findResolvedType("meta.BuildMode", ctx.node)).?;
    return cy.TypeValue.init(res_t, Value.initR64(0));
}

pub fn build_flag(c: *cy.Chunk, ctx: *cy.ConstEvalContext) !cy.TypeValue {
    defer c.heap.release(ctx.args[0]);
    const has_flag = c.compiler.build_flags.contains(ctx.args[0].asString());
    return cy.TypeValue.init(c.sema.bool_t, cy.Value.initBool(has_flag));
}

pub fn build_option(c: *cy.Chunk, ctx: *cy.ConstEvalContext) !cy.TypeValue {
    defer c.heap.release(ctx.args[0]);
    const option_t = (try c.findResolvedType("?str", ctx.node)).?;
    const s = c.compiler.build_options.get(ctx.args[0].asString()) orelse {
        const res = try c.heap.newNone(option_t.cast(.option));
        return cy.TypeValue.init(option_t, res);
    };
    const str = try c.heap.newStr(s);
    const res = try c.heap.newSome(option_t.cast(.option), str);
    return cy.TypeValue.init(option_t, res);
}

pub fn full_version(c: *cy.Chunk, ctx: *cy.ConstEvalContext) !cy.TypeValue {
    const str = try c.heap.init_eval_str(build_config.full_version);
    return cy.TypeValue.init(ctx.func.sig.ret, str);
}

pub fn load_(c: *cy.Chunk, cx: *cy.ConstEvalContext) !cy.TypeValue {
    const path = cx.args[0].asString();
    defer c.heap.release(cx.args[0]);

    // The script reads at compile time with the host's authority. A host that denies C to a script with `deny_ffi`
    // also denies it the file system here. See `docs/decisions/project_meta_load_root.md`.
    if (c.compiler.config.deny_ffi and !sema_expr.isBuiltinModuleNode(c, cx.node)) {
        return c.reportError("`meta.load` is not allowed. The host disabled C FFI for this script (`deny_ffi`), which also keeps it from reading files at compile time. Pass the file's contents to the script instead.", cx.node);
    }
    const root_path = std.Io.Dir.path.dirname(c.compiler.main_chunk.srcUri) orelse {
        return c.reportError("Cannot tell the directory of the main source.", cx.node);
    };
    if (std.Io.Dir.path.isAbsolute(path) or !pathStaysInside(path)) {
        return c.reportErrorFmt("`meta.load` reads files under the directory of the main source. `{}` leaves it. Copy the file next to the script, or pass its contents to the script.", &.{v(path)}, cx.node);
    }
    // A host can give a uri that is not a path (`scripts/turn.cy`, a URL). It has no directory to read from.
    if (!std.Io.Dir.path.isAbsolute(root_path)) {
        return c.reportError("Cannot tell the directory of the main source.", cx.node);
    }
    const io = stdx.io();
    var dir = std.Io.Dir.openDirAbsolute(io, root_path, .{}) catch |err| {
        return c.reportErrorFmt("`meta.load` cannot open the directory of the main source: {}.", &.{v(@errorName(err))}, cx.node);
    };
    defer dir.close(io);

    // A symbolic link under the directory can still point out of it.
    if (dir.realPathFileAlloc(io, ".", c.alloc)) |root_real| {
        defer c.alloc.free(root_real);
        const file_real = dir.realPathFileAlloc(io, path, c.alloc) catch |err| {
            return c.reportErrorFmt("`meta.load` cannot read `{}`: {}.", &.{v(path), v(@errorName(err))}, cx.node);
        };
        defer c.alloc.free(file_real);
        // `/proj2/x` is not under `/proj`, so a separator must follow the root. A root such as `/` or `C:\\` already
        // ends with one.
        const root_sep = root_real.len > 0 and std.Io.Dir.path.isSep(root_real[root_real.len - 1]);
        const inside = file_real.len > root_real.len and std.mem.startsWith(u8, file_real, root_real) and
            (root_sep or std.Io.Dir.path.isSep(file_real[root_real.len]));
        if (!inside) {
            return c.reportErrorFmt("`meta.load` reads files under the directory of the main source. `{}` leaves it. Copy the file next to the script, or pass its contents to the script.", &.{v(path)}, cx.node);
        }
    } else |err| {
        // This platform has no real paths (wasi), so only the path check above applies. Any other failure is an error,
        // because it would turn the check of symbolic links off.
        if (err != error.OperationUnsupported) {
            return c.reportErrorFmt("`meta.load` cannot open the directory of the main source: {}.", &.{v(@errorName(err))}, cx.node);
        }
    }

    const data = dir.readFileAlloc(io, path, c.alloc, .limited(1e9)) catch |err| {
        return c.reportErrorFmt("`meta.load` cannot read `{}`: {}.", &.{v(path), v(@errorName(err))}, cx.node);
    };
    defer c.alloc.free(data);

    const str = try c.heap.init_eval_str(data);
    return cy.TypeValue.init(c.sema.eval_str_t, str);
}

/// Whether the relative `path` stays inside its directory, so that no `..` climbs above the start.
fn pathStaysInside(path: []const u8) bool {
    var depth: usize = 0;
    var it = std.mem.tokenizeAny(u8, path, "/\\");
    while (it.next()) |part| {
        if (std.mem.eql(u8, part, ".")) continue;
        if (std.mem.eql(u8, part, "..")) {
            if (depth == 0) return false;
            depth -= 1;
        } else {
            depth += 1;
        }
    }
    return true;
}

pub fn mod_uri(c: *cy.Chunk, ctx: *cy.ConstEvalContext) !cy.TypeValue {
    _ = ctx;
    const str = try c.heap.init_eval_str(c.srcUri);
    return cy.TypeValue.init(c.sema.eval_str_t, str);
}

const StructConfig = extern struct {
    tuple: bool,
};

pub fn new_struct(c: *cy.Chunk, ctx: *cy.ConstEvalContext) !cy.TypeValue {
    const fields_ptr = ctx.args[0].asPtr([*]sema_type.StructField);
    const num_fields: usize = @intCast(ctx.func.instance.?.params[0].asInt());
    const fields = fields_ptr[0..num_fields];
    defer c.heap.release(ctx.args[0]);

    const config = ctx.args[1].asPtr(*StructConfig);
    defer c.heap.release(ctx.args[1]);

    const new_t = try c.sema.createType(.struct_t, .{
        .cstruct = false,
        .opaque_t = false,
        .tuple = config.tuple,
    });
    _ = try c.createTypeSym(&c.sym.head, "Struct", new_t, ctx.node);
    try sema_type.reifyStructType(c, new_t.cast(.struct_t), fields, ctx.node);

    return cy.TypeValue.init(c.sema.type_t, cy.Value.initPtr(new_t));
}

pub fn PartialStructLayout_is_field_active(c: *cy.Chunk, ctx: *cy.ConstEvalContext) !cy.TypeValue {
    const layout = ctx.args[0].asPtr(*sema.PartialStructLayout);
    const state_offset = ctx.args[1].asInt();
    const res = Value.initBool(layout.fields[@intCast(state_offset)]);
    return TypeValue.init(c.sema.bool_t, res);
}

pub fn PartialStructLayout_field_layout(c: *cy.Chunk, ctx: *cy.ConstEvalContext) !cy.TypeValue {
    const layout = ctx.args[0].asPtr(*sema.PartialStructLayout);
    const state_offset: usize = @intCast(ctx.args[1].asInt());
    const state_len: usize = @intCast(ctx.args[2].asInt());
    const option_t = try sema.getOptionType(c, c.sema.getType(bt.PartialStructLayout));
    const actives = layout.fields[state_offset..state_offset + state_len];
    if (std.mem.findScalar(bool, actives, false) == null) {
        // No inactives.
        const res = try c.heap.newNone(option_t.cast(.option));
        return TypeValue.init(option_t, res);
    }

    const field_layout = try sema_access.ensure_partial_struct_layout(c, actives);
    const res = try c.heap.newSome(option_t.cast(.option), Value.initPtr(field_layout));
    return TypeValue.init(option_t, res);
}

pub fn is_inline_eval(c: *cy.Chunk, ctx: *cy.ConstEvalContext) !cy.TypeValue {
    _ = ctx;
    const rctx = sema_resolve.getResolveContext(c);
    const res = cy.Value.initBool(rctx.is_inline_eval);
    return cy.TypeValue.init(c.sema.bool_t, res);
}

pub fn is_vm_target(c: *cy.Chunk, ctx: *cy.ConstEvalContext) !cy.TypeValue {
    _ = ctx;
    const res = cy.Value.initBool(c.compiler.config.backend == C.BackendVM);
    return cy.TypeValue.init(c.sema.bool_t, res);
}

pub const SystemKind = enum {
    linux,
    macos,
    windows,
    wasi,
};

pub fn system(c: *cy.Chunk, ctx: *cy.ConstEvalContext) !cy.TypeValue {
    _ = c;
    const kind = @field(SystemKind, @tagName(builtin.target.os.tag));
    return cy.TypeValue.init(ctx.func.sig.ret, cy.Value.initInt(@backingInt(kind)));
}

pub fn cpu(c: *cy.Chunk, ctx: *cy.ConstEvalContext) !cy.TypeValue {
    const str = try c.heap.init_eval_str(@tagName(builtin.target.cpu.arch));
    return cy.TypeValue.init(ctx.func.sig.ret, str);
}

pub fn endian_(c: *cy.Chunk, ctx: *cy.ConstEvalContext) !cy.TypeValue {
    _ = c;
    if (builtin.target.cpu.arch.endian() == .little) {
        return cy.TypeValue.init(ctx.func.sig.ret, cy.Value.initInt(0));
    } else {
        return cy.TypeValue.init(ctx.func.sig.ret, cy.Value.initInt(1));
    }
}

pub fn enum_name_eval(c: *cy.Chunk, ctx: *cy.ConstEvalContext) !cy.TypeValue {
    const value = ctx.args[0];
    const type_ = ctx.func.sig.params()[0].get_type();
    if (type_.kind() != .enum_t) {
        return c.reportError("Expected an enum type.", ctx.node);
    }
    const case = type_.cast(.enum_t).getCaseByTag(@intCast(value.asUint()));
    return cy.TypeValue.init(ctx.func.sig.ret, try c.heap.init_eval_str(case.head.name()));
}

pub fn trace_enabled(c: *cy.Chunk, ctx: *cy.ConstEvalContext) !cy.TypeValue {
    _ = ctx;
    return cy.TypeValue.init(c.sema.bool_t, Value.initBool(build_config.trace));
}

pub fn pointer_width(c: *cy.Chunk, ctx: *cy.ConstEvalContext) !cy.TypeValue {
    _ = ctx;
    return cy.TypeValue.init(c.sema.i64_t, Value.initInt(builtin.target.ptrBitWidth()));
}

fn reachable(c: *cy.Chunk, ctx: *cy.ConstEvalContext) !cy.TypeValue {
    return cy.TypeValue.init(ctx.func.sig.ret, cy.Value.initBool(c.block().endReachable));
}

fn has_decl(c: *cy.Chunk, ctx: *cy.ConstEvalContext) !cy.TypeValue {
    const parent_n = ctx.args[0].asPtr(*ast.Node);
    const name = ctx.args[1].as_eval_str();
    defer c.heap.release(ctx.args[1]);
    const parent = try cy.cte.evalSym(c, parent_n);
    if (parent.type == .type_const) {
        // The declarations are those of the type that the body returns, so the body is resolved first. Using `S` in its
        // own body is an error.
        try cy.sema_type.resolve_type_const2(c, parent.cast(.type_const), parent_n);
    }
    const res = try c.getResolvedSym(parent, name, ctx.node);
    var has = res != null;
    if (!has) {
        // An operator that a newtype takes from its field (`with Ops[`<`]`) also counts as a declaration of the type.
        if (parent.getStaticType()) |type_| {
            if (type_.kind() == .struct_t) {
                for (0..@intFromEnum(cy.BinaryExprOp.dummy)) |i| {
                    const op: cy.BinaryExprOp = @enumFromInt(i);
                    if (type_.cast(.struct_t).takesOp(op) and std.mem.eql(u8, op.name(), name)) has = true;
                }
            }
        }
    }
    return cy.TypeValue.init(ctx.func.sig.ret, cy.Value.initBool(has));
}

/// Returns the index of the struct field `name` of `type_`.
fn structField(c: *cy.Chunk, type_: *cy.Type, name: []const u8, node: *ast.Node) !usize {
    try sema_type.ensure_resolved_type(c, type_, node);
    if (type_.kind() != .struct_t) {
        const tname = try c.sema.allocTypeName(type_);
        defer c.alloc.free(tname);
        return c.reportErrorFmt("Expected a struct type, found `{}`.", &.{v(tname)}, node);
    }
    const sym = type_.sym().getMod().getSym(name) orelse {
        return c.reportErrorFmt("No such field `{}`.", &.{v(name)}, node);
    };
    if (sym.type != .field) {
        return c.reportErrorFmt("`{}` is not a field.", &.{v(name)}, node);
    }
    return sym.cast(.field).idx;
}

fn has_field_default(c: *cy.Chunk, ctx: *cy.ConstEvalContext) !cy.TypeValue {
    const type_ = ctx.args[0].asPtr(*cy.Type);
    const name = ctx.args[1].as_eval_str();
    defer c.heap.release(ctx.args[1]);
    const idx = try structField(c, type_, name, ctx.node);
    const has = type_.cast(.struct_t).fields()[idx].init_n != null;
    return cy.TypeValue.init(ctx.func.sig.ret, cy.Value.initBool(has));
}

/// Evaluates the default initializer of a struct field, as a struct literal that leaves out the field does.
pub fn field_default(c: *cy.Chunk, ctx: *cy.BuiltinContext, res: *sema.ExprResult) !void {
    const type_ = try cte.evalType(c, ctx.args[0]);
    const name_res = try cte.evalCheck(c, ctx.args[1], c.sema.eval_str_t);
    const name = name_res.value.as_eval_str();
    defer c.heap.release(name_res.value);
    const idx = try structField(c, type_, name, ctx.node);
    const struct_t = type_.cast(.struct_t);
    if (struct_t.fields()[idx].init_n == null) {
        return c.reportErrorFmt("The field `{}` has no default value.", &.{v(name)}, ctx.node);
    }
    res.* = try sema_init.semaFieldDefault(c, struct_t, idx);
}

pub fn type_id_(c: *cy.Chunk, ctx: *cy.ConstEvalContext) !cy.TypeValue {
    _ = c;
    const type_ = ctx.args[0].asPtr(*cy.Type);
    const val = cy.Value.initInt(@intCast(type_.id()));
    return cy.TypeValue.init(ctx.func.sig.ret, val);
}

pub fn type_managed(c: *cy.Chunk, ctx: *cy.ConstEvalContext) !cy.TypeValue {
    _ = c;
    const type_ = ctx.args[0].asPtr(*cy.Type);
    const managed = type_.isManaged();
    return cy.TypeValue.init(ctx.func.sig.ret, cy.Value.initBool(managed));
}

pub fn type_borrow_marked(c: *cy.Chunk, ctx: *cy.ConstEvalContext) !cy.TypeValue {
    _ = c;
    const marked = ctx.args[0].asPtr(*cy.Type).isBorrowMarked();
    return cy.TypeValue.init(ctx.func.sig.ret, cy.Value.initBool(marked));
}

pub fn type_runs_script(c: *cy.Chunk, ctx: *cy.ConstEvalContext) !cy.TypeValue {
    _ = c;
    var path: cy.sema_call.TypePath = .{};
    const res = cy.sema_call.typeRunsScript(ctx.args[0].asPtr(*cy.Type), &path);
    return cy.TypeValue.init(ctx.func.sig.ret, cy.Value.initBool(res));
}

pub fn type_drops_script(c: *cy.Chunk, ctx: *cy.ConstEvalContext) !cy.TypeValue {
    _ = c;
    const t = ctx.args[0].asPtr(*cy.Type);
    var path: cy.sema_call.TypePath = .{};
    const res = t.isManaged() and !t.isObjectLike() and cy.sema_call.typeRunsScript(t, &path);
    return cy.TypeValue.init(ctx.func.sig.ret, cy.Value.initBool(res));
}

pub fn type_fn_ret(c: *cy.Chunk, ctx: *cy.ConstEvalContext) !cy.TypeValue {
    const type_ = ctx.args[0].asPtr(*cy.Type);
    if (type_.kind() == .func_ptr) {
        const ret = type_.cast(.func_ptr).sig.ret;
        return cy.TypeValue.init(ctx.func.sig.ret, Value.initPtr(ret));
    } else if (type_.kind() == .func_sym) {
        const ret = type_.cast(.func_sym).sig.ret;
        return cy.TypeValue.init(ctx.func.sig.ret, Value.initPtr(ret));
    } else {
        return c.reportError("Expected a function pointer type.", ctx.node);
    }
}

pub fn type_struct_state_len(c: *cy.Chunk, ctx: *cy.ConstEvalContext) !cy.TypeValue {
    const type_ = ctx.args[0].asPtr(*cy.Type);
    if (type_.kind() != .struct_t) {
        return c.reportError("Expected a struct type.", ctx.node);
    }
    const state_len = type_.cast(.struct_t).field_state_len;
    return cy.TypeValue.init(ctx.func.sig.ret, Value.initInt(@intCast(state_len)));
}

pub fn type_name_rt(t: *cy.Thread) !C.Ret {
    if (!cy.Trace) {
        return t.ret_panic("This needs a build with `TRACE`.");
    }

    const ret = t.ret(cy.heap.Str);
    const id: cy.TypeId = @intCast(t.param(i64));

    t.c.vm.c.rw_lock.read_lock();
    defer t.c.vm.c.rw_lock.read_unlock();

    const name_ptr = t.c.vm.c.types_ptr[id].name_ptr;
    const name_len = t.c.vm.c.types_ptr[id].name_len;
    ret.* = try t.heap.init_str(name_ptr[0..name_len]);
    return C.RetOk;
}

pub fn type_name(c: *cy.Chunk, ctx: *cy.ConstEvalContext) !cy.TypeValue {
    const type_ = ctx.args[0].asPtr(*cy.Type);
    const name = try c.sema.allocTypeName(type_);
    defer c.alloc.free(name);
    const val = try c.heap.init_eval_str(name);
    return cy.TypeValue.init(ctx.func.sig.ret, val);
}

pub fn type_size(c: *cy.Chunk, ctx: *cy.ConstEvalContext) !cy.TypeValue {
    const type_ = ctx.args[0].asPtr(*cy.Type);
    if (!type_.has_size()) {
        const name = try c.sema.allocTypeName(type_);
        defer c.alloc.free(name);
        return c.reportErrorFmt("The type `{}` has no size.", &.{cy.fmt.v(name)}, ctx.node);
    }
    const val = cy.Value.initInt(@intCast(type_.size()));
    return cy.TypeValue.init(ctx.func.sig.ret, val);
}

pub fn type_of(c: *cy.Chunk, ctx: *cy.ConstEvalContext) !cy.TypeValue {
    const expr = ctx.args[0].asPtr(*cy.ast.Node);
    if (c.semaBlocks.items.len == 0) {
        const res = try c.semaExpr(expr, .{});
        return cy.TypeValue.init(ctx.func.sig.ret, cy.Value.initPtr(res.type));
    }
    // Only the type of the expression is needed, so the expression must not run. The statements it lowers to (such as
    // the hidden local of an `if` expression and its branches) go in a block behind `if false`. The value is dropped at
    // the end of that block.
    const block_id = try sema_local.pushBlock(c, expr);
    c.semaBlocks.items[block_id].type_of = true;
    const res = try c.semaExpr(expr, .{});
    if (res.resType != .ct_value and res.type.id() != bt.Void) {
        _ = try c.ir.pushStmt(.discard, expr, .{ .expr = res.ir });
    }
    const stmts = try sema_local.popBlock(c);
    const cond = try c.ir.newExpr(.falsev, c.sema.bool_t, expr, .{});
    _ = try c.ir.pushStmt(.if_block, expr, .{
        .cond_expr = cond,
        .body_head = stmts.first,
    });
    const val = cy.Value.initPtr(res.type);
    return cy.TypeValue.init(ctx.func.sig.ret, val);
}

pub fn type_init(c: *cy.Chunk, ctx: *cy.ConstEvalContext) !cy.TypeValue {
    const name = ctx.args[0].asString();
    defer c.heap.release(ctx.args[0]);
    const res = try sema_local.lookupStaticIdent(c, name, ctx.node) orelse {
        return c.reportErrorFmt("Cannot find the symbol `{}`.", &.{v(name)}, ctx.node);
    };
    switch (res) {
        .capture,
        .local => {
            return c.reportErrorFmt("Expected a type, found the local `{}`.", &.{v(name)}, ctx.node);
        },
        .static => |sym| {
            // if (sym.type == .const_) {
            //     const const_ = sym.cast(.const_);
            //     try sema_resolve.resolveConst(c, const_);
            //     const dupe = try c.heap.copyValue2(const_.type, const_.value);
            //     return Expr.initValue2(const_.type, dupe);
            // }
            if (sym.type == .type) {
                return cy.TypeValue.init(c.sema.type_t, cy.Value.initPtr(sym.cast(.type).type));
            } else {
                return c.reportErrorFmt("Expected a type, found `{}`.", &.{v(sym.type)}, ctx.node);
            }
        },
        .ct_var => |ct_var| {
            _ = ct_var;
            return error.TODO;
            // return Expr.initCtVar(ct_var);
        },
        .ct_value => |ct_value| {
            _ = ct_value;
            return error.TODO;
            // return Expr.initValue(ct_value);
        },
    }
}

const field_init = cy.heap.field_init;

fn type_info2(c: *cy.Chunk, type_: *cy.Type, node: *ast.Node) !cy.Value {
    const info_t = (try c.findResolvedType("meta.TypeInfo", node)).?;
    // Resolving `TypeInfo` declares its cases and the info structs. A `type.info` call at the top level of a script can
    // be evaluated before anything else used `TypeInfo`, so it is resolved here.
    try sema_type.ensure_resolved_type(c, info_t, c.ast.null_node);
    // Resolve the type itself for the same reason. A struct that a top-level `#info := type.info(T)` reads has no
    // fields until it is resolved.
    try sema_type.ensure_resolved_type(c, type_, node);
    if (cy.types.errSetOf(type_) != null) {
        // A value of an error set is an `error`.
        return c.heap.newChoice(info_t, "error", cy.Value.Void);
    }
    switch (type_.id()) {
        bt.Never => {
            return c.heap.newChoice(info_t, "never", cy.Value.Void);
        },
        bt.Void => {
            return c.heap.newChoice(info_t, "void", cy.Value.Void);
        },
        bt.Type => {
            return c.heap.newChoice(info_t, "type", cy.Value.Void);
        },
        bt.Error => {
            return c.heap.newChoice(info_t, "error", cy.Value.Void);
        },
        else => {
            switch (type_.kind()) {
                .float => {
                    const bits = type_.cast(.float).bits;
                    const float_info_t = (try c.findResolvedType("meta.FloatInfo", node)).?;
                    const float_info = try c.heap.newInstance(float_info_t, &.{
                        field_init("bits", cy.Value.initInt(bits)),
                    });
                    return c.heap.newChoice(info_t, "float", float_info);
                },
                .ref_trait => {
                    const case_t = (try c.findResolvedType("meta.RefTraitInfo", node)).?;
                    const trait_ref = type_.cast(.ref_trait);
                    const child_t = cy.Value.initPtr(trait_ref.generic);
                    const case = try c.heap.newInstance(case_t, &.{
                        field_init("child", child_t),
                    });
                    return c.heap.newChoice(info_t, "ref_trait", case);
                },
                .borrow_trait => {
                    const case_t = (try c.findResolvedType("meta.BorrowTraitInfo", node)).?;
                    const borrow_trait = type_.cast(.borrow_trait);
                    const child_t = cy.Value.initPtr(borrow_trait.generic);
                    const case = try c.heap.newInstance(case_t, &.{
                        field_init("child", child_t),
                    });
                    return c.heap.newChoice(info_t, "borrow_trait", case);
                },
                .borrow => {
                    const borrow_info_t = (try c.findResolvedType("meta.BorrowInfo", node)).?;
                    const borrow = type_.cast(.borrow);
                    const child_t = cy.Value.initPtr(borrow.child_t);
                    const borrow_info = try c.heap.newInstance(borrow_info_t, &.{
                        field_init("child", child_t),
                    });
                    return c.heap.newChoice(info_t, "borrow", borrow_info);
                },
                .pointer => {
                    const ptr_info_t = (try c.findResolvedType("meta.PointerInfo", node)).?;
                    const pointer = type_.cast(.pointer);
                    const child_t = cy.Value.initPtr(pointer.child_t);
                    const ptr_info = try c.heap.newInstance(ptr_info_t, &.{
                        field_init("child", child_t),
                    });
                    if (pointer.ref) {
                        return c.heap.newChoice(info_t, "ref", ptr_info);
                    } else {
                        return c.heap.newChoice(info_t, "ptr", ptr_info);
                    }
                },
                .raw => {
                    const raw_t = type_.cast(.raw);
                    const raw_info_t = (try c.findResolvedType("meta.RawInfo", node)).?;
                    const raw_info = try c.heap.newInstance(raw_info_t, &.{
                        field_init("bits", cy.Value.initInt(raw_t.bits)),
                    });
                    return c.heap.newChoice(info_t, "raw", raw_info);
                },
                .int => {
                    const int_t = type_.cast(.int);
                    const int_info_t = (try c.findResolvedType("meta.IntInfo", node)).?;
                    const int_info = try c.heap.newInstance(int_info_t, &.{
                        field_init("bits", cy.Value.initInt(int_t.bits)),
                    });
                    return c.heap.newChoice(info_t, "int", int_info);
                },
                .bool => {
                    return c.heap.newChoice(info_t, "bool", cy.Value.Void);
                },
                .generic_trait => {
                    const name = type_.name();
                    const trait_info_t = (try c.findResolvedType("meta.TraitInfo", node)).?;
                    const trait_info = try c.heap.newInstance(trait_info_t, &.{
                        field_init("name", try c.heap.init_eval_str(name)),
                    });
                    return c.heap.newChoice(info_t, "trait", trait_info);
                },
                .partial_vector => {
                    const vector_t = type_.cast(.partial_vector);
                    const vector_info_t = (try c.findResolvedType("meta.VectorInfo", node)).?;
                    const vector_info = try c.heap.newInstance(vector_info_t, &.{
                        field_init("len", cy.Value.initInt(@intCast(vector_t.n))),
                        field_init("elem", cy.Value.initPtr(vector_t.elem_t)),
                    });
                    return c.heap.newChoice(info_t, "partial_vector", vector_info);
                },
                .vector => {
                    const vector_t = type_.cast(.vector);
                    const vector_info_t = (try c.findResolvedType("meta.VectorInfo", node)).?;
                    const vector_info = try c.heap.newInstance(vector_info_t, &.{
                        field_init("len", cy.Value.initInt(@intCast(vector_t.n))),
                        field_init("elem", cy.Value.initPtr(vector_t.elem_t)),
                    });
                    return c.heap.newChoice(info_t, "vector", vector_info);
                },
                .option => {
                    const opt_info_t = (try c.findResolvedType("meta.OptionInfo", node)).?;
                    const elem_t = cy.Value.initPtr(type_.sym().instance.?.params[0].asPtr(*cy.Type));
                    const opt_info = try c.heap.newInstance(opt_info_t, &.{
                        field_init("child", elem_t),
                    });
                    return c.heap.newChoice(info_t, "option", opt_info);
                },
                .result => {
                    const res_info_t = (try c.findResolvedType("meta.ResultInfo", node)).?;
                    const elem_t = cy.Value.initPtr(type_.sym().instance.?.params[0].asPtr(*cy.Type));
                    const opt_info = try c.heap.newInstance(res_info_t, &.{
                        field_init("child", elem_t),
                    });
                    return c.heap.newChoice(info_t, "result", opt_info);
                },
                .choice => {
                    const choice_t = type_.cast(.choice);
                    const choice_info_t = (try c.findResolvedType("meta.ChoiceInfo", node)).?;
                    const choice_case_t = (try c.findResolvedType("meta.ChoiceCase", node)).?;
                    const buffer_t = (try c.findResolvedType("EvalBuffer[meta.ChoiceCase]", node)).?;

                    const cases = choice_t.cases();
                    const buffer = try c.heap.new_eval_buffer_undef(buffer_t, cases.len);
                    for (cases, 0..) |case, i| {
                        const case_v = try c.heap.newInstance(choice_case_t, &.{
                            field_init("name", try c.heap.init_eval_str(case.name())),
                            field_init("type", cy.Value.initPtr(case.payload_t)),
                        });
                        defer c.heap.release(case_v);
                        try buffer.asHeapObject().eval_buffer.init_elem(c.heap, choice_case_t, i, case_v.asHeapObject().object.getBytePtr());
                    }
                    const name = type_.name();

                    const str_t = (try c.findResolvedType("?EvalStr", node)).?.cast(.option);
                    const namev = try c.heap.newSome(str_t, try c.heap.init_eval_str(name));
                    const choice_info = try c.heap.newInstance(choice_info_t, &.{
                        field_init("name", namev),
                        field_init("cases", buffer),
                    });
                    return c.heap.newChoice(info_t, "choice", choice_info);
                },
                .enum_t => {
                    const enum_t = type_.cast(.enum_t);
                    const enum_info_t = (try c.findResolvedType("meta.EnumInfo", node)).?;
                    const enum_case_t = (try c.findResolvedType("meta.EnumCase", node)).?;
                    const buffer_t = (try c.findResolvedType("EvalBuffer[meta.EnumCase]", node)).?;

                    const cases = enum_t.cases();
                    const buffer = try c.heap.new_eval_buffer_undef(buffer_t, cases.len);
                    for (cases, 0..) |case, i| {
                        const case_v = try c.heap.newInstance(enum_case_t, &.{
                            field_init("name", try c.heap.init_eval_str(case.head.name())),
                        });
                        defer c.heap.release(case_v);
                        try buffer.asHeapObject().eval_buffer.init_elem(c.heap, enum_case_t, i, case_v.asHeapObject().object.getBytePtr());
                    }
                    const name = type_.name();
                    const str_t = (try c.findResolvedType("?EvalStr", node)).?.cast(.option);
                    const namev = try c.heap.newSome(str_t, try c.heap.init_eval_str(name));
                    const enum_info = try c.heap.newInstance(enum_info_t, &.{
                        field_init("name", namev),
                        field_init("cases", buffer),
                    });
                    return c.heap.newChoice(info_t, "enum", enum_info);
                },
                .c_union => {
                    const c_union = type_.cast(.c_union);
                    const case_t = (try c.findResolvedType("meta.CUnionCase", node)).?;
                    const buffer_t = (try c.findResolvedType("EvalBuffer[meta.CUnionCase]", node)).?;
                    const cases = c_union.cases();
                    const buffer = try c.heap.new_eval_buffer_undef(buffer_t, cases.len);
                    for (cases, 0..) |case, i| {
                        const case_v = try c.heap.newInstance(case_t, &.{
                            field_init("name", try c.heap.init_eval_str(case.name())),
                            field_init("type", cy.Value.initPtr(case.payload_t)),
                        });
                        defer c.heap.release(case_v);
                        try buffer.asHeapObject().eval_buffer.init_elem(c.heap, case_t, i, case_v.asHeapObject().object.getBytePtr());
                    }
                    const name = type_.name();

                    const str_t = (try c.findResolvedType("?EvalStr", node)).?.cast(.option);
                    const namev = try c.heap.newSome(str_t, try c.heap.init_eval_str(name));
                    const cunion_info_t = (try c.findResolvedType("meta.CUnionInfo", node)).?;
                    const info = try c.heap.newInstance(cunion_info_t, &.{
                        field_init("name", namev),
                        field_init("cases", buffer),
                    });
                    return c.heap.newChoice(info_t, "cunion", info);
                },
                .struct_t => {
                    const struct_t = type_.cast(.struct_t);
                    const field_t = (try c.findResolvedType("meta.StructField", node)).?;
                    const buffer_t = (try c.findResolvedType("EvalBuffer[meta.StructField]", node)).?;
                    const fields = struct_t.fields();
                    const buffer = try c.heap.new_eval_buffer_undef(buffer_t, fields.len);
                    for (fields, 0..) |field, i| {
                        const f = try c.heap.newInstance(field_t, &.{
                            field_init("name", try c.heap.init_eval_str(field.sym.head.name())),
                            field_init("type", cy.Value.initPtr(field.type)),
                            field_init("offset", cy.Value.initInt(@intCast(field.offset))),
                            field_init("state_offset", cy.Value.initInt(@intCast(field.state_offset))),
                            field_init("private", cy.Value.initBool(field.sym.head.getMetadata().private)),
                        });
                        defer c.heap.release(f);
                        try buffer.asHeapObject().eval_buffer.init_elem(c.heap, field_t, i, f.asHeapObject().object.getBytePtr());
                    }
                    const name = type_.name();
                    const str_t = (try c.findResolvedType("?EvalStr", node)).?.cast(.option);
                    const namev = try c.heap.newSome(str_t, try c.heap.init_eval_str(name));
                    if (struct_t.cstruct) {
                        const struct_info_t = (try c.findResolvedType("meta.CStructInfo", node)).?;
                        const struct_info = try c.heap.newInstance(struct_info_t, &.{
                            field_init("name", namev),
                            field_init("fields", buffer),
                        });
                        return c.heap.newChoice(info_t, "cstruct", struct_info);
                    } else {
                        const struct_info_t = (try c.findResolvedType("meta.StructInfo", node)).?;
                        const struct_info = try c.heap.newInstance(struct_info_t, &.{
                            field_init("name", namev),
                            field_init("fields", buffer),
                        });
                        return c.heap.newChoice(info_t, "struct", struct_info);
                    }
                },
                .func_ptr => {
                    const func_info = try newFuncInfo(c, 0, type_.cast(.func_ptr).sig, node);
                    return c.heap.newChoice(info_t, "func", func_info);
                },
                .func => {
                    const func_info = try newFuncInfo(c, 1, type_.cast(.func).sig, node);
                    return c.heap.newChoice(info_t, "func", func_info);
                },
                .func_sym => {
                    const func_info = try newFuncInfo(c, 2, type_.cast(.func_sym).sig, node);
                    return c.heap.newChoice(info_t, "func", func_info);
                },
                else => {
                    // A compile error, not a panic: a script must not end the host (F-112).
                    return c.reportErrorFmt("`type.info` does not support the type `{}`.", &.{v(type_.name())}, node);
                }
            }
        },
    }
}

pub fn type_field(c: *cy.Chunk, ctx: *cy.ConstEvalContext) !cy.TypeValue {
    const type_ = ctx.args[0].asPtr(*cy.Type);
    const name = ctx.args[1].asString();
    defer c.heap.release(ctx.args[1]);

    try sema_type.ensure_resolved_type(c, type_, ctx.node);

    if (type_.kind() != .struct_t) {
        return c.reportError("Expected a `struct` type.", ctx.node);
    }
    const sym = type_.sym().getMod().getSym(name) orelse {
        return c.reportErrorFmt("No such field `{}`.", &.{v(name)}, ctx.node);
    };
    if (sym.type != .field) {
        return c.reportError("Expected a field.", ctx.node);
    }
    const field = sym.cast(.field);
    const field_t = (try c.findResolvedType("meta.StructField", ctx.node)).?;
    const struct_field = type_.cast(.struct_t).fields()[field.idx];
    const val = try c.heap.newInstance(field_t, &.{
        field_init("name", try c.heap.init_eval_str(name)),
        field_init("type", cy.Value.initPtr(struct_field.type)),
        field_init("offset", cy.Value.initInt(@intCast(struct_field.offset))),
        field_init("state_offset", cy.Value.initInt(@intCast(struct_field.state_offset))),
        field_init("private", cy.Value.initBool(field.head.getMetadata().private)),
    });
    return cy.TypeValue.init(field_t, val);
}

pub fn type_info(c: *cy.Chunk, ctx: *cy.ConstEvalContext) !cy.TypeValue {
    const type_ = ctx.args[0].asPtr(*cy.Type);
    const val = try type_info2(c, type_, ctx.node);
    return cy.TypeValue.init(ctx.func.sig.ret, val);
}

fn newFuncInfo(c: *cy.Chunk, kind: u8, sig: *cy.FuncSig, node: *ast.Node) !cy.Value {
    const func_info_t = (try c.findResolvedType("meta.FuncInfo", node)).?;
    const param_t = (try c.findResolvedType("meta.FuncParam", node)).?;
    const buffer_t = (try c.findResolvedType("EvalBuffer[meta.FuncParam]", node)).?;
    const params = sig.params();

    const buffer = try c.heap.new_eval_buffer_undef(buffer_t, params.len);
    for (params, 0..) |param, i| {
        const p = try c.heap.newInstance(param_t, &.{
            field_init("type", cy.Value.initPtr(param.get_type())),
        });
        defer c.heap.release(p);
        try buffer.asHeapObject().eval_buffer.init_elem(c.heap, param_t, i, p.asHeapObject().object.getBytePtr());
    }

    return c.heap.newInstance(func_info_t, &.{
        field_init("kind", cy.Value.initInt(kind)),
        field_init("ret", cy.Value.initPtr(sig.ret)),
        field_init("params", buffer),
    });
}

fn type_implements(c: *cy.Chunk, ctx: *cy.ConstEvalContext) !cy.TypeValue {
    const type_ = ctx.args[0].asPtr(*cy.Type);
    const trait_t = ctx.args[1].asPtr(*cy.Type);
    if (trait_t.kind() != .generic_trait) {
        return c.reportError("Expected a trait type.", ctx.node);
    }
    const implements = try sema_type.implements(c, type_, trait_t.cast(.generic_trait), ctx.node);
    return cy.TypeValue.init(c.sema.bool_t, cy.Value.initBool(implements));
}

fn type_is_const(c: *cy.Chunk, ctx: *cy.ConstEvalContext) !cy.TypeValue {
    const type_ = ctx.args[0].asPtr(*cy.Type);
    try sema_type.ensure_resolved_type(c, type_, ctx.node);
    return cy.TypeValue.init(c.sema.bool_t, cy.Value.initBool(type_.isConstEligible()));
}

fn type_is_copyable(c: *cy.Chunk, ctx: *cy.ConstEvalContext) !cy.TypeValue {
    const type_ = ctx.args[0].asPtr(*cy.Type);
    try sema_type.ensure_resolved_type(c, type_, ctx.node);
    return cy.TypeValue.init(c.sema.bool_t, cy.Value.initBool(type_.is_copyable()));
}

fn type_is_instance_of(c: *cy.Chunk, ctx: *cy.ConstEvalContext) !cy.TypeValue {
    const type_ = ctx.args[0].asPtr(*cy.Type);
    const template_n = ctx.args[1].asPtr(*ast.Node);
    const sym = try cy.cte.evalSym(c, template_n);
    if (sym.type != .template) {
        return c.reportError("Expected a template.", template_n);
    }
    const template = sym.cast(.template);
    const is_instance = type_.isInstanceOf(template);
    return cy.TypeValue.init(c.sema.bool_t, cy.Value.initBool(is_instance));
}

fn trace_retains(t: *cy.Thread) callconv(.c) C.Ret {
    const ret = t.ret(i64);

    if (!cy.Trace) return t.ret_panic("This needs a build with `TRACE`.");

    ret.* = t.heap.c.numRetains;
    return C.RetOk;
}

fn trace_releases(t: *cy.Thread) callconv(.c) C.Ret {
    const ret = t.ret(i64);

    if (!cy.Trace) return t.ret_panic("This needs a build with `TRACE`.");

    ret.* = t.heap.c.numReleases;
    return C.RetOk;
}