const std = @import("std");
const builtin = @import("builtin");
const build_options = @import("build_options");
const stdx = @import("stdx");
const fatal = cy.fatal;
const cy = @import("../cyber.zig");
const C = @import("../capi.zig");
const Value = cy.Value;
const TypeValue = cy.TypeValue;
const bindings = @import("bindings.zig");
const cy_mod = @import("cy.zig");
const Symbol = bindings.Symbol;
const fmt = @import("../fmt.zig");
const v = fmt.v;
const ast = cy.ast;
const ir = cy.ir;
const cte = cy.cte;
const bt = cy.types.BuiltinTypes;
const sema = cy.sema;
const sema_access = cy.sema_access;
const sema_call = cy.sema_call;
const sema_expr = cy.sema_expr;
const sema_init = cy.sema_init;
const sema_lit = cy.sema_lit;
const sema_move = cy.sema_move;
const sema_resolve = cy.sema_resolve;
const sema_type = cy.sema_type;
const vmc = cy.vmc;
const string = @import("string.zig");

const logger = cy.log.scoped(.core);

const Src = @embedFile("core.cy");

pub const BuiltinsData = struct {
    OptionString: *cy.types.Option,
    PtrVoid: *cy.Type,
    PtrSpanByte: *cy.Type,
};

const types = [_]struct{[]const u8, C.BindType}{
    .{"void",           C.TYPE_CREATE(createVoidType)},
    .{"never",          C.TYPE_CREATE(createNeverType)},
    .{"bool",           C.TYPE_CREATE(createBoolType)},
    .{"symbol",         C.TYPE_CREATE(createSymbolType)},
    .{"error",          C.TYPE_CREATE(createErrorType)},
    .{"EvalBuffer",     C.TYPE_CREATE(create_eval_buffer_type)},
    .{"EvalInt",        C.TYPE_CREATE(create_eval_int_type)},
    .{"EvalStr",        C.TYPE_CREATE(create_eval_str_type)},
    .{"Raw",            C.TYPE_CREATE(createRawType)},
    .{"Int",            C.TYPE_CREATE(createIntType)},
    .{"Float",          C.TYPE_CREATE(createFloatType)},
    // .{"placeholder1",   CS.TYPE_RESERVE_HOBJ(bt.Placeholder1, &vm.sema.placeholder1_t)},
    .{"Object",         C.TYPE_RESERVE_DECL(bt.Object)},
    .{"Table",          C.TYPE_RESERVE_DECL(bt.Table)},
    // .{"Table",          CS.TYPE_RESERVE_DECL(bt.Table, &vm.sema.table_t)},
    .{"StrBuffer",      C.TYPE_RESERVE_DECL(bt.StrBuffer)},
    .{"Str",            C.TYPE_RESERVE_DECL(bt.MutStr)},
    .{"str",            C.TYPE_RESERVE_DECL(bt.Str)},
    .{"Range",          C.TYPE_RESERVE_DECL(bt.Range)},
    .{"TccState",       C.TYPE_RESERVE_DECL(bt.TccState)},
    .{"NoCopy",         C.TYPE_RESERVE_DECL(bt.NoCopy)},
    .{"PartialVector",  C.TYPE_CREATE(createPartialVectorType)},
    .{"Vector",         C.TYPE_CREATE(createVectorType)},
    .{"GenericVector",  C.TYPE_CREATE(createGenericVectorType)},
    .{"Ptr",            C.TYPE_CREATE(createPtrType)},
    .{"Ref",            C.TYPE_CREATE(createRefType)},
    .{"Borrow",         C.TYPE_CREATE(createBorrowType)},
    .{"ExBorrow",       C.TYPE_CREATE(createExBorrowType)},
    .{"Dyn",            C.TYPE_CREATE(create_dyn_type)},
    .{"Thread",         C.TYPE_CREATE(create_thread_type)},
    .{"FuncSig",        C.TYPE_CREATE(createFuncSigType)},
    .{"funcptr_t",      C.TYPE_CREATE(createFuncPtrType)},
    .{"Func",           C.TYPE_CREATE(createFuncType)},
    .{"OpaqueFunc",     C.TYPE_CREATE(createOpaqueFuncType)},
    .{"funcsym_t",      C.TYPE_CREATE(createFuncSymType)},
    .{"Option",         C.TYPE_CREATE(createOptionType)},
    .{"Result",         C.TYPE_CREATE(createResultType)},
    .{"Any",            C.TYPE_CREATE(create_any_type)},
    .{"dependent",      C.TYPE_CREATE(createDependentType)},
    .{"Infer",          C.TYPE_CREATE(createInferType)},
};

const funcs = [_]struct{[]const u8, C.BindFunc}{
    // Utils.
    .{"alloc_",         zErrFunc(alloc)},
    .{"@alloc_in",      zErrFunc(alloc_in)},
    .{"@new_box_in",    zErrFunc(new_box_in)},
    .{"@retain_in",     zErrFunc(retain_in)},
    .{"@send_enter",    zErrFunc(send_enter)},
    .{"@send_exit",     zErrFunc(send_exit)},
    .{"@send_check",    zErrFunc(send_check)},
    .{"@send_verify_begin", zErrFunc(send_verify_begin)},
    .{"@send_result_from", zErrFunc(send_result_from)},
    .{"@send_result_compare", zErrFunc(send_result_compare)},
    .{"@send_verify_result_end", zErrFunc(send_verify_result_end)},
    .{"@send_mark",     zErrFunc(send_mark)},
    .{"@send_mark_buf", zErrFunc(send_mark_buf)},
    .{"@send_verify_end", zErrFunc(send_verify_end)},
    .{"@send_depth",    zErrFunc(send_depth)},
    .{"@send_memo_get", zErrFunc(send_memo_get)},
    .{"@send_memo_put", zErrFunc(send_memo_put)},
    .{"eprints_",       cFunc(eprints)},
    .{"free",           zErrFunc(free)},
    .{"panic",          zErrFunc(panic)},
    .{"abort",          zErrFunc(abort)},
    .{"prints_",        cFunc(prints)}, 
    .{"log_",           cFunc(log)},
    .{"memory",         zErrFunc(memory)},
    .{"dur_format_",    zErrFunc(durFormat)},

    .{"@bitTrunc",      zErrBuiltinFunc(bitTrunc, bitTrunc_eval)},
    .{"@sext",          zErrBuiltinFunc(sext, null)},
    .{"@zext",          zErrBuiltinFunc(zext, null)},
    .{"@floatToInt",    zErrBuiltinFunc(floatToInt, floatToInt_eval)},
    .{"@intToFloat",    zErrBuiltinFunc(intToFloat, intToFloat_eval)},
    .{"@consume",       zErrBuiltinFunc(consume, null)},
    .{"@cmp",           zErrBuiltinFunc(cmp, null)},
    .{"@copyStruct",    zErrBuiltinFunc(copyStruct, null)},
    .{"@freeObject",    cFunc(freeObject)},
    .{"@freePinnedClosure", cFunc(freePinnedClosure)},
    .{"@getDeinitObject", zErrFunc(getDeinitObject)},
    .{"@getSendObject", zErrFunc(getSendObject)},
    .{"@new_func_in",   zErrFunc(new_func_in)},
    .{"@getTypeDtor",   zErrFunc(getTypeDtor)},
    .{"@new_buffer_undef", zErrFunc(new_buffer_undef)},
    .{"@new_buffer_undef2", zErrFunc(new_buffer_undef2)},
    .{"@releaseOnly",   zErrFunc(releaseOnly)},
    .{"@retain",        zErrFunc(retain)},
    .{"@refCount",      zErrFunc(refCount)},
    .{"@isUniqueRef",   zErrFunc(isUniqueRef)},
    .{"@borrow_push",   zErrFunc(borrow_push)},
    .{"@borrow_pop",    zErrFunc(borrow_pop)},
    .{"@no_suspend",    zErrFunc(no_suspend)},
    .{"@borrow_next",   zErrFunc(borrow_next)},
    .{"@borrow_group",  zErrFunc(borrow_group)},
    .{"@borrow_dup",    zErrFunc(borrow_dup)},
    .{"@borrow_own",    zErrFunc(borrow_own)},
    .{"@dyn_size",      zErrFunc(dyn_size)},
    .{"@borrow_check",  zErrFunc(borrow_check)},
    .{"@borrow_check_reorder", zErrFunc(borrow_check_reorder)},
    .{"@borrow_overlap", zErrFunc(borrow_overlap)},
    .{"@global_end",    zErrFunc(global_end)},
    .{"@unsafeCast",    zErrBuiltinFunc(unsafeCast, null)},
    .{"@scope_ptr_to_borrow", zErrBuiltinFunc(scope_ptr_to_borrow, scope_ptr_to_borrow_eval)},
    .{"@scope_ptr_to_ex_borrow", zErrBuiltinFunc(scope_ptr_to_ex_borrow, scope_ptr_to_ex_borrow_eval)},
    .{"@bitCast",       zErrBuiltinFunc(bitCast, bitCast_eval)},
    .{"@nop",           zErrConstEvalFunc(nop)},
    .{"@breakpoint",    zErrBuiltinFunc(breakpoint, null)},
    .{"@memcpy",        zErrFunc(memcpy)},
    .{"@memset",        zErrFunc(memset)},
    .{"@memmove",       zErrFunc(memmove)},
    .{"@notifyFutureComplete", zErrFunc(notifyFutureComplete)},
    .{"@await_any", zErrFunc(await_any)},
    .{"@await_",        zErrBuiltinFunc(await_, null)},
    .{"@trackMainLocal", zErrFunc(trackMainLocal)},
    .{"@untrackMainLocal", zErrFunc(untrackMainLocal)},
    .{"@mainResult",     zErrFunc(mainResult)},
    .{"@compute_int_max", zErrConstEvalFunc(compute_int_max)},
    .{"@compute_int_min", zErrConstEvalFunc(compute_int_min)},
    .{"@ptr_init",      zErrBuiltinFunc(ptr_init, null)},
    .{"@ref_addr",      zErrFunc(ref_addr)},
    .{"@new_thread",    zErrFunc(new_thread)},
    .{"@start_thread",  zErrFunc(start_thread)},
    .{"@start_scope_thread", zErrFunc(start_thread)},
    .{"@new_shared_state", zErrFunc(new_shared_state)},
    .{"@cur_thread",    zErrFunc(cur_thread)},
    .{"@thread_result", zErrFunc(thread_result)},
    .{"@thread_result_done", zErrFunc(thread_result_done)},
    .{"@thread_result_try_done", zErrFunc(thread_result_try_done)},
    .{"@thread_state", zErrFunc(thread_state)},
    .{"@await_waits_cancel", zErrFunc(await_waits_cancel)},
    .{"@thread_panic_msg", zErrFunc(thread_panic_msg)},
    .{"@thread_panic_trace", zErrFunc(thread_panic_trace)},
    .{"@future_drop",   zErrFunc(future_drop)},
    .{"@timer_forget",  zErrFunc(timer_forget)},
    .{"@fd_wait",       zErrFunc(fd_wait)},
    .{"@fd_wake",       zErrFunc(fd_wake)},
    .{"@in_fiber",      zErrFunc(in_fiber)},
    .{"@offload_blocking", zErrFunc(offload_blocking)},
    .{"@mono_ns",       zErrFunc(mono_ns)},
    .{"@timer_add",     zErrFunc(timer_add)},
    .{"@call",          zErrBuiltinFunc(call, null)},

    .{"EvalBuffer[].@index_addr", zErrConstEvalFunc(EvalBuffer_index_addr)},
    .{"EvalBuffer[].len", zErrConstEvalFunc(EvalBuffer_len)},

    .{"EvalStr.@init", zErrConstEvalFunc(EvalStr_init)},
    .{"EvalStr.+", zErrConstEvalFunc(EvalStr_concat)},
    .{"EvalStr.len", zErrConstEvalFunc(EvalStr_len)},
    .{"EvalStr.@index", zErrConstEvalFunc(EvalStr_index)},

    // symbol
    .{"symbol.name",    zErrFunc(symbol_name)},

    // error

    // Raw
    .{"raw_fmt",      zErrFunc(raw_fmt)},

    // Int
    .{"Int[].@init",  zDeclFunc(Int_init)},
    .{"@asr",    zErrBuiltinFunc(bindings.asr, null)},

    .{"int_fmt",      zErrFunc2(int_fmt, int_fmt_eval)},
    .{"int_fmt_config", zErrFunc(int_fmt_config)},


    .{"@fabs",  zErrBuiltinFunc(bindings.fabs, null)},
    .{"atof",         zErrFunc(atof)},
    .{"atof32",       zErrFunc(atof32)},
    .{"is_float_str", zErrFunc(is_float_str)},
    .{"float_pow",    cFunc(bindings.float_pow)},
    .{"float_pow32",  cFunc(bindings.float_pow32)},
    .{"f32_to_f64",   cFunc(f32_to_f64)},
    .{"f64_to_f32",   cFunc(f64_to_f32)},
    .{"f64_fmt",      zErrFunc(f64_fmt)},
    .{"f32_fmt",      zErrFunc(f32_fmt)},
    .{"f64_fmt_config", zErrFunc(f64_fmt_config)},
    .{"f32_fmt_config", zErrFunc(f32_fmt_config)},

    // Table

    // str
    .{"str.init_rune",    zErrFunc(str_initRune)},
    .{"str.rune_in",      cFunc(string.runeIn)},
    .{"str.initRunes",    zErrFunc(string.initRunes)},
    .{"str.rune_case",    cFunc(string.runeCase)},
    .{"str.initPtrSpan", zErrFunc(string.initPtrSpan)},
    .{"str.isUtf8",      cFunc(string.isUtf8)},
    .{"str.+",           zErrFunc(string.concat)},
    .{"str.concat",      zErrFunc(string.concat)},
    .{"str.interpolate", zErrFunc(string.interpolate)},
    .{"str.count",       cFunc(string.count)},
    .{"str.ends_with",   cFunc(string.ends_with)},
    .{"str.index",       zErrFunc(string.index)},
    .{"str.index_byte",  zErrFunc(str_index_byte)},
    .{"str.index_rune",  zErrFunc(string.index_rune)},
    .{"str.index_newline", zErrFunc(string.index_newline)},
    .{"str.index_any_byte", zErrFunc(str_index_any_byte)},
    .{"str.index_any_rune", zErrFunc(string.index_any_rune)},
    .{"str.fmt_bytes",    zErrFunc(str_fmt_bytes)},
    .{"Wyhash.hash",     zErrFunc(Wyhash_hash)},
    .{"Wyhash.rounds",   zErrFunc(Wyhash_rounds)},
    .{"str.rune_at",     zErrFunc(string.rune_at)},
    .{"str.@index",      zErrFunc(str_byteAt)},
    .{"str_parse_dec",   cFunc(str_parse_dec)},
    .{"str_find",        cFunc(string.find)},
    .{"str_join",        zErrFunc(string.join)},
    .{"str_find_byte",   cFunc(string.findByte)},
    .{"str.insert",      zErrFunc(string.insertFn)},
    .{"str.insert_byte", zErrFunc(string.insertByte)},
    .{"str.is_ascii",     cFunc(string.isAscii)},
    .{"str.len",         cFunc(string.lenFn)},
    .{"str.less",        cFunc(string.less)},
    .{"str_order",       cFunc(string.order)},
    .{"str.lower",       zErrFunc(string.lower)},
    .{"str.replace",     zErrFunc(string.stringReplace)},
    .{"str.repeat",      zErrFunc(string.repeat)},
    .{"str.seek_pos",    zErrFunc(string.seek_pos)},
    .{"str.rune_str_at",   zErrFunc(string.runeStrAt)},
    .{"str.@slice",      cFunc(string.sliceFn)},
    .{"str.@slice2",     cFunc(string.slice2)},
    .{"str.starts_with", cFunc(string.starts_with)},
    .{"str.upper",       zErrFunc(string.upper)},

    .{"Object.type",     zErrFunc(Object_type)},

    // Vector
    // func("Vector.+",      arrayConcat),
    // func("Vector.concat", arrayConcat),
    // func("Vector.insert", zErrFunc(arrayInsert)),
    .{"Vector[].ct_repeat", zErrConstEvalFunc(Vector_ct_repeat)},

    .{"@result_unwrap",      zErrBuiltinFunc(result_unwrap, null)},
    .{"@result_unwrap_error", zErrBuiltinFunc(result_unwrap_error, null)},

    // Ptr
    .{"Ptr[].+",          zDeclFunc(Ptr_add_eval)},

    .{"Func.@size",       cFunc(Func_size)},
    .{"OpaqueFunc.@size", cFunc(Func_size)},

    // FuncSig
    .{"FuncSig.num_params", zErrConstEvalFunc(FuncSig_num_params)},
    .{"FuncSig.param_at", zErrConstEvalFunc(FuncSig_param_at)},
    .{"FuncSig.ret",      zErrConstEvalFunc(FuncSig_ret)},

    // Generator
    .{"Generator[].deinit", zErrFunc(Generator_deinit)},
    .{"Generator[].@size",  cFunc(Generator_size)},
    .{"Generator[].status", cFunc(Generator_status)},
    .{"@gen_next",   zErrBuiltinFunc(gen_next, null)},
    .{"@gen_end",    zErrBuiltinFunc(gen_end, null)},

    // Fiber
    .{"@start_fiber",   zErrFunc(start_fiber)},
    .{"@start_scope_fiber", zErrFunc(start_fiber)},
    .{"@fiber_deinit",  zErrFunc(fiber_deinit)},
    .{"@fiber_status",  cFunc(fiber_status)},
    .{"@fiber_cancel",  cFunc(fiber_cancel)},
    .{"@fiber_cancelled", cFunc(fiber_cancelled)},
    .{"@fiber_waiting", cFunc(fiber_waiting)},
    .{"@fiber_unwind",  cFunc(fiber_unwind)},
    .{"@fibers_wait",   zErrFunc(fibers_wait)},
    .{"@fiber_resume",  zErrBuiltinFunc(fiber_resume, null)},

    // Scope
    .{"@scope_queue_new",  zErrFunc(scope_queue_new)},
    .{"@scope_queue_free", cFunc(scope_queue_free)},
    .{"@scope_add",        cFunc(scope_add)},
    .{"@scope_pop",        cFunc(scope_pop)},
    .{"@scope_park",       cFunc(scope_park)},
    .{"@scope_wait",       zErrFunc(scope_wait)},
    .{"@scope_wake_all",   cFunc(scope_wake_all)},
    .{"@scope_set_deadline", zErrFunc(scope_set_deadline)},
    .{"@scope_deadline_due", cFunc(scope_deadline_due)},
    .{"@scope_count",      cFunc(scope_count)},
    .{"@scope_add_thread", zErrFunc(scope_add_thread)},
    .{"@scope_thread_count", cFunc(scope_thread_count)},
    .{"@scope_threads_poll", zErrFunc(scope_threads_poll)},
    .{"@scope_thread_err", cFunc(scope_thread_err)},
    .{"@thread_set_err",   cFunc(thread_set_err)},
    .{"@scope_cancel_threads", cFunc(scope_cancel_threads)},
    .{"@scope_link_cancel", cFunc(scope_link_cancel)},
    .{"@scope_queue_stops", cFunc(scope_queue_stops)},
    .{"@thread_cancelled", cFunc(thread_cancelled)},
    .{"@scope_first",      cFunc(scope_first)},
    .{"@scope_next",       cFunc(scope_next)},
};

comptime {
    @export(&bind, .{ .name = "cl_mod_bind_core", .linkage = .strong });
}

/// Marks the chunk of a module as builtin (`Chunk.is_builtin`). Called by the bind function of each builtin module,
/// so it holds for the default loader and for a host that loads the source from somewhere else.
pub fn markBuiltinModule(mod: *C.Sym) void {
    const sym: *cy.Sym = @ptrCast(@alignCast(mod));
    sym.cast(.chunk).chunk.is_builtin = true;
    sym.cast(.chunk).chunk.lazy_bodies = true;
}

pub fn bind(_: *C.VM, mod: *C.Sym) callconv(.c) C.Bytes {
    markBuiltinModule(mod);
    for (funcs) |e| {
        C.mod_add_func(mod, e.@"0", e.@"1");
    }

    for (types) |e| {
        C.mod_add_type(mod, e.@"0", e.@"1");
    }

    C.mod_on_load(mod, onLoad);

    return C.to_bytes(Src);
}

fn onLoad(vm: ?*C.VM, mod: ?*C.Sym) callconv(.c) void {
    const vm_: *cy.VM = @ptrCast(@alignCast(vm));
    onLoadZ(vm_, @ptrCast(@alignCast(mod))) catch |err| {
        vm_.compiler.host_error = err;
    };
}

fn onLoadZ(vm: *cy.VM, mod: *cy.Sym) !void {
    logger.tracev("builtins: on load", .{});
    const chunk_sym = mod.cast(.chunk);
    const b = bindings.ModuleBuilder.init(vm.compiler, @ptrCast(chunk_sym));
    _ = b;

    const data = vm.getData(*BuiltinsData, "builtins");

    const option_tmpl = chunk_sym.getMod().getSym("Option").?.cast(.template);

    const assert = std.debug.assert;
    _ = assert;

    const string_t = cy.Value.initType(vm.sema.str_t);
    data.OptionString = (try vm.expandTypeTemplate(option_tmpl, &.{vm.sema.type_t}, &.{string_t})).cast(.option);

    const ptr_tmpl = chunk_sym.getMod().getSym("Ptr").?.cast(.template);

    const void_t = cy.Value.initType(vm.sema.void_t);
    data.PtrVoid = (try vm.expandTypeTemplate(ptr_tmpl, &.{vm.sema.type_t}, &.{void_t}));

    // Verify all core types have been initialized.
    if (cy.Trace) {
        if (vm.sema.types.items[0].kind() != .null) {
            cy.panicFmt("Expected null type.", .{});
        }
        for (1..cy.types.BuiltinEnd) |i| {
            const type_e = vm.sema.types.items[i];
            if (type_e.kind() == .null) {
                cy.panicFmt("Type {} is uninited.", .{i});
            }
        }
    }
}

pub fn zErrConstEvalFunc(comptime f: fn(*cy.Chunk, *cy.ConstEvalContext) anyerror!TypeValue) C.BindFunc {
    return C.BindFunc{
        .kind = C.BindFuncConstEval,
        .ptr = @ptrCast(@constCast(zErrConstEvalFunc2(f))),
        .ptr2 = null,
    };
}

pub fn zErrConstEvalFunc2(comptime f: fn(*cy.Chunk, *cy.ConstEvalContext) anyerror!cy.TypeValue) cy.ZConstEvalFn {
    const S = struct {
        pub fn genFunc(c: *cy.Chunk, ctx: *cy.ConstEvalContext) callconv(.c) cy.TypeValue {
            return @call(.always_inline, f, .{c, ctx}) catch |err| {
                if (cy.compiler.dumpCompileErrorStackTrace and !C.silent()) {
                    std.debug.dumpErrorReturnTrace(@errorReturnTrace().?);
                }
                if (err == error.OutOfMemory and c.heap.eval_limit_hit != .none) {
                    const e = cte.reportEvalMemory(c, err, ctx.node);
                    if (e != error.CompileError) c.compiler.host_error = e;
                } else if (err != error.CompileError) {
                    _ = c.addReportFmt("error.{}", &.{v(err)}, ctx.node) catch |e| {
                        c.compiler.host_error = e;
                    };
                }
                return cy.TypeValue{ .type = &cy.types.NullType, .value = Value.Void };
            };
        }
    };
    return @ptrCast(@constCast(&S.genFunc));
}

pub fn zDeclFunc(comptime eval_f: ?fn (*cy.Chunk, *cy.ConstEvalContext) anyerror!cy.TypeValue) C.BindFunc {
    var res = C.BindFunc{
        .kind = C.BindFuncDecl,
        .ptr = null,
        .ptr2 = null,
    };
    if (eval_f) |eval_f_| {
        res.ptr2 = @ptrCast(@constCast(zErrConstEvalFunc2(eval_f_)));
    }
    return res;
}

pub fn zErrBuiltinFunc(comptime f: fn(*cy.Chunk, *cy.BuiltinContext, *sema.ExprResult) anyerror!void, comptime f2: ?fn(*cy.Chunk, *cy.BuiltinContext) anyerror!TypeValue) C.BindFunc {
    var res = C.BindFunc{
        .kind = C.BindFuncBuiltin,
        .ptr = @ptrCast(zErrBuiltinFunc2(f)),
        .ptr2 = null,
    };
    if (f2) |const_eval| {
        res.ptr2 = @ptrCast(zErrBuiltinEvalFunc(const_eval));
    }
    return res;
}

pub fn zErrBuiltinFunc2(comptime f: fn(*cy.Chunk, *cy.BuiltinContext, *sema.ExprResult) anyerror!void) cy.ZBuiltinFn {
    const S = struct {
        pub fn genFunc(c: *cy.Chunk, ctx: *cy.BuiltinContext, out: *sema.ExprResult) callconv(.c) bool {
            @call(.always_inline, f, .{c, ctx, out}) catch |err| {
                if (cy.compiler.dumpCompileErrorStackTrace and !C.silent()) {
                    std.debug.dumpErrorReturnTrace(@errorReturnTrace().?);
                    std.debug.print("evalFunc: {}\n", .{err});
                }
                if (err != error.CompileError) {
                    _ = c.addReportFmt("error.{}", &.{v(err)}, ctx.node) catch |e| {
                        c.compiler.host_error = e;
                    };
                }
                return false;
            };
            return true;
        }
    };
    return @ptrCast(@constCast(&S.genFunc));
}

pub fn zErrBuiltinEvalFunc(comptime f: fn(*cy.Chunk, *cy.BuiltinContext) anyerror!cy.TypeValue) cy.ZBuiltinEvalFn {
    const S = struct {
        pub fn genFunc(c: *cy.Chunk, ctx: *cy.BuiltinContext) callconv(.c) cy.TypeValue {
            return @call(.always_inline, f, .{c, ctx}) catch |err| {
                if (cy.compiler.dumpCompileErrorStackTrace and !C.silent()) {
                    std.debug.dumpErrorReturnTrace(@errorReturnTrace().?);
                }
                if (err != error.CompileError) {
                    _ = c.addReportFmt("error.{}", &.{v(err)}, ctx.node) catch |e| {
                        c.compiler.host_error = e;
                    };
                }
                return cy.TypeValue{ .type = &cy.types.NullType, .value = Value.Void };
            };
        }
    };
    return @ptrCast(@constCast(&S.genFunc));
}

pub fn funcDecl() C.BindFunc {
    return .{
        .kind = C.BindFuncDecl,
        .ptr = undefined,
    };
}

pub fn cFunc(f: *const fn(t: *cy.Thread) callconv(.c) C.Ret) C.BindFunc {
    return .{
        .kind = C.BindFuncVm,
        .ptr = @ptrCast(@constCast(f)),
    };
}

pub fn zErrFunc(comptime f: fn (t: *cy.Thread) anyerror!C.Ret) C.BindFunc {
    const S = struct {
        pub fn genFunc(t: *cy.Thread) callconv(.c) C.Ret {
            return @call(.always_inline, f, .{t}) catch |err| {
                return @call(.never_inline, prepPanicZError, .{t, err, @errorReturnTrace()});
            };
        }
    };
    return .{
        .kind = C.BindFuncVm,
        .ptr = @ptrCast(@constCast(&S.genFunc)),
    };
}

pub fn zErrFunc2(comptime f: fn (t: *cy.Thread) anyerror!C.Ret, comptime eval_f: ?fn (*cy.Chunk, *cy.ConstEvalContext) anyerror!cy.TypeValue) C.BindFunc {
    const S = struct {
        pub fn genFunc(t: *cy.Thread) callconv(.c) C.Ret {
            return @call(.always_inline, f, .{t}) catch |err| {
                return @call(.never_inline, prepPanicZError, .{t, err, @errorReturnTrace()});
            };
        }
    };
    var res = C.BindFunc{
        .kind = C.BindFuncVm,
        .ptr = @ptrCast(@constCast(&S.genFunc)),
    };
    if (eval_f) |eval_f_| {
        res.ptr2 = @ptrCast(@constCast(zErrConstEvalFunc2(eval_f_)));
    }
    return res;
}

pub fn prepPanicZError(t: *cy.Thread, err: anyerror, optTrace: ?*std.lang.StackTrace) C.Ret {
    if (C.verbose()) {
        logger.tracev("{}", .{err});
        if (optTrace) |trace| {
            std.debug.dumpErrorReturnTrace(trace);
        }
    }
    // The same text as the panics of the `.cy` functions for these errors.
    return t.ret_panic(switch (err) {
        error.OutOfBounds => "Out of bounds.",
        error.InvalidArgument => "Invalid argument.",
        else => @errorName(err),
    });
}

fn createFuncSymType(vm: ?*C.VM, c_mod: ?*C.Sym, decl: ?*C.Node) callconv(.c) ?*C.Type {
    _ = decl;
    _ = vm;
    const chunk_sym = cy.Sym.fromC(c_mod).cast(.chunk);
    const c = chunk_sym.chunk;

    var ctx = sema_resolve.getResolveContext(c);
    const instance = ctx.data.sym.instance().?;
    const sig = instance.getParamValue("SIG").?.asPtr(*cy.FuncSig);

    const new_t = c.sema.createType(.func_sym, .{ .sig = sig }) catch |err| return cy.compiler.failCreateType(c, err);
    return @ptrCast(new_t);
}

fn createOpaqueFuncType(vm: ?*C.VM, c_mod: ?*C.Sym, decl: ?*C.Node) callconv(.c) ?*C.Type {
    _ = vm;
    const chunk_sym = cy.Sym.fromC(c_mod).cast(.chunk);
    const c = chunk_sym.chunk;

    var ctx = sema_resolve.getResolveContext(c);
    const instance = ctx.data.sym.instance().?;

    if (instance.getParam("SIG").?.type.id() != bt.Type) {
        return null;
    }
    const node: *ast.Node = @ptrCast(@alignCast(decl));
    const fn_t = sema_type.requireFuncTypeArg(c, instance, node) catch |err| {
        // A reported error is not a failure of the host.
        if (err == error.CompileError) return null;
        return cy.compiler.failCreateType(c, err);
    };
    const sig = fn_t.sig;

    const new_t = c.sema.createType(.func, .{ .sig = sig, .opaque_ = true }) catch |err| return cy.compiler.failCreateType(c, err);
    // It can hold a pinned closure that captures borrows of locals, so it is a borrow container. The flag is set here
    // and not when the type info resolves, because a return type spec is checked before that.
    new_t.info.borrow_only = true;
    return @ptrCast(new_t);
}

fn createFuncType(vm: ?*C.VM, c_mod: ?*C.Sym, decl: ?*C.Node) callconv(.c) ?*C.Type {
    _ = vm;
    const chunk_sym = cy.Sym.fromC(c_mod).cast(.chunk);
    const c = chunk_sym.chunk;

    var ctx = sema_resolve.getResolveContext(c);
    const instance = ctx.data.sym.instance().?;

    if (instance.getParam("SIG").?.type.id() != bt.Type) {
        return null;
    }
    const node: *ast.Node = @ptrCast(@alignCast(decl));
    const fn_t = sema_type.requireFuncTypeArg(c, instance, node) catch |err| {
        // A reported error is not a failure of the host.
        if (err == error.CompileError) return null;
        return cy.compiler.failCreateType(c, err);
    };
    const sig = fn_t.sig;

    const new_t = c.sema.createType(.func, .{ .sig = sig }) catch |err| return cy.compiler.failCreateType(c, err);
    return @ptrCast(new_t);
}

fn createExternFuncPtrType(vm: ?*C.VM, c_mod: ?*C.Sym, decl: ?*C.Node) callconv(.c) ?*C.Type {
    _ = decl;
    _ = vm;
    const chunk_sym = cy.Sym.fromC(c_mod).cast(.chunk);
    const c = chunk_sym.chunk;

    var ctx = sema_resolve.getResolveContext(c);
    const instance = ctx.data.sym.instance().?;
    const sig = instance.getParamValue("SIG").?.asPtr(*cy.FuncSig);

    const new_t = c.sema.createType(.func_ptr, .{ .sig = sig, .extern_ = true }) catch |err| return cy.compiler.failCreateType(c, err);
    return @ptrCast(new_t);
}

fn create_thread_type(vm: ?*C.VM, c_mod: ?*C.Sym, decl: ?*C.Node) callconv(.c) ?*C.Type {
    _ = vm;
    _ = decl;
    const chunk_sym = cy.Sym.fromC(c_mod).cast(.chunk);
    const c = chunk_sym.chunk;
    const new_t = c.sema.createTypeWithId(.pointer, bt.Thread, .{ .ref = false, .child_t = c.sema.void_t }) catch |err| return cy.compiler.failCreateType(c, err);
    return @ptrCast(new_t);
}

fn createFuncSigType(vm: ?*C.VM, c_mod: ?*C.Sym, decl: ?*C.Node) callconv(.c) ?*C.Type {
    _ = vm;
    _ = decl;
    const chunk_sym = cy.Sym.fromC(c_mod).cast(.chunk);
    const c = chunk_sym.chunk;
    const new_t = c.sema.createTypeWithId(.pointer, bt.FuncSig, .{ .ref = false, .child_t = c.sema.void_t }) catch |err| return cy.compiler.failCreateType(c, err);
    return @ptrCast(new_t);
}

fn createFuncPtrType(vm: ?*C.VM, c_mod: ?*C.Sym, decl: ?*C.Node) callconv(.c) ?*C.Type {
    _ = decl;
    _ = vm;
    const chunk_sym = cy.Sym.fromC(c_mod).cast(.chunk);
    const c = chunk_sym.chunk;

    var ctx = sema_resolve.getResolveContext(c);
    const instance = ctx.data.sym.instance().?;
    const sig = instance.getParamValue("SIG").?.asPtr(*cy.FuncSig);

    const new_t = c.sema.createType(.func_ptr, .{ .sig = sig }) catch |err| return cy.compiler.failCreateType(c, err);
    return @ptrCast(new_t);
}

fn create_dyn_type(vm: ?*C.VM, c_mod: ?*C.Sym, decl: ?*C.Node) callconv(.c) ?*C.Type {
    _ = vm;
    const node: *ast.Node = @ptrCast(@alignCast(decl));
    const chunk_sym = cy.Sym.fromC(c_mod).cast(.chunk);
    const c = chunk_sym.chunk;
    var ctx = sema_resolve.getResolveContext(c);
    const instance = ctx.data.sym.instance().?;
    const child_t = instance.getParamValue("T").?.asPtr(*cy.Type);
    if (child_t.kind() != .generic_trait) {
        c.reportError("Expected a generic trait type.", node) catch {};
        return null;
    }

    const new_t = c.sema.createType(.dyn_trait, .{ .generic = child_t.cast(.generic_trait) }) catch |err| return cy.compiler.failCreateType(c, err);
    return @ptrCast(new_t);
}

fn createRefType(vm: ?*C.VM, c_mod: ?*C.Sym, decl: ?*C.Node) callconv(.c) ?*C.Type {
    _ = decl;
    _ = vm;
    const chunk_sym = cy.Sym.fromC(c_mod).cast(.chunk);
    const c = chunk_sym.chunk;
    var ctx = sema_resolve.getResolveContext(c);
    const instance = ctx.data.sym.instance().?;
    const child_t = instance.getParamValue("T").?.asPtr(*cy.Type);
    if (child_t.kind() == .dyn_trait) {
        const new_t = c.sema.createType(.ref_trait, .{ .generic = child_t.cast(.dyn_trait).generic }) catch |err| return cy.compiler.failCreateType(c, err);
        return @ptrCast(new_t);
    }

    const new_t = c.sema.createType(.pointer, .{ .ref = true, .child_t = child_t }) catch |err| return cy.compiler.failCreateType(c, err);
    return @ptrCast(new_t);
}

fn createExBorrowType(vm: ?*C.VM, c_mod: ?*C.Sym, decl: ?*C.Node) callconv(.c) ?*C.Type {
    _ = vm;
    const chunk_sym = cy.Sym.fromC(c_mod).cast(.chunk);
    const c = chunk_sym.chunk;
    var ctx = sema_resolve.getResolveContext(c);
    const instance = ctx.data.sym.instance().?;
    const child_t = instance.getParamValue("T").?.asPtr(*cy.Type);
    if (child_t.kind() == .generic_trait) {
        const node: *ast.Node = @ptrCast(@alignCast(decl));
        const name = c.sema.allocTypeName(child_t) catch |err| return cy.compiler.failCreateType(c, err);
        defer c.alloc.free(name);
        c.reportErrorFmt("The trait `{}` is not the type of a value. It cannot be borrowed with `&&`. Use a borrow `&Dyn[{}]`.", &.{v(name), v(name)}, node) catch {};
        return null;
    }

    const new_t = c.sema.createType(.ex_borrow, .{ .child_t = child_t }) catch |err| return cy.compiler.failCreateType(c, err);
    return @ptrCast(new_t);
}

fn createBorrowType(vm: ?*C.VM, c_mod: ?*C.Sym, decl: ?*C.Node) callconv(.c) ?*C.Type {
    _ = decl;
    _ = vm;
    const chunk_sym = cy.Sym.fromC(c_mod).cast(.chunk);
    const c = chunk_sym.chunk;
    var ctx = sema_resolve.getResolveContext(c);
    const instance = ctx.data.sym.instance().?;
    const child_t = instance.getParamValue("T").?.asPtr(*cy.Type);
    if (child_t.kind() == .dyn_trait) {
        const new_t = c.sema.createType(.borrow_trait, .{ .generic = child_t.cast(.dyn_trait).generic }) catch |err| return cy.compiler.failCreateType(c, err);
        return @ptrCast(new_t);
    }

    const new_t = c.sema.createType(.borrow, .{ .child_t = child_t }) catch |err| return cy.compiler.failCreateType(c, err);
    return @ptrCast(new_t);
}

fn createPtrType(vm: ?*C.VM, c_mod: ?*C.Sym, decl: ?*C.Node) callconv(.c) ?*C.Type {
    _ = decl;
    _ = vm;
    const chunk_sym = cy.Sym.fromC(c_mod).cast(.chunk);
    const c = chunk_sym.chunk;
    var ctx = sema_resolve.getResolveContext(c);
    const instance = ctx.data.sym.instance().?;
    const child_t = instance.getParamValue("T").?.asPtr(*cy.Type);

    const new_t = c.sema.createType(.pointer, .{ .ref = false, .child_t = child_t }) catch |err| return cy.compiler.failCreateType(c, err);
    return @ptrCast(new_t);
}

/// Reports a compile error for a bit size that has no builtin type. This used to abort the host.
fn unsupportedBits(c: *cy.Chunk, instance: *cy.Instance, comptime name: []const u8, comptime expected: []const u8, bits: i64) ?*C.Type {
    const err = c.reportErrorFmt("Unsupported bit size `{}` for `" ++ name ++ "`. Expected " ++ expected ++ ".", &.{v(bits)}, instance.siteIn(c.compiler));
    return cy.compiler.failCreateType(c, err);
}

fn createRawType(vm: ?*C.VM, c_mod: ?*C.Sym, decl: ?*C.Node) callconv(.c) ?*C.Type {
    _ = vm;
    _ = decl;
    const chunk_sym = cy.Sym.fromC(c_mod).cast(.chunk);
    const c = chunk_sym.chunk;

    var ctx = sema_resolve.getResolveContext(c);
    const instance = ctx.data.sym.cast(.type).instance.?;
    const bits = instance.getParamValue("Bits").?.as_eval_int();
    const type_id = switch (bits) {
        64 => bt.R64,
        32 => bt.R32,
        16 => bt.R16,
        8  => bt.R8,
        else => return unsupportedBits(c, instance, "Raw", "8, 16, 32 or 64", bits),
    };
    const new_t = c.sema.createTypeWithId(.raw, type_id, .{ .bits = @intCast(bits), .distinct = false }) catch |err| return cy.compiler.failCreateType(c, err);
    return @ptrCast(new_t);
}

fn createErrorType(vm: ?*C.VM, c_mod: ?*C.Sym, decl: ?*C.Node) callconv(.c) ?*C.Type {
    _ = vm;
    _ = decl;
    const chunk_sym = cy.Sym.fromC(c_mod).cast(.chunk);
    const c = chunk_sym.chunk;
    const new_t = c.sema.createTypeWithId(.raw, bt.Error, .{ .bits = 64, .distinct = true }) catch |err| return cy.compiler.failCreateType(c, err);
    return @ptrCast(new_t);
}

fn createSymbolType(vm: ?*C.VM, c_mod: ?*C.Sym, decl: ?*C.Node) callconv(.c) ?*C.Type {
    _ = vm;
    _ = decl;
    const chunk_sym = cy.Sym.fromC(c_mod).cast(.chunk);
    const c = chunk_sym.chunk;
    const new_t = c.sema.createTypeWithId(.raw, bt.Symbol, .{ .bits = 64, .distinct = true }) catch |err| return cy.compiler.failCreateType(c, err);
    return @ptrCast(new_t);
}

fn createIntType(vm: ?*C.VM, c_mod: ?*C.Sym, decl: ?*C.Node) callconv(.c) ?*C.Type {
    _ = vm;
    _ = decl;
    const chunk_sym = cy.Sym.fromC(c_mod).cast(.chunk);
    const c = chunk_sym.chunk;

    var ctx = sema_resolve.getResolveContext(c);
    const instance = ctx.data.sym.cast(.type).instance.?;
    const bits = instance.getParamValue("Bits").?.as_eval_int();
    const type_id = switch (bits) {
        64 => bt.I64,
        32 => bt.I32,
        16 => bt.I16,
        8  => bt.I8,
        else => return unsupportedBits(c, instance, "Int", "8, 16, 32 or 64", bits),
    };
    const new_t = c.sema.createTypeWithId(.int, type_id, .{ .bits = @intCast(bits) }) catch |err| return cy.compiler.failCreateType(c, err);
    return @ptrCast(new_t);
}

fn create_eval_str_type(vm: ?*C.VM, c_mod: ?*C.Sym, decl: ?*C.Node) callconv(.c) ?*C.Type {
    _ = vm;
    _ = decl;
    const chunk_sym = cy.Sym.fromC(c_mod).cast(.chunk);
    const c = chunk_sym.chunk;

    const new_t = c.sema.createTypeWithId(.eval_ref, bt.EvalStr, .{}) catch |err| return cy.compiler.failCreateType(c, err);
    new_t.info.ct = true;
    return @ptrCast(new_t);
}

fn create_eval_buffer_type(vm: ?*C.VM, c_mod: ?*C.Sym, decl: ?*C.Node) callconv(.c) ?*C.Type {
    _ = vm;
    _ = decl;
    const chunk_sym = cy.Sym.fromC(c_mod).cast(.chunk);
    const c = chunk_sym.chunk;

    const new_t = c.sema.createType(.eval_ref, .{}) catch |err| return cy.compiler.failCreateType(c, err);
    new_t.info.ct = true;
    return @ptrCast(new_t);
}

fn create_eval_int_type(vm: ?*C.VM, c_mod: ?*C.Sym, decl: ?*C.Node) callconv(.c) ?*C.Type {
    _ = vm;
    _ = decl;
    const chunk_sym = cy.Sym.fromC(c_mod).cast(.chunk);
    const c = chunk_sym.chunk;

    const new_t = c.sema.createTypeWithId(.eval_int, bt.EvalInt, .{}) catch |err| return cy.compiler.failCreateType(c, err);
    new_t.info.ct = true;
    return @ptrCast(new_t);
}

fn createFloatType(vm: ?*C.VM, c_mod: ?*C.Sym, decl: ?*C.Node) callconv(.c) ?*C.Type {
    _ = vm;
    _ = decl;
    const chunk_sym = cy.Sym.fromC(c_mod).cast(.chunk);
    const c = chunk_sym.chunk;

    var ctx = sema_resolve.getResolveContext(c);
    const instance = ctx.data.sym.cast(.type).instance.?;
    const bits = instance.getParamValue("Bits").?.as_eval_int();
    const type_id = switch (bits) {
        64 => bt.F64,
        32 => bt.F32,
        else => return unsupportedBits(c, instance, "Float", "32 or 64", bits),
    };
    const new_t = c.sema.createTypeWithId(.float, type_id, .{ .bits = @intCast(bits) }) catch |err| return cy.compiler.failCreateType(c, err);
    return @ptrCast(new_t);
}

fn createNeverType(vm: ?*C.VM, c_mod: ?*C.Sym, decl: ?*C.Node) callconv(.c) ?*C.Type {
    _ = vm;
    _ = decl;
    const chunk_sym = cy.Sym.fromC(c_mod).cast(.chunk);
    const c = chunk_sym.chunk;

    const new_t = c.sema.createTypeWithId(.never, bt.Never, .{}) catch |err| return cy.compiler.failCreateType(c, err);
    c.sema.never_t = new_t;
    return @ptrCast(new_t);
}

fn createVoidType(vm: ?*C.VM, c_mod: ?*C.Sym, decl: ?*C.Node) callconv(.c) ?*C.Type {
    _ = vm;
    _ = decl;
    const chunk_sym = cy.Sym.fromC(c_mod).cast(.chunk);
    const c = chunk_sym.chunk;

    const new_t = c.sema.createTypeWithId(.void, bt.Void, .{}) catch |err| return cy.compiler.failCreateType(c, err);
    c.sema.void_t = new_t;
    return @ptrCast(new_t);
}

fn createBoolType(vm: ?*C.VM, c_mod: ?*C.Sym, decl: ?*C.Node) callconv(.c) ?*C.Type {
    _ = vm;
    _ = decl;
    const chunk_sym = cy.Sym.fromC(c_mod).cast(.chunk);
    const c = chunk_sym.chunk;

    const new_t = c.sema.createTypeWithId(.bool, bt.Bool, .{}) catch |err| return cy.compiler.failCreateType(c, err);
    c.sema.bool_t = new_t;
    return @ptrCast(new_t);
}

fn createInferType(vm: ?*C.VM, c_mod: ?*C.Sym, decl: ?*C.Node) callconv(.c) ?*C.Type {
    _ = vm;
    _ = decl;
    const chunk_sym = cy.Sym.fromC(c_mod).cast(.chunk);
    const c = chunk_sym.chunk;

    const new_t = c.sema.createTypeWithId(.generic, bt.Infer, .{}) catch |err| return cy.compiler.failCreateType(c, err);
    return @ptrCast(new_t);
}

fn createDependentType(vm: ?*C.VM, c_mod: ?*C.Sym, decl: ?*C.Node) callconv(.c) ?*C.Type {
    _ = vm;
    _ = decl;
    const chunk_sym = cy.Sym.fromC(c_mod).cast(.chunk);
    const c = chunk_sym.chunk;

    const new_t = c.sema.createTypeWithId(.generic, bt.Dependent, .{}) catch |err| return cy.compiler.failCreateType(c, err);
    return @ptrCast(new_t);
}

fn create_any_type(vm: ?*C.VM, c_mod: ?*C.Sym, decl: ?*C.Node) callconv(.c) ?*C.Type {
    _ = vm;
    _ = decl;
    const chunk_sym = cy.Sym.fromC(c_mod).cast(.chunk);
    const c = chunk_sym.chunk;

    const new_t = c.sema.createTypeWithId(.generic, bt.Any, .{}) catch |err| return cy.compiler.failCreateType(c, err);
    new_t.info.generic = true;
    return @ptrCast(new_t);
}

fn createResultType(vm: ?*C.VM, c_mod: ?*C.Sym, decl: ?*C.Node) callconv(.c) ?*C.Type {
    _ = decl;
    _ = vm;
    const chunk_sym = cy.Sym.fromC(c_mod).cast(.chunk);
    const c = chunk_sym.chunk;

    var ctx = sema_resolve.getResolveContext(c);
    const instance = ctx.data.sym.instance().?;
    const child_t = instance.getParamValue("T").?.asPtr(*cy.Type);
    const err_t = instance.getParamValue("E").?.asPtr(*cy.Type);

    const new_t = c.sema.createType(.result, .{
        .child_t = child_t,
        .err_t = err_t,
    }) catch |err| return cy.compiler.failCreateType(c, err);
    return @ptrCast(new_t);
}

fn createOptionType(vm: ?*C.VM, c_mod: ?*C.Sym, decl: ?*C.Node) callconv(.c) ?*C.Type {
    _ = decl;
    _ = vm;
    const chunk_sym = cy.Sym.fromC(c_mod).cast(.chunk);
    const c = chunk_sym.chunk;

    var ctx = sema_resolve.getResolveContext(c);
    const instance = ctx.data.sym.instance().?;
    const child_t = instance.getParamValue("T").?.asPtr(*cy.Type);

    const zero_union = child_t.kind() == .pointer or child_t.kind() == .func_ptr or child_t.kind() == .eval_ref;
    const new_t = c.sema.createType(.option, .{
        .child_t = child_t,
        .zero_union = zero_union,
    }) catch |err| return cy.compiler.failCreateType(c, err);
    return @ptrCast(new_t);
}

fn createGenericVectorType(vm: ?*C.VM, c_mod: ?*C.Sym, decl: ?*C.Node) callconv(.c) ?*C.Type {
    _ = decl;
    _ = vm;
    const chunk_sym = cy.Sym.fromC(c_mod).cast(.chunk);
    const c = chunk_sym.chunk;

    var ctx = sema_resolve.getResolveContext(c);
    const instance = ctx.data.sym.cast(.type).instance.?;
    const elem_t = instance.getParamValue("T").?.asPtr(*cy.Type);
    const new_t = c.sema.createType(.generic_vector, .{ .elem_t = elem_t }) catch |err| return cy.compiler.failCreateType(c, err);

    return @ptrCast(new_t);
}

fn createPartialVectorType(vm: ?*C.VM, c_mod: ?*C.Sym, decl: ?*C.Node) callconv(.c) ?*C.Type {
    _ = decl;
    _ = vm;
    const chunk_sym = cy.Sym.fromC(c_mod).cast(.chunk);
    const c = chunk_sym.chunk;

    var ctx = sema_resolve.getResolveContext(c);
    const instance = ctx.data.sym.cast(.type).instance.?;
    const n: usize = @intCast(instance.getParamValue("N").?.asInt());
    const elem_t = instance.getParamValue("T").?.asPtr(*cy.Type);
    const new_t = c.sema.createType(.partial_vector, .{ .n = n, .elem_t = elem_t }) catch |err| return cy.compiler.failCreateType(c, err);

    return @ptrCast(new_t);
}

fn createVectorType(vm: ?*C.VM, c_mod: ?*C.Sym, decl: ?*C.Node) callconv(.c) ?*C.Type {
    _ = decl;
    _ = vm;
    const chunk_sym = cy.Sym.fromC(c_mod).cast(.chunk);
    const c = chunk_sym.chunk;

    var ctx = sema_resolve.getResolveContext(c);
    const instance = ctx.data.sym.cast(.type).instance.?;
    const n: usize = @intCast(instance.getParamValue("N").?.asInt());
    const elem_t = instance.getParamValue("T").?.asPtr(*cy.Type);
    const new_t = c.sema.createType(.vector, .{ .n = n, .elem_t = elem_t }) catch |err| return cy.compiler.failCreateType(c, err);

    return @ptrCast(new_t);
}

pub fn copyStruct(c: *cy.Chunk, ctx: *cy.BuiltinContext, res: *sema.ExprResult) !void {
    const struct_t = (try cte.evalType(c, ctx.args[0])).cast(.struct_t);

    const ptr_n = ctx.args[1];
    const ptr = try c.sema_expr_cstr_template(ptr_n, c.sema.ptr_tmpl);

    var b: sema_init.InitBuilder = .{ .c = c };
    const fields = struct_t.fields();
    try b.begin(@ptrCast(struct_t), fields.len, ctx.node);
    for (fields, 0..) |field, i| {
        var arg = try sema_access.semaField(c, ptr, ptr_n, i, field.type, ctx.node);
        arg = try sema_move.semaOwn(c, arg, ctx.node);
        try b.pushArg(arg, ctx.node);
    }
    const loc = b.end();
    res.* = sema.ExprResult.initOwned(loc);
}

pub fn bitTrunc_eval(c: *cy.Chunk, ctx: *cy.BuiltinContext) !cy.TypeValue {
    const target_t = try cte.evalType(c, ctx.args[0]);
        const child = try cy.cte.eval(c, ctx.args[1]);
    return cy.TypeValue.init(target_t, child.value);
}

pub fn bitTrunc(c: *cy.Chunk, ctx: *cy.BuiltinContext, res: *sema.ExprResult) !void {
    const target_t = try cte.evalType(c, ctx.args[0]);
    const src = try c.semaExpr(ctx.args[1], .{});
    var src_bits: u32 = undefined;
    if (src.type.kind() == .int) {
        src_bits = src.type.cast(.int).bits;
    } else if (src.type.kind() == .raw) {
        src_bits = src.type.cast(.raw).bits;
    } else {
        return c.reportError("Expected an `Int` or `Raw` source type.", ctx.node);
    }
    var target_bits: u32 = undefined;
    if (target_t.kind() == .int) {
        target_bits = target_t.cast(.int).bits;
    } else if (target_t.kind() == .raw) {
        target_bits = target_t.cast(.raw).bits;
    } else {
        return c.reportError("Expected an `Int` or `Raw` target type.", ctx.node);
    }
    const expr = try c.ir.newExpr(.trunc, target_t, ctx.node, .{
        .expr = src.ir,
        .from_bits = @intCast(src_bits),
        .to_bits = @intCast(target_bits),
    });
    res.* = sema.ExprResult.init2(expr);
}

pub fn zext(c: *cy.Chunk, ctx: *cy.BuiltinContext, res: *sema.ExprResult) !void {
    const target_t = try cte.evalType(c, ctx.args[0]);
    if (target_t.kind() != .int and target_t.kind() != .raw) {
        return c.reportError("Expected an `Int` or `Raw` target type.", ctx.node);
    }

    const src = try c.semaExpr(ctx.args[1], .{});
    var src_bits: u32 = undefined;
    if (src.type.kind() == .int) {
        src_bits = src.type.cast(.int).bits;
    } else if (src.type.kind() == .raw) {
        src_bits = src.type.cast(.raw).bits;
    } else {
        return c.reportError("Expected an `Int` or `Raw` source type.", ctx.node);
    }
    const expr = try c.ir.newExpr(.zext, target_t, ctx.node, .{
        .expr = src.ir,
        .src_bits = src_bits,
    });
    res.* = sema.ExprResult.init2(expr);
}

pub fn sext(c: *cy.Chunk, ctx: *cy.BuiltinContext, res: *sema.ExprResult) !void {
    const target_t = try cte.evalType(c, ctx.args[0]);
    if (target_t.kind() != .int and target_t.kind() != .raw) {
        return c.reportError("Expected an `Int` or `Raw` target type.", ctx.node);
    }

    const src = try sema_expr.semaExpr(c, ctx.args[1], .{});
    var src_bits: u32 = undefined;
    if (src.type.kind() == .int) {
        src_bits = src.type.cast(.int).bits;
    } else if (src.type.kind() == .raw) {
        src_bits = src.type.cast(.raw).bits;
    } else {
        return c.reportError("Expected an `Int` or `Raw` source type.", ctx.node);
    }
    const expr = try c.ir.newExpr(.sext, target_t, ctx.node, .{
        .expr = src.ir,
        .src_bits = src_bits,
    });
    res.* = sema.ExprResult.init2(expr);
}

/// `float(n)` in a const: `const max = float(MaxYears)`.
pub fn intToFloat_eval(c: *cy.Chunk, ctx: *cy.BuiltinContext) !cy.TypeValue {
    const target_t = try cte.evalType(c, ctx.args[0]);
    if (target_t.kind() != .float) {
        return c.reportError("Expected a float type.", ctx.node);
    }
    const int = try cte.evalCheck(c, ctx.args[1], c.sema.i64_t);
    const i: f64 = @floatFromInt(int.value.asInt());
    if (target_t.id() == bt.F32) {
        return cy.TypeValue.init(target_t, Value.initFloat32(@floatCast(i)));
    }
    return cy.TypeValue.init(target_t, Value.initFloat64(i));
}

/// Returns `f` as an `int`, truncated toward 0. NaN and a value outside of `int` are compile errors, because the
/// conversion panics at runtime.
fn evalFloatToInt(c: *cy.Chunk, f: f64, node: *ast.Node) !i64 {
    if (std.math.isNan(f) or f < -0x1p63 or f >= 0x1p63) {
        return c.reportError("The float is NaN or out of the range of `int`.", node);
    }
    return @intFromFloat(f);
}

/// `int(x)` in a const.
pub fn floatToInt_eval(c: *cy.Chunk, ctx: *cy.BuiltinContext) !cy.TypeValue {
    const float_t = try cte.evalType(c, ctx.args[0]);
    if (float_t.kind() != .float) {
        return c.reportError("Expected a float type.", ctx.node);
    }
    const float = try cte.evalCheck(c, ctx.args[1], float_t);
    const f: f64 = if (float_t.id() == bt.F32) float.value.asF32() else float.value.asF64();
    return cy.TypeValue.init(c.sema.i64_t, Value.initInt(try evalFloatToInt(c, f, ctx.node)));
}

pub fn intToFloat(c: *cy.Chunk, ctx: *cy.BuiltinContext, res: *sema.ExprResult) !void {
    const target_t = try cte.evalType(c, ctx.args[0]);
    if (target_t.kind() != .float) {
        return c.reportError("Expected a float type.", ctx.node);
    }
    const int_n = ctx.args[1];
    const int = try c.semaExprCstr(int_n, c.sema.i64_t);
    res.* = try sema_lit.semaIntToFloat(c, target_t, int, ctx.node);
}

pub fn floatToInt(c: *cy.Chunk, ctx: *cy.BuiltinContext, res: *sema.ExprResult) !void {
    const float_t = try cte.evalType(c, ctx.args[0]);
    if (float_t.kind() != .float) {
        return c.reportError("Expected a float type.", ctx.node);
    }
    const float_n = ctx.args[1];
    const float = try c.semaExprCstr(float_n, float_t);
    const expr = try c.ir.newExpr(.f2i, c.sema.i64_t, ctx.node, .{
        .expr = float.ir,
    });
    res.* = sema.ExprResult.init2(expr);
}

pub fn consume(c: *cy.Chunk, ctx: *cy.BuiltinContext, res: *sema.ExprResult) !void {
    const expr_n = ctx.args[0];
    const expr = try c.semaExpr(expr_n, .{});
    if (expr.resType != .value_local) {
        return c.reportError("Expected a local variable.", expr_n);
    }
    try cy.sema_local.semaConsumeLocal(c, expr, expr_n);
    res.* = sema.ExprResult.initVoid(c.sema.void_t);
}

pub fn cmp(c: *cy.Chunk, ctx: *cy.BuiltinContext, res: *sema.ExprResult) !void {
    const a_n = ctx.args[0];
    const a = try c.semaExpr(a_n, .{});

    if (a.type.kind() != .int) {
        return c.reportErrorFmt("Expected a primitive type that can be compared, found `{}`.", &.{v(a.type.kind())}, a_n);
    }

    const b_n = ctx.args[0];
    const b = try c.semaExprCstr(b_n, a.type);

    const loc = try c.ir.newExpr(.binary_op, c.sema.bool_t, ctx.node, .{
        .leftT = a.type,
        .rightT = b.type,
        .op = .equal_equal,
        .left = a.ir,
        .right = b.ir,
    });
    res.* = sema.ExprResult.init(loc, c.sema.bool_t);
}

pub fn nop(c: *cy.Chunk, ctx: *cy.ConstEvalContext) !cy.TypeValue {
    const label = ctx.args[0].asPtr(*cy.heap.EvalStr).slice();
    defer c.heap.release(ctx.args[0]);
    try sema_expr.semaNop(c, label, ctx.node);
    return cy.TypeValue.init(c.sema.void_t, Value.Void);
}

/// Compile-time version of Int conversions. It should be faster than interpreting `Int[].@init`.
pub fn Int_init(c: *cy.Chunk, ctx: *cy.ConstEvalContext) !cy.TypeValue {
    const rec_bits = ctx.func.parent.parent.?.cast(.type).instance.?.params[0].as_eval_int();
    const val_t = ctx.func.instance.?.params[0].asPtr(*cy.Type);
    switch (rec_bits) {
        8 => {
            return c.reportError("TODO", ctx.node);
        },
        16 => {
            switch (val_t.id()) {
                bt.I64 => {
                    const i = ctx.args[0].asInt();
                    if (i < std.math.minInt(i16) or i > std.math.maxInt(i16)) {
                        return c.reportErrorFmt("`i16` cannot represent {}.", &.{v(i)}, ctx.node);
                    }
                    return cy.TypeValue.init(c.sema.i16_t, Value.initInt16(@intCast(i)));
                },
                else => {
                    return c.reportError("TODO", ctx.node);
                },
            }
        },
        32 => {
            switch (val_t.id()) {
                bt.I64 => {
                    const i = ctx.args[0].asInt();
                    if (i < std.math.minInt(i32) or i > std.math.maxInt(i32)) {
                        return c.reportErrorFmt("`i32` cannot represent {}.", &.{v(i)}, ctx.node);
                    }
                    return cy.TypeValue.init(c.sema.i32_t, Value.initInt32(@intCast(i)));
                },
                else => {
                    return c.reportError("TODO", ctx.node);
                },
            }
        },
        64 => {
            switch (val_t.id()) {
                bt.F64 => return cy.TypeValue.init(c.sema.i64_t, Value.initInt(try evalFloatToInt(c, ctx.args[0].asF64(), ctx.node))),
                bt.F32 => return cy.TypeValue.init(c.sema.i64_t, Value.initInt(try evalFloatToInt(c, ctx.args[0].asF32(), ctx.node))),
                bt.Bool => return cy.TypeValue.init(c.sema.i64_t, Value.initInt(if (ctx.args[0].asBool()) 1 else 0)),
                else => {
                    return c.reportError("TODO", ctx.node);
                },
            }
        },
        else => {
            return error.Unexpected;
        },
    }
}

pub fn bitCast_eval(c: *cy.Chunk, ctx: *cy.BuiltinContext) !cy.TypeValue {
    const target_t = try cte.evalType(c, ctx.args[0]);
    // Extract S from Expr[S].
    const src = try cte.eval(c, ctx.args[1]);
    const src_t = src.type;

    if (target_t.kind() == .int) {
        const target_int_t = target_t.cast(.int);
        if (src_t.kind() == .int and src_t.cast(.int).bits == target_int_t.bits) {
            return cy.TypeValue.init(target_t, src.value);
        }
    }

    const src_name = try c.sema.allocTypeName(src_t);
    defer c.alloc.free(src_name);
    const target_name = try c.sema.allocTypeName(target_t);
    defer c.alloc.free(target_name);
    return c.reportErrorFmt("Cannot bitcast `{}` to `{}`.", &.{v(src_name), v(target_name)}, ctx.node);
}

pub fn breakpoint(c: *cy.Chunk, ctx: *cy.BuiltinContext, out: *sema.ExprResult) !void {
    _ = try c.ir.pushStmt(.breakpoint, ctx.node, .{});
    out.* = try c.semaVoid(ctx.node);
}

pub fn bitCast(c: *cy.Chunk, ctx: *cy.BuiltinContext, out: *sema.ExprResult) !void {
    const target_t = try cte.evalType(c, ctx.args[0]);
    const src = try c.semaExpr(ctx.args[1], .{});

    var can_bitcast = true;
    b: {
        switch (target_t.kind()) {
            .pointer => {
                if (target_t.cast(.pointer).ref) {
                    can_bitcast = false;
                    break :b;
                }
            },
            .vector => {
                const target_vector_t = target_t.cast(.vector);
                if (src.type.kind() == .vector) {
                    const vector_t = src.type.cast(.vector);
                    if (target_vector_t.n == vector_t.n and target_vector_t.elem_t.id() == vector_t.elem_t.id()) {
                        break :b;
                    }
                }
                can_bitcast = false;
                break :b;
            },
            .bool,
            .enum_t,
            .float,
            .raw,
            .int => {},
            else => {
                can_bitcast = false;
                break :b;
            },
        }

        switch (src.type.kind()) {
            .pointer => {
                if (src.type.cast(.pointer).ref) {
                    can_bitcast = false;
                    break :b;
                }
            },
            .bool,
            .enum_t,
            .raw,
            .float,
            .int => {},
            else => {
                can_bitcast = false;
                break :b;
            },
        }
    }

    if (can_bitcast) {
        out.* = try sema_expr.semaBitcast(c, src, target_t, ctx.node);
        out.owned = true;
        return;
    } else {
        const src_name = try c.sema.allocTypeName(src.type);
        defer c.alloc.free(src_name);
        const target_name = try c.sema.allocTypeName(target_t);
        defer c.alloc.free(target_name);
        return c.reportErrorFmt("Cannot bitcast `{}` to `{}`.", &.{v(src_name), v(target_name)}, ctx.node);
    }
}

pub fn unsafeCast(c: *cy.Chunk, ctx: *cy.BuiltinContext, out: *sema.ExprResult) !void {
    const cast_t = try cte.evalType(c, ctx.args[0]);
    const src_n = ctx.args[1];
    const src = try c.semaExpr(src_n, .{});

    if (cast_t.kind() == .int) {
        // A pointer narrower than the int (wasm32) is extended: the upper half of its register is not cleared.
        if (src.type.isRefLike()) {
            if (src.type.size() < cast_t.size()) {
                out.* = try sema_lit.semaZext(c, cast_t, @intCast(src.type.size() * 8), src, ctx.node);
                return;
            }
        }
    }

    out.* = try sema_expr.semaBitcast(c, src, cast_t, ctx.node);
    out.*.owned = true;
}

pub fn panic(t: *cy.Thread) anyerror!C.Ret {
    _ = t.ret(void);
    const msg = t.param(cy.heap.Str).slice();
    return t.ret_panic(msg);
}

pub fn abort(t: *cy.Thread) anyerror!C.Ret {
    _ = t.ret(void);
    const msg = t.param(cy.heap.Str).slice();
    @panic(msg);
}

/// `fn dur_format_(sec int, nsec int) -> str`: the text of `Duration.format`. The duration is `sec` seconds (rounded
/// down) and `nsec` nanoseconds (0 to 999999999). Below a second, the text is in the largest of `ms`, `µs` and `ns`
/// that is at most the duration. From a second, it is in hours, minutes and seconds. No digit is rounded off, and
/// `time.parse_duration` reads the text back.
fn durFormat(t: *cy.Thread) anyerror!C.Ret {
    const ret = t.ret(cy.heap.Str);
    var sec = t.param(i64);
    var nsec = t.param(i64);
    var buf: [64]u8 = undefined;
    var w: std.Io.Writer = .fixed(&buf);
    if (sec < 0) {
        try w.writeByte('-');
        // Turn the duration into its absolute value. In a negative duration, `nsec` counts up from `sec`.
        if (nsec == 0) {
            sec = -sec;
        } else {
            sec = -sec - 1;
            nsec = 1_000_000_000 - nsec;
        }
    }
    if (sec == 0 and nsec > 0) {
        if (nsec < 1000) {
            try w.print("{d}ns", .{nsec});
        } else if (nsec < 1_000_000) {
            try w.print("{d}", .{@divTrunc(nsec, 1000)});
            try durFrac(&w, @mod(nsec, 1000) * 1_000_000);
            try w.writeAll("\u{b5}s");
        } else {
            try w.print("{d}", .{@divTrunc(nsec, 1_000_000)});
            try durFrac(&w, @mod(nsec, 1_000_000) * 1000);
            try w.writeAll("ms");
        }
    } else {
        const h = @divTrunc(sec, 3600);
        const m = @divTrunc(@mod(sec, 3600), 60);
        const s = @mod(sec, 60);
        if (h > 0) try w.print("{d}h", .{h});
        if (m > 0) try w.print("{d}m", .{m});
        if (s > 0 or nsec > 0 or (h == 0 and m == 0)) {
            try w.print("{d}", .{s});
            try durFrac(&w, nsec);
            try w.writeByte('s');
        }
    }
    ret.* = try t.heap.init_str(w.buffered());
    return C.RetOk;
}

/// `.` and the digits of `nsec` (0 to 999999999) without trailing zeros, or nothing for 0.
fn durFrac(w: *std.Io.Writer, nsec: i64) !void {
    if (nsec == 0) return;
    var rest = nsec;
    var digits: usize = 9;
    while (@mod(rest, 10) == 0) {
        rest = @divTrunc(rest, 10);
        digits -= 1;
    }
    var tmp: [9]u8 = undefined;
    var i = digits;
    while (i > 0) {
        i -= 1;
        tmp[i] = @intCast('0' + @mod(rest, 10));
        rest = @divTrunc(rest, 10);
    }
    try w.writeByte('.');
    try w.writeAll(tmp[0..digits]);
}

pub fn str_initRune(t: *cy.Thread) anyerror!C.Ret {
    const ret = t.ret(cy.heap.Str);
    const num = t.param(i64);
    // A negative number, a number beyond 0x10FFFF and a surrogate are not Unicode scalar values.
    if (num < 0 or num > 0x10FFFF or !std.unicode.utf8ValidCodepoint(@intCast(num))) {
        return t.ret_panic_fmt("Invalid rune {}.", &.{cy.fmt.v(num)});
    }
    var buf: [4]u8 = undefined;
    const len = try std.unicode.utf8Encode(@intCast(num), &buf);
    ret.* = try t.heap.init_str(buf[0..len]);
    return C.RetOk;
}

pub fn memory(t: *cy.Thread) !C.Ret {
    _ = t;
    // const DefaultAllocatorT = core.getSym("DefaultAllocator").?.getStaticType().?;
    // const impl = try c.vm.allocObjectSmall(DefaultAllocatorT.id(), &.{});
    // const AllocatorT = core.getSym("Allocator").?.getStaticType().?;
    // const vtable_idx = c.gen_vtables.get(bc.VtableKey{ .type = DefaultAllocatorT.id(), .trait = AllocatorT.id() }).?;
    // const imem = try c.vm.allocTrait(AllocatorT.id(), @intCast(vtable_idx), impl);
    // const mem = try c.vm.allocObjectSmall(c.sema.memory_t.id(), &.{ imem });
    return error.TODO;
}

pub fn refCount(t: *cy.Thread) anyerror!C.Ret {
    const ret = t.ret(i64);
    const obj = t.param(*cy.HeapObject);
    ret.* = @intCast(obj.rc());
    return C.RetOk;
}

pub fn isUniqueRef(t: *cy.Thread) anyerror!C.Ret {
    const ret = t.ret(bool);
    const obj = t.param(*cy.HeapObject);
    ret.* = obj.rc() == 1;
    return C.RetOk;
}

/// Returns the text of a place for a borrow mark. Only a string literal is returned as it is, because it lives as long
/// as the program. For any other string the text is empty.
/// The caller lends `str` (`Type.lentByCaller`), so it stays valid while the host function runs.
fn borrowWhat(t: *cy.Thread, str: *const cy.heap.Str) []const u8 {
    _ = t;
    if (str.buf != null) return "";
    return str.slice();
}

fn borrowOverlap(m: cy.thread.BorrowMark, addr: usize, size: usize) bool {
    return addr < m.addr + m.size and m.addr < addr + size;
}

/// Whether a map of the thread is looking for an entry with a `hash` or `==` of the program. During such a search the
/// map holds a mark of size 0 (`core.cy` `@mark_map_scan`).
fn mapScans(t: *cy.Thread) bool {
    for (t.borrowMarks()) |m| {
        // `@mark_map_scan` names no place. Another mark can be empty too: an empty slice, or a slice in an option that
        // holds another case (`sema_alias.caseFactor`).
        if (m.size == 0 and m.what_len == 0) return true;
    }
    return false;
}

/// Panics for a borrow of `what` that cannot be with the mark `m`.
fn borrowConflict(t: *cy.Thread, m: *const cy.thread.BorrowMark, ex: bool, what: []const u8) C.Ret {
    @branchHint(.cold);
    const m_what = m.what();
    const same = std.mem.eql(u8, what, m_what);
    if (ex) {
        if (m.local) {
            if (same) return t.ret_panic_fmt("Cannot borrow `{}` exclusively while a local borrows it. Borrow it after the last use of that local.", &.{v(what)});
            return t.ret_panic_fmt("Cannot borrow `{}` exclusively while a local borrows `{}`, which shares its memory. Borrow it after the last use of that local.", &.{v(what), v(m_what)});
        }
        if (same) return t.ret_panic_fmt("Cannot borrow `{}` exclusively while a call or a loop up the stack borrows it. Read what that one needs into a local first.", &.{v(what)});
        return t.ret_panic_fmt("Cannot borrow `{}` exclusively while a call or a loop up the stack borrows `{}`, which shares its memory. Read what that one needs into a local first.", &.{v(what), v(m_what)});
    }
    if (m.local) {
        if (same) return t.ret_panic_fmt("Cannot borrow `{}` while a local borrows it exclusively.", &.{v(what)});
        return t.ret_panic_fmt("Cannot borrow `{}` while a local borrows `{}` exclusively, which shares its memory.", &.{v(what), v(m_what)});
    }
    if (same) return t.ret_panic_fmt("Cannot borrow `{}` while a call or a loop up the stack borrows it exclusively.", &.{v(what)});
    return t.ret_panic_fmt("Cannot borrow `{}` while a call or a loop up the stack borrows `{}` exclusively, which shares its memory.", &.{v(what), v(m_what)});
}

/// Records that a call, a loop or a local borrows the place at `addr`, reached through a global or a reference. An
/// exclusive borrow cannot overlap another borrow, and a shared one cannot overlap an exclusive one.
/// Returns the id of the mark, or null when it panicked.
pub fn borrowMark(t: *cy.Thread, addr: usize, size: usize, flags: cy.mir.MarkFlags, what: []const u8) !?i64 {
    const ex = flags.ex;
    const entry = flags.entry;
    // A mark for the lookup of an entry (`m[k]`) is recorded but not checked against the other marks. The statement
    // did no such check before the mark was added (N-142, where the `hash` of a key changes the map).
    const marks = t.borrowMarks();
    for (if (entry or flags.unchecked or size == 0) marks[0..0] else marks) |m| {
        if (!ex and !m.ex) continue;
        if (!borrowOverlap(m, addr, size)) continue;
        if (m.entry and !mapScans(t)) continue;
        _ = borrowConflict(t, &m, ex, what);
        return null;
    }
    if (flags.check_only) return -1;
    const id = t.c.next_mark;
    t.c.next_mark += 1;
    try t.pushBorrowMark(.{ .id = id, .addr = addr, .size = size, .ex = ex, .local = flags.local, .entry = entry, .what_ptr = what.ptr, .what_len = what.len });
    return id;
}

pub fn borrow_push(t: *cy.Thread) anyerror!C.Ret {
    const ret = t.ret(i64);
    const addr: usize = @truncate(@as(u64, @bitCast(t.param(i64))));
    const size: usize = @truncate(@as(u64, @bitCast(t.param(i64))));
    const ex = t.param(bool);
    const local = t.param(bool);
    const str = t.param(cy.heap.Str);
    const what = borrowWhat(t, &str);
    const entry = t.param(bool);
    const unchecked = t.param(bool);
    ret.* = try borrowMark(t, addr, size, .{ .ex = ex, .local = local, .entry = entry, .unchecked = unchecked }, what) orelse return C.RetInterrupt;
    return C.RetOk;
}

pub fn borrow_pop(t: *cy.Thread) anyerror!C.Ret {
    _ = t.ret(void);
    borrowEnd(t, t.param(i64));
    return C.RetOk;
}

/// The part of `ThreadC.no_suspend` that a call adds while it finds the place of a global again to put its value back
/// (`sema_move.restoreGlobal`). A list or a map adds 1. Like `vm.c` `NO_SUSPEND_GLOBAL`.
pub const no_suspend_global: u32 = 1 << 20;

/// The message for an `await` of `fiber` that cannot suspend. Like `vm.c` `noSuspendMsg`.
fn noSuspendAwaitMsg(t: *cy.Thread, fiber: anytype) []const u8 {
    const diff = t.c.no_suspend -% fiber.no_suspend;
    if (diff & (no_suspend_global - 1) == 0) return "Cannot await while a call finds the place of a global again to put its value back.";
    return "Cannot await while a list or a map runs the `hash`, `==`, `@copy` or `@deinit` of an element, or while `spawn` or `await` runs a `@send`.";
}

/// Counts the calls up the stack that the running fiber cannot suspend in (`vm.h` `ThreadC.no_suspend`).
pub fn no_suspend(t: *cy.Thread) anyerror!C.Ret {
    _ = t.ret(void);
    const delta = t.param(i64);
    // A list or a map adds 1 and a global that is put back adds `no_suspend_global`, so the parts stay apart while
    // the low part is below `no_suspend_global`. Deeper nesting is a panic, not a count that wraps.
    const next = @as(i64, t.c.no_suspend) + delta;
    const low = @as(i64, t.c.no_suspend & (no_suspend_global - 1)) + (if (delta == 1 or delta == -1) delta else 0);
    if (next < 0 or next > std.math.maxInt(u32) or low < 0 or low >= no_suspend_global) {
        return t.ret_panic("Too many calls that cannot suspend are nested.");
    }
    t.c.no_suspend = @intCast(next);
    return C.RetOk;
}

pub fn borrow_next(t: *cy.Thread) anyerror!C.Ret {
    const ret = t.ret(i64);
    ret.* = t.c.next_mark;
    return C.RetOk;
}

/// The id of the group of the marks that were pushed since the next id was `first` (`borrow_next`): the last id, and
/// in the top byte how many came before it. 0 when there are none.
pub fn borrow_group(t: *cy.Thread) anyerror!C.Ret {
    const ret = t.ret(i64);
    const first = t.param(i64);
    const last = t.c.next_mark - 1;
    if (last < first) {
        ret.* = 0;
    } else {
        // The count sits in the top byte, below the sign bit.
        if (last - first > 0x7f) return t.ret_panic("Too many borrow marks in one group.");
        ret.* = last | ((last - first) << 56);
    }
    return C.RetOk;
}

/// Pushes a copy of each mark of `id` (a mark or a group, `borrowEnd`) that is still there, as a mark of a local.
pub fn borrow_dup(t: *cy.Thread) anyerror!C.Ret {
    _ = t.ret(void);
    const id = t.param(i64);
    if (id == 0) return C.RetOk;
    const last = id & ((1 << 56) - 1);
    const first = last - (id >> 56);
    const n = t.borrowMarks().len;
    for (0..n) |k| {
        var m = t.borrowMarks()[k];
        if (m.id < first or m.id > last) continue;
        m.id = t.c.next_mark;
        t.c.next_mark += 1;
        m.local = true;
        m.own = false;
        try t.pushBorrowMark(m);
    }
    return C.RetOk;
}

/// Sets or clears `BorrowMark.own` of the mark `id`. The statement that made the mark for a `scope` call sets it right
/// before the check of a write through the borrow that the call returned and clears it right after
/// (`sema_alias.pushCheck`). The write is the use of that borrow, so the check passes the mark, and still meets the marks
/// of the calls and loops up the stack and of the other fibers. Only the check runs between the two calls: its address
/// and size were read into locals before.
pub fn borrow_own(t: *cy.Thread) anyerror!C.Ret {
    _ = t.ret(void);
    const id = t.param(i64);
    const on = t.param(bool);
    if (id == 0) return C.RetOk;
    const marks = t.borrowMarks();
    var i = marks.len;
    while (i > 0) {
        i -= 1;
        if (marks[i].id == id) {
            marks[i].own = on;
            break;
        }
    }
    return C.RetOk;
}

/// Ends the borrow with the mark `id`.
pub fn borrowEnd(t: *cy.Thread, id: i64) void {
    if (id == 0) return;
    if (id >> 56 != 0) {
        // The group of a `_hold` local (`sema_alias.HoldSlot`): the last id, and how many marks came before it.
        const last = id & ((1 << 56) - 1);
        const first = last - (id >> 56);
        var k = t.borrowMarks().len;
        while (k > 0) {
            k -= 1;
            const m_id = t.borrowMarks()[k].id;
            if (m_id >= first and m_id <= last) t.removeBorrowMark(k);
        }
        return;
    }
    const marks = t.borrowMarks();
    var i = marks.len;
    // The newest mark is usually the last.
    while (i > 0) {
        i -= 1;
        if (marks[i].id == id) {
            t.removeBorrowMark(i);
            break;
        }
    }
}

/// Returns the size of the object at `obj`, which a `^Dyn[T]` refers to.
pub fn dyn_size(t: *cy.Thread) anyerror!C.Ret {
    const ret = t.ret(i64);
    const obj: *cy.HeapObject = @ptrFromInt(@as(usize, @truncate(@as(u64, @bitCast(t.param(i64))))));
    ret.* = @intCast(dynSize(t, obj));
    return C.RetOk;
}

pub fn dynSize(t: *cy.Thread, obj: *cy.HeapObject) usize {
    return @max(t.heap.getType(obj.getTypeId()).size(), 1);
}

/// Records that the program is about to deinitialize the global `sym` (a `*cy.sym.UserVar`). From here on,
/// `global_addr` checks each use of a global (`vm.zCheckGlobal`).
pub fn global_end(t: *cy.Thread) anyerror!C.Ret {
    _ = t.ret(void);
    const sym: *cy.Sym = @ptrFromInt(@as(usize, @truncate(@as(u64, @bitCast(t.param(i64))))));
    sym.cast(.userVar).ended = .deinit;
    t.c.check_globals = 1;
    return C.RetOk;
}

/// Panics when the place at `addr`, which an assignment changes, overlaps a borrowed place.
pub fn borrow_check(t: *cy.Thread) anyerror!C.Ret {
    _ = t.ret(void);
    const addr: usize = @truncate(@as(u64, @bitCast(t.param(i64))));
    const size: usize = @truncate(@as(u64, @bitCast(t.param(i64))));
    const str = t.param(cy.heap.Str);
    const what = borrowWhat(t, &str);
    return borrowCheck(t, addr, size, what);
}

/// Panics when the elements at `addr`, which `reverse` or `sort` reorders, overlap a borrowed place that does not hold
/// all of them. Elements then stay inside each borrowed place that holds all of them, where a change is checked.
/// An element type `elem` with a payload in place (a choice, an option, a result) panics for any overlap: a borrow
/// into the payload of a slot (`switch xs[0]: case .s |&x|`) would then see the payload of another case.
pub fn borrow_check_reorder(t: *cy.Thread) anyerror!C.Ret {
    _ = t.ret(void);
    const addr: usize = @truncate(@as(u64, @bitCast(t.param(i64))));
    const size: usize = @truncate(@as(u64, @bitCast(t.param(i64))));
    const str = t.param(cy.heap.Str);
    const elem_id: cy.TypeId = @intCast(t.param(i64));
    const what = borrowWhat(t, &str);
    const elem_t = t.heap.getType(elem_id);
    const within_ok = !holdsPayloadInPlace(t.heap.sema, elem_t, 0);
    if (!elem_t.isManaged()) {
        var buf: [128]u8 = undefined;
        const n = @min(what.len, buf.len - 1);
        buf[0] = 1;
        @memcpy(buf[1 .. n + 1], what[0..n]);
        return borrowCheck2(t, addr, size, buf[0 .. n + 1], within_ok);
    }
    return borrowCheck2(t, addr, size, what, within_ok);
}

/// Whether a value of `type_` holds a payload of a case in place: a choice, an option, a result, a C union, a trait
/// value or a partial vector, also as a field of a struct or an element of a fixed-size array. A kind that is not known
/// to hold none counts as holding one. `str` and `Slice` are left out: their option field (`buf`) is not borrowed by a
/// program, and the elements of a `Slice` are behind a pointer.
fn holdsPayloadInPlace(s: *cy.Sema, type_: *cy.Type, depth: u32) bool {
    if (depth > 64) return true;
    switch (type_.kind()) {
        .choice, .option, .result, .c_union, .dyn_trait => return true,
        .struct_t => {
            if (type_ == s.str_t or type_.isInstanceOf(s.slice_tmpl)) return false;
            for (type_.cast(.struct_t).fields()) |f| {
                if (holdsPayloadInPlace(s, f.type, depth + 1)) return true;
            }
            return false;
        },
        .vector => return holdsPayloadInPlace(s, type_.cast(.vector).elem_t, depth + 1),
        // Which elements are alive depends on the length in the slot.
        .partial_vector => return true,
        .null, .bool, .int, .raw, .float, .enum_t, .func_ptr, .func, .func_sym, .pointer, .borrow, .ex_borrow,
        .ref_trait, .borrow_trait, .eval_ref, .eval_int, .void, .never => return false,
        .generic_trait, .bare, .generic, .generic_vector, .c_variadic => return true,
    }
}

/// `borrow_check`, also for `BORROW_CHECK` of `vm.c`.
pub fn borrowCheck(t: *cy.Thread, addr: usize, size: usize, what: []const u8) C.Ret {
    return borrowCheck2(t, addr, size, what, false);
}

/// `within_ok`: a mark that holds all of the place passes (`borrow_check_reorder`).
/// A `what` that starts with a byte 1 is the change of a value that owns no memory, whose borrow would point to the
/// payload of another case (`sema_alias.writeText`).
/// A `what` that starts with a byte 2 is the release of a slice buffer of plain data (`check_free` in `core.cy`, N-239):
/// `addr` is the buffer object, and only a buffer that no other value holds frees its elements. They start after its
/// length and its count of elements, and take the rest of its bytes.
fn borrowCheck2(t: *cy.Thread, addr_: usize, size_: usize, what_: []const u8, within_ok: bool) C.Ret {
    var addr = addr_;
    var size = size_;
    if (what_.len > 0 and what_[0] == 3) {
        // The count in the header of a buffer that stays (`check_header` in `core.cy`).
        const obj: *cy.HeapObject = @ptrFromInt(addr_);
        if (obj.rc() != 1) return C.RetOk;
        return borrowCheck2(t, addr_ + 8, 8, what_[1..], within_ok);
    }
    if (what_.len > 0 and what_[0] == 2) {
        const obj: *cy.HeapObject = @ptrFromInt(addr_);
        if (obj.rc() != 1) return C.RetOk;
        const nbytes: usize = @intCast(obj.raw_buffer.len);
        if (nbytes <= 8) return C.RetOk;
        // The count in the header (`addr + 8`) and the room for the elements after it.
        addr = addr_ + 8;
        size = nbytes;
        return borrowCheck2(t, addr, size, what_[1..], within_ok);
    }
    const case_change = what_.len > 0 and what_[0] == 1;
    const what = if (case_change) what_[1..] else what_;
    const why = if (case_change) "to the payload of another case" else "to freed memory";
    for (t.borrowMarks()) |m| {
        if (m.own) continue;
        if (!borrowOverlap(m, addr, size)) continue;
        if (within_ok and m.addr <= addr and addr + size <= m.addr + m.size) continue;
        if (m.entry and !mapScans(t)) continue;
        // The statement does not get to clear the marks that it passed (`borrow_own`).
        for (t.borrowMarks()) |*o| o.own = false;
        const m_what = m.what();
        if (m.local) {
            if (std.mem.eql(u8, what, m_what)) {
                return t.ret_panic_fmt("Cannot change `{}` while a local borrows it, because the borrow would point {}. Change it after the last use of that local.", &.{v(what), v(why)});
            }
            return t.ret_panic_fmt("Cannot change `{}` while a local borrows `{}`, which shares its memory, because the borrow would point {}. Change it after the last use of that local.", &.{v(what), v(m_what), v(why)});
        }
        if (std.mem.eql(u8, what, m_what)) {
            return t.ret_panic_fmt("Cannot change `{}` while a call or a loop up the stack borrows it, because the borrow would point {}. Change it after that call or loop ends.", &.{v(what), v(why)});
        }
        return t.ret_panic_fmt("Cannot change `{}` while a call or a loop up the stack borrows `{}`, which shares its memory, because the borrow would point {}. Change it after that call or loop ends.", &.{v(what), v(m_what), v(why)});
    }
    return C.RetOk;
}

/// Panics when two places that the arguments of one call borrow, one of them exclusively, share memory.
pub fn borrow_overlap(t: *cy.Thread) anyerror!C.Ret {
    _ = t.ret(void);
    var words: [4]usize = undefined;
    for (&words) |*w| w.* = @truncate(@as(u64, @bitCast(t.param(i64))));
    const ex_str = t.param(cy.heap.Str);
    const ex = borrowWhat(t, &ex_str);
    const other_str = t.param(cy.heap.Str);
    const other = borrowWhat(t, &other_str);
    if (words[0] >= words[2] + words[3] or words[2] >= words[0] + words[1]) return C.RetOk;
    return t.ret_panic_fmt("Cannot pass an exclusive borrow of `{}` together with a borrow of `{}`, which shares its memory, because the function could free what the borrow points to.", &.{v(ex), v(other)});
}

pub fn log(t: *cy.Thread) callconv(.c) C.Ret {
    _ = t.ret(void);
    const str = t.param(cy.heap.Str);
    t.c.vm.log(str.slice());
    return C.RetOk;
}

pub fn eprints(t: *cy.Thread) callconv(.c) C.Ret {
    _ = t.ret(void);
    const str = t.param(cy.heap.Str);
    t.c.vm.print_err.?(@ptrCast(t), C.to_bytes(str.slice()));
    return C.RetOk;
}

pub fn prints(t: *cy.Thread) callconv(.c) C.Ret {
    _ = t.ret(void);
    const str = t.param(cy.heap.Str);
    t.c.vm.print.?(@ptrCast(t), C.to_bytes(str.slice()));
    return C.RetOk;
}

// pub fn queue_task(t: *cy.Thread) anyerror!C.Ret {
//     _ = t.ret(void);

//     const cb = t.param(cy.Value);
//     t.heap.retain(cb);
//     const task = cy.heap.AsyncTask{
//         .type = .callback,
//         .data = .{ .callback = cb },
//     };
//     try t.c.vm.ready_tasks.writeItem(task);
//     return C.RetOk;
// }

pub fn result_unwrap(c: *cy.Chunk, ctx: *cy.BuiltinContext, out: *sema.ExprResult) !void {
    const val_t = try cte.evalType(c, ctx.args[0]);
    // `error` for `!T`, or the error set of `E!T`.
    const err_t = try cte.evalType(c, ctx.args[1]);
    const res_t = try sema.getErrorResultType(c, val_t, err_t);

    const res_n = ctx.args[2];
    const borrow_res_t = try sema.getBorrowType(c, res_t);
    const res = try c.semaExprCstr(res_n, borrow_res_t);

    const ptr_t = try sema.getPtrType(c, val_t);
    const loc = try c.ir.newExpr(.unwrap_addr, ptr_t, ctx.node, .{
        .choice = res.ir,
        .tag = 1,
    });
    out.* = sema.ExprResult.init(loc, ptr_t);
    out.* = try sema_expr.semaDeref(c, out.*, ctx.node);
    out.* = try sema_move.semaOwn(c, out.*, ctx.node);
}

pub fn result_unwrap_error(c: *cy.Chunk, ctx: *cy.BuiltinContext, out: *sema.ExprResult) !void {
    // `error`, or the error set of `E!T`.
    const err_t = try cte.evalType(c, ctx.args[0]);
    const res = try c.semaExpr(ctx.args[1], .{});
    const ptr_t = try sema.getPtrType(c, err_t);
    const loc = try c.ir.newExpr(.unwrap_addr, ptr_t, ctx.node, .{
        .choice = res.ir,
        .tag = 0,
    });
    out.* = sema.ExprResult.init2(loc);
    out.* = try sema_expr.semaDeref(c, out.*, ctx.node);
    out.* = try sema_move.semaOwn(c, out.*, ctx.node);
}

pub fn freeObject(t: *cy.Thread) callconv(.c) C.Ret {
    _ = t.ret(void);
    const obj = t.param(*cy.HeapObject);
    const size: usize = @intCast(t.getR64(1));
    logger.tracev("free type={}({s}) {*} {}", .{ obj.getTypeId(), t.heap.getType(obj.getTypeId()).name(), obj, size });
    t.heap.freeObject(obj, size);
    return C.RetOk;
}

/// Frees `obj` if it is a pinned closure and returns whether it was. A pinned closure holds its captured values
/// without a reference, and the heap keeps it in `pinned_closures` to patch them when the stack moves.
pub fn freePinnedClosure(t: *cy.Thread) callconv(.c) C.Ret {
    const ret = t.ret(bool);
    const obj = t.param(*cy.HeapObject);
    if (obj.func.kind != .pinned_closure) {
        ret.* = false;
        return C.RetOk;
    }
    _ = t.heap.pinned_closures.remove(obj);
    const num_captured: usize = @intCast(obj.func.data.closure.numCaptured);
    // Release the copies of locals that the closure took over (`Heap.allocClosure`).
    const owned = obj.func.data.closure.owned;
    if (owned != 0) {
        for (obj.func.getCapturedValuesPtr()[0..num_captured], 0..) |captured, i| {
            if (i < cy.heap.max_pinned_owned and (owned >> @intCast(i)) & 1 != 0) {
                t.heap.release(captured);
            }
        }
    }
    // The size that `Heap.allocClosure` allocated: a pool object for at most one capture.
    t.heap.freeObject(obj, (3 + num_captured) * @sizeOf(cy.Value));
    ret.* = true;
    return C.RetOk;
}

fn EvalStr_init(c: *cy.Chunk, ctx: *cy.ConstEvalContext) !cy.TypeValue {
    const type_ = ctx.func.instance.?.params[0].asPtr(*cy.Type);
    const value = ctx.args[0];
    defer c.heap.destructValue2(type_, value);
    switch (type_.id()) {
        bt.I64 => {
            const res = try c.alloc.print("{}", .{value.asInt()});
            defer c.alloc.free(res);
            return cy.TypeValue.init(ctx.func.sig.ret, try c.heap.init_eval_str(res));
        },
        else => {
            const name = try c.sema.allocTypeName(type_);
            defer c.alloc.free(name);
            return c.reportErrorFmt("Cannot convert `{}` to `EvalStr`.", &.{v(name)}, ctx.node);
        },
    }
}

fn EvalStr_concat(c: *cy.Chunk, ctx: *cy.ConstEvalContext) !cy.TypeValue {
    const left = ctx.args[0].asPtr(*cy.heap.EvalStr);
    defer c.heap.release(ctx.args[0]);

    const right = ctx.args[1].asPtr(*cy.heap.EvalStr);
    defer c.heap.release(ctx.args[1]);

    const ascii = left.ascii() and right.ascii();
    const res = try c.heap.init_eval_str_concat(left.slice(), right.slice(), ascii);
    return cy.TypeValue.init(ctx.func.sig.ret, res);
}

fn EvalStr_len(c: *cy.Chunk, ctx: *cy.ConstEvalContext) !cy.TypeValue {
    const rec = ctx.args[0].asPtr(*cy.heap.EvalStr);
    defer c.heap.release(ctx.args[0]);
    return cy.TypeValue.init(ctx.func.sig.ret, Value.initInt(@intCast(rec.len())));
}

fn EvalStr_index(c: *cy.Chunk, ctx: *cy.ConstEvalContext) !cy.TypeValue {
    const rec = ctx.args[0].asPtr(*cy.heap.EvalStr);
    defer c.heap.release(ctx.args[0]);

    const idx = ctx.args[1].asUint();
    if (idx >= rec.len()) {
        return c.reportError("Out of bounds.", ctx.node);
    }
    return TypeValue.init(ctx.func.sig.ret, Value.initR8(rec.slice()[@intCast(idx)]));
}

fn EvalBuffer_len(c: *cy.Chunk, ctx: *cy.ConstEvalContext) !cy.TypeValue {
    const buf = ctx.args[0].asPtr(*cy.heap.EvalBuffer);
    defer c.heap.release(ctx.args[0]);
    return TypeValue.init(ctx.func.sig.ret, Value.initR64(buf.len));
}

fn EvalBuffer_index_addr(c: *cy.Chunk, ctx: *cy.ConstEvalContext) !cy.TypeValue {
    const buf = ctx.args[0].asPtr(*cy.heap.EvalBuffer);
    defer c.heap.release(ctx.args[0]);

    const elem_t = ctx.func.sig.ret.cast(.pointer).child_t;
    const idx = ctx.args[1].asUint();
    if (idx >= buf.len) {
        return c.reportError("Out of bounds.", ctx.node);
    }
    return TypeValue.init(ctx.func.sig.ret, Value.initRaw(buf.ptr + idx * elem_t.size()));
}

fn compute_int_min(c: *cy.Chunk, ctx: *cy.ConstEvalContext) !cy.TypeValue {
    const type_ = ctx.func.instance.?.params[0].asPtr(*cy.Type);
    if (type_.kind() != .int) {
        return c.reportErrorFmt("Expected an integer type, found `{}`.", &.{v(type_.name())}, ctx.node);
    }
    switch (type_.id()) {
        bt.I64 => {
            const val = Value.initInt(std.math.minInt(i64));
            return cy.TypeValue.init(c.sema.i64_t, val);
        },
        bt.I32 => {
            const val = Value.initInt32(std.math.minInt(i32));
            return cy.TypeValue.init(c.sema.i32_t, val);
        },
        bt.I16 => {
            const val = Value.initInt16(std.math.minInt(i16));
            return cy.TypeValue.init(c.sema.i16_t, val);
        },
        bt.I8 => {
            const val = Value.initInt8(std.math.minInt(i8));
            return cy.TypeValue.init(c.sema.i8_t, val);
        },
        else => {
            @panic("unexpected");
        },
    }
}

fn compute_int_max(c: *cy.Chunk, ctx: *cy.ConstEvalContext) !cy.TypeValue {
    const type_ = ctx.func.instance.?.params[0].asPtr(*cy.Type);
    if (type_.kind() != .int) {
        return c.reportErrorFmt("Expected an integer type, found `{}`.", &.{v(type_.name())}, ctx.node);
    }
    switch (type_.id()) {
        bt.I64 => {
            const val = Value.initInt(std.math.maxInt(i64));
            return cy.TypeValue.init(c.sema.i64_t, val);
        },
        bt.I16 => {
            const val = Value.initInt16(std.math.maxInt(i16));
            return cy.TypeValue.init(c.sema.i16_t, val);
        },
        bt.I32 => {
            const val = Value.initInt32(std.math.maxInt(i32));
            return cy.TypeValue.init(c.sema.i32_t, val);
        },
        bt.I8 => {
            const val = Value.initInt8(std.math.maxInt(i8));
            return cy.TypeValue.init(c.sema.i8_t, val);
        },
        else => {
            return c.reportError("TODO", ctx.node);
        },
    }
}

pub fn completeFuture(t: *cy.Thread, future: cy.heap.Future) !void {
    // Copy continuations to the ready queue.
    var opt_node = future.inner.cont_head;
    while (opt_node != cy.NullId) {
        const node = &t.c.vm.task_nodes.items[@intCast(opt_node)];
        // try t.c.vm.ready_tasks.writeItem(node.task);
        opt_node = node.next;
        node.task.type = .dead;
    }
}

pub fn call(c: *cy.Chunk, ctx: *cy.BuiltinContext, out: *sema.ExprResult) !void {
    const func_ptr = try c.sema_expr_cstr_template(ctx.args[0], c.sema.func_ptr_tmpl);
    var args = try c.semaExpr(ctx.args[1], .{});
    // A tuple in a local is taken by value: its `NoCopy` fields move into the call (`@thread_entry`).
    const tuple_t = if (args.type.kind() == .borrow) args.type.cast(.borrow).child_t else args.type;
    if (!tuple_t.isInstanceOf(c.sema.fn_tuple_tmpl)) {
        return c.reportError("Expected an `FnTuple`.", ctx.args[1]);
    }
    const sig = func_ptr.type.cast(.func_ptr).sig;
    if (sig.extern_) {
        // The entry of `spawn` or `fiber` is an extern function. The call goes through the C dispatch of its
        // pointer type, like in `semaCallPtr`. Without this flag the dispatch is never bound.
        func_ptr.type.cast(.func_ptr).extern_is_called = true;
    }
    if (tuple_t.cast(.struct_t).base.sym().instance.?.params[0].asPtr(*cy.FuncSig) != sig) {
        return c.reportError("The arguments do not match the signature of the function.", ctx.args[1]);
    }
    args = try sema_move.semaEnsureAddressable(c, args, ctx.args[1]);

    const ir_args = try c.ir.allocArray(*ir.Expr, sig.params_len);
    for (sig.params(), 0..) |param, i| {
        var arg = try sema_access.semaField(c, args, ctx.node, i, param.get_type(), ctx.node);
        // The arguments of a scope's thread are a tuple inside this one (`@scope_thread_body`). That tuple moves as a
        // `NoCopy` field does, because it can hold one. The type is made by `meta.new_struct` and is not marked.
        if (!arg.owned and arg.type.isInstanceOf(c.sema.fn_tuple_tmpl) and sema_move.canMoveImplicitly(c, arg)) {
            arg = try sema_move.semaMove(c, arg, ctx.node);
        }
        arg = try cy.sema_func.ownOrManageArg(c, arg, param.sink, ctx.node);
        // arg = try sema_move.semaOwn(c, arg, ctx.node);
        ir_args[i] = arg.ir;
    }

    const expr = try c.ir.newExpr(.call_ptr, sig.ret, ctx.node, .{
        .callee = func_ptr.ir,
        .nargs = @intCast(ir_args.len),
        .args = ir_args.ptr,
    });
    // While the fiber's function runs, the entry frame of the fiber is at this call.
    try sema_call.semaCancelPad(c, @intFromPtr(expr), ctx.node);
    out.* = sema.ExprResult.initOwned(expr);
}

pub fn new_shared_state(t: *cy.Thread) !C.Ret {
    t.c.vm.shared_state_mutex.lockUncancelable(stdx.io());
    defer t.c.vm.shared_state_mutex.unlock(stdx.io());

    const ret = t.ret(*cy.sync.FutureSyncState);
    const state = try t.alloc.create(cy.sync.FutureSyncState);
    errdefer t.alloc.destroy(state);
    state.* = .{ .state = 0, .index = t.c.vm.shared_states.items.len };
    try t.c.vm.shared_states.append(t.alloc, state);
    ret.* = state;
    return C.RetOk;
}

pub fn start_thread(t: *cy.Thread) !C.Ret {
    _ = t.ret(void);
    const thread = t.param(*cy.Thread);
    const entry_func = t.param(cy.Value);
    const drop_func = t.param(cy.Value);
    const func = t.param(cy.Value);
    const args_size: usize = @intCast(t.param(i64));
    const func_args = t.param_sized(args_size);
    const sync_state = t.param(*cy.sync.FutureSyncState);
    const ret_size: usize = @intCast(t.param(i64));
    const ret_reg_size = (ret_size + 7) >> 3;

    // Prepare entry func call arguments. A large result or large arguments can need more than the new thread's
    // first stack, so grow the stack first. The thread has no frames yet.
    thread.stackEnsureTotalCapacityPrecise(ret_reg_size + 5 + func_args.len + 1) catch |err| {
        // Release the producer's use of the state here, like after a failed `add_thread_task`, because no task will end
        // and drop it. A `Scope` then does not wait for the thread.
        t.c.vm.releaseProducer(sync_state);
        return err;
    };
    thread.c.fp = thread.c.stack_ptr;
    thread.c.stack_ptr[ret_reg_size + 4] = func;
    @memcpy(thread.c.stack_ptr[ret_reg_size+5..ret_reg_size+5+func_args.len], func_args);
    sync_state.drop_func = drop_func.val;
    t.c.vm.worker_pool.add_thread_task(thread, entry_func, sync_state, ret_size) catch |err| {
        // Release the producer's use of the state here, because no task will end and drop it.
        t.c.vm.releaseProducer(sync_state);
        return err;
    };
    // A failure above leaves the thread in `unstarted`, and the panic frees it. A worker can already have run and freed
    // the thread here: only the pointer is compared.
    t.startedThread(thread);

    return C.RetOk;
}

pub fn blocking_begin(t: *cy.Thread) !C.Ret {
    _ = t;
    cy.worker.enterBlocking();
    return C.RetOk;
}

pub fn blocking_end(t: *cy.Thread) !C.Ret {
    _ = t;
    cy.worker.exitBlocking();
    return C.RetOk;
}

pub fn cur_thread(t: *cy.Thread) !C.Ret {
    const ret = t.ret(*cy.Thread);
    ret.* = t;
    return C.RetOk;
}

/// Returns the result of a spawned thread whose future is done (`Future.await`). `await` only gets here
/// after it saw state 2, and only the owner moves the state on from 2.
pub fn thread_result(t: *cy.Thread) !C.Ret {
    const ret = t.ret(?[*]u8);
    const sync_state = t.param(*cy.sync.FutureSyncState);
    std.debug.assert(@atomicLoad(u8, &sync_state.state, .acquire) == 2);
    ret.* = sync_state.result;
    return C.RetOk;
}

pub fn thread_result_done(t: *cy.Thread) !C.Ret {
    _ = t.ret(void);
    const sync_state = t.param(*cy.sync.FutureSyncState);
    if (t.c.vm.worker_pool.claimThreadResult(sync_state)) |msg| {
        // The result is already out, but the spawned thread left a `^T` cycle. The awaiting thread panics for it.
        defer t.c.vm.worker_pool.alloc.free(msg);
        return t.ret_panic_fmt("Spawned thread panicked: {}", &.{cy.fmt.v(msg)});
    }
    return C.RetOk;
}

/// `thread_result_done` for `Future.outcome`. The message of a cycle or of a destructor that panicked becomes that of the
/// state, as if the thread had panicked with it, so that a later `await` or `outcome` reports it too.
pub fn thread_result_try_done(t: *cy.Thread) !C.Ret {
    const ret = t.ret(bool);
    const sync_state = t.param(*cy.sync.FutureSyncState);
    const msg = t.c.vm.worker_pool.claimThreadResult(sync_state) orelse {
        ret.* = true;
        return C.RetOk;
    };
    // Freed with the state (`VM.releaseSharedState`).
    sync_state.panic_msg_ptr = msg.ptr;
    sync_state.panic_msg_len = msg.len;
    // Only the owner reads the state from here on: the producer ended at 2.
    @atomicStore(u8, &sync_state.state, 3, .release);
    ret.* = false;
    return C.RetOk;
}

pub fn thread_state(t: *cy.Thread) !C.Ret {
    const ret = t.ret(i64);
    const sync_state = t.param(*cy.sync.FutureSyncState);
    ret.* = @atomicLoad(u8, &sync_state.state, .acquire);
    return C.RetOk;
}

pub fn await_waits_cancel(t: *cy.Thread) !C.Ret {
    const ret = t.ret(bool);
    // A `*FutureValue`, as in `await_any`.
    const future = t.param(*const *cy.heap.FutureValue).*;
    ret.* = cy.vm.awaitWaitsForCancel(t, future);
    return C.RetOk;
}

pub fn thread_panic_msg(t: *cy.Thread) !C.Ret {
    const ret = t.ret(cy.heap.Str);
    const sync_state = t.param(*cy.sync.FutureSyncState);
    // There is no message when there was no memory for it.
    ret.* = try t.heap.init_str(sync_state.panic_msg() orelse "Spawned thread did not finish.");
    return C.RetOk;
}

pub fn thread_panic_trace(t: *cy.Thread) !C.Ret {
    const ret = t.ret(cy.heap.Str);
    const sync_state = t.param(*cy.sync.FutureSyncState);
    // The producer writes the trace before the state becomes 3, so it is read only then.
    const done = @atomicLoad(u8, &sync_state.state, .acquire) == 3;
    ret.* = try t.heap.init_str(if (done) sync_state.panic_trace() orelse "" else "");
    return C.RetOk;
}

pub fn future_drop(t: *cy.Thread) !C.Ret {
    _ = t.ret(void);
    const sync_state = t.param(?*cy.sync.FutureSyncState) orelse return C.RetOk;
    t.c.vm.worker_pool.dropFuture(sync_state);
    // The owner is done with the state.
    t.c.vm.releaseSharedState(sync_state);
    return C.RetOk;
}

/// `@in_fiber()`: whether a wait of a standard module here suspends a fiber. There are two exceptions in a fiber:
/// - Inside a host call that the fiber made, because the C frame of the call cannot be suspended.
/// - In a fiber that is cancelled. It does not wait, so a `@deinit` that runs a command or a request to clean up would
///   end at the `await`. Instead, the call blocks the thread until the call is done.
pub fn in_fiber(t: *cy.Thread) !C.Ret {
    const ret = t.ret(bool);
    // A map that runs a key's `hash` cannot let the fiber suspend (`vm.h` `no_suspend`), so a wait blocks the thread
    // there, as in a host call.
    ret.* = if (t.c.cur_fiber) |fiber| fiber.host_depth == t.c.host_depth and fiber.no_suspend == t.c.no_suspend and
        !fiber.cancelled else false;
    return C.RetOk;
}

/// `@offload_blocking()`: whether a blocking call of a standard module (`os.cmd`, `http`) runs on a thread of the
/// pool so that only the fiber waits. That is so in a fiber (`@in_fiber`), except in the entry fiber of a scope's
/// thread. That fiber is the only work of its thread, and a call handed to the pool would outlive a cancel of the
/// thread. There the call runs on the thread and ends before the cancel.
pub fn offload_blocking(t: *cy.Thread) !C.Ret {
    const ret = t.ret(bool);
    const fiber = t.c.cur_fiber orelse {
        ret.* = false;
        return C.RetOk;
    };
    const entry = if (ScopeQueue.of(fiber)) |q| q.entry_state != null else false;
    ret.* = fiber.host_depth == t.c.host_depth and fiber.no_suspend == t.c.no_suspend and !fiber.cancelled and !entry;
    return C.RetOk;
}

/// `@mono_ns()`: nanoseconds of the monotonic clock.
pub fn mono_ns(t: *cy.Thread) !C.Ret {
    const ret = t.ret(i64);
    ret.* = cy.fiber_wait.nowNs();
    return C.RetOk;
}

/// `@timer_add(fut, ns)`: completes the future after `ns` nanoseconds (`fiber_wait.addTimer`).
pub fn timer_add(t: *cy.Thread) !C.Ret {
    _ = t.ret(void);
    const future = t.param(*cy.heap.FutureValue);
    const ns = t.param(i64);
    try cy.fiber_wait.addTimer(t, future, ns);
    return C.RetOk;
}

/// `@fd_wake(fd)`: wakes the waits for the socket `fd`, which is closed (`fiber_wait.wakeFd`).
pub fn fd_wake(t: *cy.Thread) !C.Ret {
    _ = t.ret(void);
    cy.fiber_wait.wakeFd(t, t.param(i64));
    return C.RetOk;
}

/// `@fd_wait(fut, fd, events)`: completes `fut` when the socket is ready (`fiber_wait.addFdWait`).
pub fn fd_wait(t: *cy.Thread) !C.Ret {
    _ = t.ret(void);
    const future = t.param(*cy.heap.FutureValue);
    const fd = t.param(i64);
    const events = t.param(i64);
    try cy.fiber_wait.addFdWait(t, future, fd, @truncate(events));
    return C.RetOk;
}

/// `@timer_forget(fut)`: takes out the timer of a future (`time.after`) that is freed before the timer fired.
pub fn timer_forget(t: *cy.Thread) !C.Ret {
    _ = t.ret(void);
    cy.fiber_wait.forgetTimer(t, t.param(*cy.heap.FutureValue));
    return C.RetOk;
}

pub fn await_(c: *cy.Chunk, ctx: *cy.BuiltinContext, out: *sema.ExprResult) !void {
    const fut = try c.semaExpr(ctx.args[0], .{});
    try sema_call.checkScriptSite(c, null, ctx.node);
    const stmt = try c.ir.pushStmt(.await_, ctx.node, .{ .expr = fut.ir });
    try sema_call.semaCancelPad(c, @intFromPtr(stmt), ctx.node);
    out.* = try c.semaVoid(ctx.node);
}

/// `Future.wait_any`: the index of the first future that is done, or -1 when the wait was interrupted (the caller
/// loops, and the loop's checkpoint stops the eval).
/// When no future is done and none belongs to a spawned thread, only the host can complete one. The eval is then
/// suspended (`CL_AWAIT`), and a resume calls this function again with the same arguments.
pub fn await_any(t: *cy.Thread) anyerror!C.Ret {
    const ret = t.ret(i64);
    const base = t.param(?[*]const *cy.heap.FutureValue);
    const len: usize = @intCast(t.param(i64));
    if (len == 0) {
        return t.ret_panic("There are no futures to wait for.");
    }
    var futures = base.?[0..len];
    if (t.c.cur_fiber) |fiber| {
        if (fiber.await_owned) {
            // The call runs again after the fiber was suspended in it. The caller's list was only borrowed and can
            // be gone by now. The fiber's copy has the same futures in the same order.
            futures = fiberFutures(fiber);
        }
    }
    const pool = &t.c.vm.worker_pool;
    while (true) {
        const epoch = pool.progressEpoch();
        cy.fiber_wait.fireTimers(t);
        var has_shared = false;
        for (futures, 0..) |future, i| {
            // 2: done. 3 and 4: the thread failed or was stopped, which the `await` of that future reports.
            if (cy.vm.futureDone(future)) {
                if (t.c.cur_fiber) |fiber| {
                    if (fiber.await_owned) fiberClearAwait(t, fiber);
                }
                ret.* = @intCast(i);
                return C.RetOk;
            }
            if (future.shared_state != null) has_shared = true;
        }
        if (t.c.cur_fiber) |fiber| {
            // A fiber gives control back instead of waiting. The call runs again at the next `resume`.
            if (fiber.host_depth != t.c.host_depth) {
                return t.ret_panic("Cannot await across a host call.");
            }
            if (fiber.no_suspend != t.c.no_suspend) {
                return t.ret_panic(noSuspendAwaitMsg(t, fiber));
            }
            if (fiber.await_owned) {
                return vmc.RET_FIBER_AWAIT;
            }
            // The fiber keeps its own copy with a reference to each future. The caller's list is only borrowed:
            // another context can change or free it while this fiber is suspended, and `Fiber.wait_ready` and
            // `Fiber.waiting` read the futures from outside of the fiber.
            const owned = try t.alloc.dupe(*cy.heap.FutureValue, futures);
            for (owned) |future| {
                t.heap.retain(Value.initPtr(future));
            }
            fiber.await_ptr = @ptrCast(owned.ptr);
            fiber.await_len = owned.len;
            fiber.await_owned = true;
            return vmc.RET_FIBER_AWAIT;
        }
        if (!has_shared) {
            if (cy.fiber_wait.sleepsForTimers(t, futures)) {
                // Only time can wake the wait: the thread sleeps until the next timer.
                if (@atomicLoad(u8, t.c.interrupt, .acquire) != 0) {
                    ret.* = -1;
                    return C.RetOk;
                }
                cy.fiber_wait.waitTimer(t, epoch);
                continue;
            }
            if (!cy.vm.canSuspendEval(t)) return C.RetInterrupt;
            try setHostPending(t, futures);
            return vmc.RET_AWAIT;
        }
        // A spawned thread will complete one of them. Wait like `await` does.
        if (@atomicLoad(u8, t.c.interrupt, .acquire) != 0) {
            ret.* = -1;
            return C.RetOk;
        }
        // If this thread ran a queued task, it would not look at the timers until the task ends. So with a timer in
        // the list (`time.await_timeout`), it leaves the tasks to the workers and only waits.
        var has_timer = false;
        for (futures) |future| {
            if (!future.completed and cy.fiber_wait.isTimer(t, future)) has_timer = true;
        }
        const can_help = !has_timer and !cy.fiber_wait.needsThread(t);
        // Run the task of the future on this thread only when the list has no other future. With more, another one can
        // be done first, and the task can wait for what this thread does then.
        if (can_help and futures.len == 1 and pool.runTaskOf(futures[0].shared_state.?)) continue;
        waitForThreads(t, epoch, can_help);
    }
}

pub fn notifyFutureComplete(t: *cy.Thread) anyerror!C.Ret {
    _ = t.ret(void);
    const future = t.param(*cy.heap.FutureValue);

    try completeFuture(t, .{ .inner = future });
    cy.fiber_wait.wakeFuture(t, future);
    return C.RetOk;
}

pub fn symbol_name(t: *cy.Thread) !C.Ret {
    const ret = t.ret(cy.heap.Str);
    const sym = t.param(u64);
    ret.* = try t.heap.init_str(t.heap.getSymbolName(sym));
    return C.RetOk;
}

/// REPL: records where the hidden `_main_res` local lives so `VM.eval` can copy it after the run.
pub fn mainResult(t: *cy.Thread) !C.Ret {
    _ = t.ret(void);
    const type_id = t.param(i64);
    const val = t.param([*]Value);
    const borrowed = t.param(bool);
    const val_t = t.heap.getType(@intCast(type_id));
    t.c.vm.compiler.main_res = .{
        .val_t = val_t,
        .stack_off = @divExact(@intFromPtr(val) - @intFromPtr(t.c.stack_ptr), @sizeOf(Value)),
        .reg_size = (val_t.size() + 7) >> 3,
        .borrowed = borrowed,
    };
    return C.RetOk;
}

/// Drops the save of a main local that the program moved. The value has another owner now, so only the bookkeeping
/// is freed.
pub fn untrackMainLocal(t: *cy.Thread) !C.Ret {
    _ = t.ret(void);
    const name_s = t.param(cy.heap.Str);
    const vm = t.c.vm;
    const removed = vm.env_local_saves_map.fetchRemove(name_s.slice()) orelse return C.RetOk;
    vm.env_local_saves.orderedRemove(removed.value).deinit(t.alloc);
    try vm.compiler.noteMovedMainLocal(name_s.slice());
    var iter = vm.env_local_saves_map.valueIterator();
    while (iter.next()) |idx| {
        if (idx.* > removed.value) idx.* -= 1;
    }
    return C.RetOk;
}

pub fn trackMainLocal(t: *cy.Thread) !C.Ret {
    _ = t.ret(void);
    const name_s = t.param(cy.heap.Str);
    const name = name_s.slice();
    const type_id = t.param(i64);
    const val = t.param([*]Value);
    const val_t = t.heap.getType(@intCast(type_id));
    const save: cy.vm.LocalSave = .{
        .name = try t.alloc.dupe(u8, name),
        .val_t = val_t,
        .stack_off = @divExact(@intFromPtr(val) - @intFromPtr(t.c.stack_ptr), @sizeOf(Value)),
        .reg_size = (val_t.size() + 7) >> 3,
    };
    errdefer t.alloc.free(save.name);
    try t.c.vm.env_local_saves.ensureUnusedCapacity(t.alloc, 1);
    const res = try t.c.vm.env_local_saves_map.getOrPut(t.alloc, name);
    t.c.vm.compiler.forgetMovedMainLocal(name);
    if (!res.found_existing) {
        res.key_ptr.* = save.name;
        res.value_ptr.* = t.c.vm.env_local_saves.items.len;
        t.c.vm.env_local_saves.appendAssumeCapacity(save);
    } else {
        // A restored or redeclared local replaces the previous save. Its value was already moved
        // into the local, so only the copy is freed.
        res.key_ptr.* = save.name;
        t.c.vm.env_local_saves.items[res.value_ptr.*].deinit(t.alloc);
        t.c.vm.env_local_saves.items[res.value_ptr.*] = save;
    }
    return C.RetOk;
}

pub fn memset(t: *cy.Thread) !C.Ret {
    _ = t.ret(void);
    const dst = t.param([*]u8);
    const val = t.param([*]u8);
    const val_len: usize = @intCast(t.param(u64));
    const n: usize = @intCast(t.param(u64));
    switch (val_len) {
        1 => @memset(dst[0..n], val[0]),
        // An element of a known size is stored without a call for each.
        inline 2, 4, 8 => |size| {
            const Elem = [size]u8;
            const elems: [*]Elem = @ptrCast(dst);
            @memset(elems[0..n], val[0..size].*);
        },
        else => for (0..n) |i| {
            @memcpy(dst[i*val_len..(i+1)*val_len], val[0..val_len]);
        },
    }
    return C.RetOk;
}

pub fn memcpy(t: *cy.Thread) !C.Ret {
    _ = t.ret(void);
    const dst = t.param([*]u8);
    const src = t.param([*]u8);
    const len: usize = @intCast(t.param(u64));
    if (len == 0) {
        return C.RetOk;
    }
    @memcpy(dst[0..len], src[0..len]);
    return C.RetOk;
}

pub fn ref_addr(t: *cy.Thread) !C.Ret {
    const ret = t.ret(u64);
    const ref = t.param(*anyopaque);
    ret.* = @intFromPtr(ref);
    return C.RetOk;
}

pub fn new_thread(t: *cy.Thread) !C.Ret {
    const ret = t.ret(*cy.Thread);
    if (t.c.vm.config.deny_spawn) {
        // The compiler rejects `spawn` in a script (`deny_spawn`). This stops a call that got past the compiler.
        return t.ret_panic("`spawn` is not allowed. The host disabled threads (`deny_spawn`).");
    }
    var thread = try t.alloc.create(cy.Thread);
    errdefer t.alloc.destroy(thread);
    const id = t.c.vm.next_thread_id;
    try thread.init(id, t.alloc, t.c.vm);
    errdefer thread.deinit(false);
    // Until `@start_thread`, the thread goes with this thread when a panic or a stop comes first (N-125).
    try t.unstarted.append(t.alloc, thread);
    // The host's interrupt, fuel limit and stack limit reach spawned threads too.
    thread.c.interrupt = t.c.vm.main_thread.c.interrupt;
    thread.c.fuel_limit = t.c.vm.main_thread.c.fuel_limit;
    thread.c.stack_limit = t.c.vm.main_thread.c.stack_limit;
    thread.resetFuel();
    t.c.vm.next_thread_id += 1;
    ret.* = thread;
    return C.RetOk;
}

pub fn memmove(t: *cy.Thread) !C.Ret {
    _ = t.ret(void);
    const dst = t.param([*]u8);
    const src = t.param([*]u8);
    const len: usize = @intCast(t.param(u64));
    @memmove(dst[0..len], src[0..len]);
    return C.RetOk;
}

/// Creates a `RawBuffer` or `StrBuffer` with its length set. The VM can stop right after a host call returns, and the
/// sweep of that stop sizes a buffer by its length. If the script set the length a statement later, the sweep could
/// read an undefined length.
pub fn new_buffer_undef(t: *cy.Thread) !C.Ret {
    const ret = t.ret(*cy.HeapObject);
    const type_id: cy.TypeId = @intCast(t.param(i64));
    // More than the address space of a 32-bit target.
    const size = std.math.cast(usize, t.param(u64)) orelse return error.OutOfMemory;
    const len = t.param(i64);
    ret.* = try newBufferUndef(&t.heap, type_id, size, len);
    return C.RetOk;
}

/// Like `new_buffer_undef`, but in the heap of another thread.
pub fn new_buffer_undef2(t: *cy.Thread) !C.Ret {
    const ret = t.ret(*cy.HeapObject);
    const thread = t.param(*cy.Thread);
    const type_id: cy.TypeId = @intCast(t.param(i64));
    // More than the address space of a 32-bit target.
    const size = std.math.cast(usize, t.param(u64)) orelse return error.OutOfMemory;
    const len = t.param(i64);
    const obj = try newBufferUndef(&thread.heap, type_id, size, len);
    errdefer thread.heap.freeObject(obj, size);
    try t.send_memo.addForeign(t, thread, obj);
    ret.* = obj;
    return C.RetOk;
}

fn newBufferUndef(heap: *cy.Heap, type_id: cy.TypeId, size: usize, len: i64) !*cy.HeapObject {
    const obj = try heap.new_object_undef(type_id, size);
    obj.raw_buffer.len = @bitCast(len);
    return obj;
}

pub fn alloc(t: *cy.Thread) !C.Ret {
    const ret = t.ret(?[*]align(8) u8);
    const size: usize = @intCast(t.param(i64));
    if (size == 0) {
        ret.* = null;
        return C.RetOk;
    }
    const ptr = try t.heap.new_byte_buffer(size);
    ret.* = ptr;
    return C.RetOk;
}

/// `@alloc_in(thread, len)`: like `alloc_`, but in the heap of `thread`, which frees the memory (`@send`).
pub fn alloc_in(t: *cy.Thread) !C.Ret {
    const ret = t.ret(?[*]align(8) u8);
    const thread = t.param(*cy.Thread);
    const size: usize = @intCast(t.param(i64));
    if (size == 0) {
        ret.* = null;
        return C.RetOk;
    }
    ret.* = try thread.heap.new_byte_buffer(size);
    return C.RetOk;
}

/// `@new_box_in(thread, type_id, size)`: a box object in the heap of `thread`, its payload zeroed. A `@send` makes the
/// copy of a box `^T` with it (`send_memo.zig`). The payload is zero until `@send` fills it, so a panic before then
/// leaves no undefined field behind.
pub fn new_box_in(t: *cy.Thread) !C.Ret {
    const ret = t.ret(*cy.HeapObject);
    const thread = t.param(*cy.Thread);
    const type_id: cy.TypeId = @intCast(t.param(i64));
    const size: usize = @intCast(t.param(i64));
    const obj = try thread.heap.new_object_undef(type_id, size);
    @memset(@as([*]u8, @ptrCast(obj))[0..size], 0);
    errdefer thread.heap.freeObject(obj, size);
    try t.send_memo.addForeign(t, thread, obj);
    ret.* = obj;
    return C.RetOk;
}

/// `@new_func_in(thread, src, slots)`: a new function object in the heap of `thread` like `src`, which runs the same
/// code (`docs/decisions/project_closure_send.md`). A closure gets the copies of its captured values in `slots`, whose
/// references it takes over.
pub fn new_func_in(t: *cy.Thread) !C.Ret {
    const ret = t.ret(*cy.HeapObject);
    const thread = t.param(*cy.Thread);
    const src = t.param(*cy.HeapObject);
    const slots = t.param(?[*]const cy.Value);
    const type_id = src.getTypeId();
    var obj: *cy.HeapObject = undefined;
    var size: usize = 24;
    switch (src.func.kind) {
        .bc, .host => {
            obj = try thread.heap.allocPoolObject(type_id);
            obj.func = src.func;
        },
        .closure => {
            const n = src.func.data.closure.numCaptured;
            size = 24 + @as(usize, n) * 8;
            obj = if (n <= 1) try thread.heap.allocPoolObject(type_id) else try thread.heap.allocBigObject(type_id, (3 + @as(usize, n)) * @sizeOf(cy.Value));
            obj.func = .{
                .kind = .closure,
                .data = .{ .closure = .{
                    .pc = src.func.data.closure.pc,
                    .numCaptured = n,
                    .owned = 0,
                    .firstCapturedVal = undefined,
                } },
            };
            const vals = obj.func.getCapturedValuesPtr();
            for (0..n) |i| vals[i] = slots.?[i];
        },
        .pinned_closure => return t.ret_panic("A closure that holds a borrow cannot be sent."),
    }
    errdefer thread.heap.freeObject(obj, size);
    try t.send_memo.addForeign(t, thread, obj);
    ret.* = obj;
    return C.RetOk;
}

/// `@retain_in(thread, obj)`: retains an object of the heap of `thread`, which may not be the running thread.
pub fn retain_in(t: *cy.Thread) !C.Ret {
    _ = t.ret(void);
    const thread = t.param(*cy.Thread);
    const obj = t.param(*cy.HeapObject);
    thread.heap.retainObject(obj);
    return C.RetOk;
}

/// `@send_enter(dst)`: starts a transfer of `spawn` to `dst` on the running thread (`send_memo.zig`).
pub fn send_enter(t: *cy.Thread) !C.Ret {
    _ = t.ret(void);
    const dst = t.param(*cy.Thread);
    try t.send_memo.enter(t, dst);
    return C.RetOk;
}

/// `@send_check(dst)`: panics unless the running thread is in a transfer to `dst`.
pub fn send_check(t: *cy.Thread) !C.Ret {
    _ = t.ret(void);
    const dst = t.param(*cy.Thread);
    const cur = t.send_memo.dst() orelse {
        return t.ret_panic("`Thread.send` is called outside of a `@send` that `spawn` runs.");
    };
    if (cur != dst) {
        return t.ret_panic("`Thread.send` is called with a thread that the running `@send` does not send to.");
    }
    return C.RetOk;
}

/// `@send_verify_begin()`: the end of the current transfer checks the copies (`project_send_verify.md`).
pub fn send_verify_begin(t: *cy.Thread) !C.Ret {
    _ = t.ret(void);
    t.send_memo.verifyBegin();
    return C.RetOk;
}

/// `@send_result_compare()`: the copy of the result is made, and the next walk of the original compares (N-303).
pub fn send_result_compare(t: *cy.Thread) !C.Ret {
    _ = t.ret(void);
    t.send_memo.compareSource(t.alloc);
    return C.RetOk;
}

/// `@send_result_from(state)`: the current transfer is the result of the finished thread of `state`, and the next walk
/// of the original records what it reaches (N-303).
pub fn send_result_from(t: *cy.Thread) !C.Ret {
    _ = t.ret(void);
    const sync_state = t.param(*cy.sync.FutureSyncState);
    const src: *cy.Thread = @ptrCast(@alignCast(sync_state.thread orelse return C.RetOk));
    t.send_memo.setSource(src);
    return C.RetOk;
}

/// `@send_verify_result_end(state)`: panics when a `@send` of the program kept or changed a value of the finished
/// thread. This thread may hold its objects then, so the finished thread is not freed with its future but abandoned
/// until the VM ends (`VM.freeAbandonedThreads`).
pub fn send_verify_result_end(t: *cy.Thread) !C.Ret {
    _ = t.ret(void);
    const sync_state = t.param(*cy.sync.FutureSyncState);
    if (t.send_memo.verifyEnd(t.alloc) == .ok) return C.RetOk;
    if (sync_state.thread) |ptr| {
        const src: *cy.Thread = @ptrCast(@alignCast(ptr));
        // Without the entry the thread would be freed with its future while this thread holds its objects.
        t.c.vm.addAbandonedThread(src) catch cy.fatal();
        // The bytes of the result go now. The objects that they reach go with the finished thread.
        if (sync_state.result) |bytes| t.c.vm.worker_pool.alloc.free(bytes[0..sync_state.result_len]);
        sync_state.thread = null;
        sync_state.result = null;
        sync_state.result_len = 0;
        // Received: neither the future nor the VM frees the thread now (`Pool.dropFuture`).
        @atomicStore(u8, &sync_state.state, 5, .release);
    }
    return t.ret_panic("A `@send` of a result kept or changed a value of the spawned thread. Send each part with " ++
        "`dst.send`, and change only the copy.");
}

/// `@send_mark(obj)`: counts a reference to the heap object `obj` in the value that the transfer sends. Returns
/// whether `obj` is a copy of the transfer that is seen for the first time, whose payload is to be counted too.
pub fn send_mark(t: *cy.Thread) !C.Ret {
    const ret = t.ret(bool);
    const obj = t.param(*cy.HeapObject);
    ret.* = try t.send_memo.mark(t.alloc, obj);
    return C.RetOk;
}

/// `@send_mark_buf(ptr)`: checks that the byte buffer `ptr` of the value that the transfer sends is a copy.
pub fn send_mark_buf(t: *cy.Thread) !C.Ret {
    _ = t.ret(void);
    const ptr = t.param(?[*]align(8) u8) orelse return C.RetOk;
    try t.send_memo.markBuffer(t.alloc, ptr);
    return C.RetOk;
}

/// `@send_verify_end()`: panics when a `@send` kept a copy outside of the value that it returned, or put a value of
/// this thread in it. The thread that the transfer sends to is then abandoned (`Thread.abandonSendTarget`).
pub fn send_verify_end(t: *cy.Thread) !C.Ret {
    _ = t.ret(void);
    const verdict = t.send_memo.verifyEnd(t.alloc);
    if (verdict == .ok) return C.RetOk;
    try t.abandonSendTarget();
    return t.ret_panic(switch (verdict) {
        .escaped => "A `@send` kept a copy that it made for the new thread outside of the value that it returns.",
        .mixed => "A `@send` put a value of this thread into the value that it returns. Send each part with `dst.send`.",
        .ok, .changed => unreachable,
    });
}

/// `@send_exit()`: ends the transfer that `@send_enter` started last.
pub fn send_exit(t: *cy.Thread) !C.Ret {
    _ = t.ret(void);
    t.send_memo.exit(t);
    return C.RetOk;
}

/// `@send_depth()`: the number of transfers that the running thread is in.
pub fn send_depth(t: *cy.Thread) !C.Ret {
    const ret = t.ret(i64);
    ret.* = @intCast(t.send_memo.depth());
    return C.RetOk;
}

/// `@send_memo_get(obj, type_id)`: the copy that the current transfer made of the box object `obj`, or none.
pub fn send_memo_get(t: *cy.Thread) !C.Ret {
    const ret = t.ret(?*cy.HeapObject);
    const obj = t.param(*cy.HeapObject);
    const type_id: cy.TypeId = @intCast(t.param(i64));
    ret.* = t.send_memo.get(obj, type_id);
    return C.RetOk;
}

/// `@send_memo_put(obj, copy, type_id)`: records `copy` as the copy of `obj` in the current transfer.
pub fn send_memo_put(t: *cy.Thread) !C.Ret {
    _ = t.ret(void);
    const obj = t.param(*cy.HeapObject);
    const copy = t.param(*cy.HeapObject);
    const type_id: cy.TypeId = @intCast(t.param(i64));
    try t.send_memo.put(t.alloc, obj, copy, type_id);
    return C.RetOk;
}

pub fn free(t: *cy.Thread) anyerror!C.Ret {
    _ = t.ret(void);
    const ptr = t.param(?[*]align(8) u8);
    t.heap.free_byte_buffer(ptr);
    return C.RetOk;
}

fn arrayConcat(t: *cy.Thread) callconv(.c) Value {
    const slice = t.getArray(0);
    const rslice = t.getArray(1);
    return t.heap.allocArrayConcat(slice, rslice) catch fatal();
}

pub fn intAsIndex(i: i64, len: usize) !usize {
    if (i < 0) {
        return error.OutOfBounds;
    }
    const u: u64 = @bitCast(i);
    if (u >= len) {
        return error.OutOfBounds;
    }
    return @intCast(i);
}

fn arrayInsert(t: *cy.Thread) anyerror!Value {
    const slice = t.getArray(0);
    const idx = try intAsIndex(t.getInt(1), slice.len+1);
    const insert = t.getArray(2);
    const new = t.heap.allocUnsetArrayObject(slice.len + insert.len) catch cy.fatal();
    const buf = new.array.getMutSlice();
    @memcpy(buf[0..idx], slice[0..idx]);
    @memcpy(buf[idx..idx+insert.len], insert);
    @memcpy(buf[idx+insert.len..], slice[idx..]);
    return Value.initNoCycPtr(new);
}

fn FuncSig_ret(c: *cy.Chunk, ctx: *cy.ConstEvalContext) !cy.TypeValue {
    const sig = ctx.args[0].asPtr(*cy.FuncSig);
    return cy.TypeValue.init(c.sema.type_t, Value.initPtr(sig.ret));
}

fn FuncSig_num_params(c: *cy.Chunk, ctx: *cy.ConstEvalContext) !cy.TypeValue {
    const sig = ctx.args[0].asPtr(*cy.FuncSig);
    return cy.TypeValue.init(c.sema.i64_t, Value.initInt(@intCast(sig.numParams())));
}

fn FuncSig_param_at(c: *cy.Chunk, ctx: *cy.ConstEvalContext) !cy.TypeValue {
    const sig = ctx.args[0].asPtr(*cy.FuncSig);
    const idx = ctx.args[1].asInt();

    if (idx < 0 and idx >= sig.numParams()) {
        return c.reportError("Out of bounds.", ctx.node);
    }

    const param_t = ctx.func.sig.ret;
    const param = try c.heap.newInstance(param_t, &.{
        field_init("type", cy.Value.initPtr(sig.params_ptr[@intCast(idx)].get_type())),
    });
    return cy.TypeValue.init(param_t, param);
}

const field_init = cy.heap.field_init;

fn Vector_ct_repeat(c: *cy.Chunk, ctx: *cy.ConstEvalContext) !cy.TypeValue {
    const array_t = ctx.func.parent.parent.?.cast(.type).type.cast(.vector);
    const repeat: usize = @intCast(ctx.func.instance.?.params[0].asInt());
    const self = ctx.args[0];

    const new_arr_t = ctx.func.sig.ret;
    const new_arr = try c.heap.new_object_undef(new_arr_t.id(), new_arr_t.size());
    const dst: [*]u8 = @ptrCast(new_arr);
    for (0..repeat) |i| {
        try c.heap.copyValueTo2(&array_t.base, dst + i * array_t.size, self);
    }
    return cy.TypeValue.init(new_arr_t, Value.initPtr(new_arr));
}

pub fn scope_ptr_to_borrow_eval(c: *cy.Chunk, cx: *cy.BuiltinContext) !cy.TypeValue {
    const scope_param = try cte.evalCheck(c, cx.args[0], c.sema.eval_str_t);
    defer c.heap.release(scope_param.value);
    const param_name = scope_param.value.as_eval_str();
    _ = param_name;
    const ptrv = try cte.eval_check_template(c, cx.args[1], c.sema.ptr_tmpl);
    const borrow_t = try sema.getBorrowType(c, ptrv.type.cast(.pointer).child_t);
    const ptr = ptrv.value.asPtr(*anyopaque);
    return cy.TypeValue.init(borrow_t, Value.initPtr(ptr));
}

fn scope_ptr_to_borrow(c: *cy.Chunk, ctx: *cy.BuiltinContext, out: *sema.ExprResult) !void {
    const scope_param = try cte.evalCheck(c, ctx.args[0], c.sema.eval_str_t);
    defer c.heap.release(scope_param.value);
    const param_name = scope_param.value.as_eval_str();

    const res = c.proc().var_cache_entries.get(param_name) orelse {
        return c.reportErrorFmt("Expected the parameter `{}`.", &.{v(param_name)}, ctx.node);
    };
    const ptr = try c.sema_expr_cstr_template(ctx.args[1], c.sema.ptr_tmpl);
    const borrow_t = try sema.getBorrowType(c, ptr.type.cast(.pointer).child_t);

    out.* = try sema_expr.semaBitcast(c, ptr, borrow_t, ctx.node);
    out.*.data.value.parent_local = res.data.local.varId;
}

pub fn scope_ptr_to_ex_borrow_eval(c: *cy.Chunk, cx: *cy.BuiltinContext) !cy.TypeValue {
    const scope_param = try cte.evalCheck(c, cx.args[0], c.sema.eval_str_t);
    defer c.heap.release(scope_param.value);
    const ptrv = try cte.eval_check_template(c, cx.args[1], c.sema.ptr_tmpl);
    const ex_borrow_t = try sema.get_ex_borrow_type(c, ptrv.type.cast(.pointer).child_t);
    return cy.TypeValue.init(ex_borrow_t, Value.initPtr(ptrv.value.asPtr(*anyopaque)));
}

/// `@scope_ptr_to_borrow` for an exclusive borrow: the pointer becomes a `&&T` that borrows from the `scope`
/// parameter, as `HashMap.get_or_put` returns.
fn scope_ptr_to_ex_borrow(c: *cy.Chunk, ctx: *cy.BuiltinContext, out: *sema.ExprResult) !void {
    const scope_param = try cte.evalCheck(c, ctx.args[0], c.sema.eval_str_t);
    defer c.heap.release(scope_param.value);
    const param_name = scope_param.value.as_eval_str();

    const res = c.proc().var_cache_entries.get(param_name) orelse {
        return c.reportErrorFmt("Expected the parameter `{}`.", &.{v(param_name)}, ctx.node);
    };
    const ptr = try c.sema_expr_cstr_template(ctx.args[1], c.sema.ptr_tmpl);
    const ex_borrow_t = try sema.get_ex_borrow_type(c, ptr.type.cast(.pointer).child_t);

    out.* = try sema_expr.semaBitcast(c, ptr, ex_borrow_t, ctx.node);
    out.*.data.value.parent_local = res.data.local.varId;
}

fn str_parse_dec(t: *cy.Thread) callconv(.c) C.Ret {
    const ret = t.ret(i64);
    const s = t.param(*cy.heap.Str).slice();
    const out = t.param(*i64);
    ret.* = parseDec(s, out);
    return C.RetOk;
}

/// The result of `str_parse_dec`: 0 and the value in `out`, 1 for a byte that is not a digit, 2 for overflow.
fn parseDec(s: []const u8, out: *i64) i64 {
    var start: usize = 0;
    var neg = false;
    if (s.len > 0 and (s[0] == '-' or s[0] == '+')) {
        neg = s[0] == '-';
        start = 1;
    }
    if (start == s.len) return 1;
    for (s[start..]) |b| {
        if (b < '0' or b > '9') return 1;
    }
    // Accumulates as a negative number so that the minimum fits, as `Int[]::parse` does.
    var res: i64 = 0;
    for (s[start..]) |b| {
        const mul = @mulWithOverflow(res, 10);
        if (mul[1] != 0) return 2;
        const sub = @subWithOverflow(mul[0], @as(i64, b - '0'));
        if (sub[1] != 0) return 2;
        res = sub[0];
    }
    if (!neg) {
        if (res == std.math.minInt(i64)) return 2;
        res = -res;
    }
    out.* = res;
    return 0;
}

test "parseDec" {
    var got: i64 = 0;
    try std.testing.expectEqual(@as(i64, 0), parseDec("12345", &got));
    try std.testing.expectEqual(@as(i64, 12345), got);
    try std.testing.expectEqual(@as(i64, 0), parseDec("-9223372036854775808", &got));
    try std.testing.expectEqual(std.math.minInt(i64), got);
    try std.testing.expectEqual(@as(i64, 2), parseDec("9223372036854775808", &got));
    try std.testing.expectEqual(@as(i64, 0), parseDec("+007", &got));
    try std.testing.expectEqual(@as(i64, 7), got);
    try std.testing.expectEqual(@as(i64, 1), parseDec("", &got));
    try std.testing.expectEqual(@as(i64, 1), parseDec("-", &got));
    try std.testing.expectEqual(@as(i64, 1), parseDec("1_000", &got));
    // A bad byte after an overflowing run of digits is still an invalid character.
    try std.testing.expectEqual(@as(i64, 1), parseDec("99999999999999999999x", &got));
}

fn str_byteAt(t: *cy.Thread) anyerror!C.Ret {
    const ret = t.ret(u8);
    const slice = t.param(*cy.heap.Str).slice();
    const idx = t.param(i64);

    if (idx < 0 or idx >= slice.len) return error.OutOfBounds;
    ret.* = slice[@intCast(idx)];
    return C.RetOk;
}

const Endian = enum {
    little,
    big,
};

fn Wyhash_hash(t: *cy.Thread) !C.Ret {
    const ret = t.ret(i64);
    const seed: u64 = @bitCast(t.param(i64));
    const input = t.param(cy.heap.Span).items(u8);
    ret.* = @bitCast(wyhash32(seed, input));
    return C.RetOk;
}

fn Wyhash_rounds(t: *cy.Thread) !C.Ret {
    const ret = t.ret(i64);
    const state = t.param([*]u64);
    const input = t.param(cy.heap.Span).items(u8);
    var i: usize = 0;
    while (i + 48 < input.len) : (i += 48) {
        wyRound(state[0..3], input, i);
    }
    ret.* = @intCast(i);
    return C.RetOk;
}

inline fn wyRound(state: *[3]u64, input: []const u8, i: usize) void {
    inline for (0..3) |k| {
        const ra = wyRead64(input, i + 16 * k);
        const rb = wyRead64(input, i + 16 * k + 8);
        state[k] = wyMix(ra ^ wy_secret[k + 1], rb ^ state[k]);
    }
}

/// Same 32-bit mum variant as `Wyhash` in core.cy (`WYHASH_32BIT_MUM`), not `std.hash.Wyhash`.
const wy_secret = [4]u64{ 0xa0761d6478bd642f, 0xe7037ed1a0b428db, 0x8ebc6af09c88c6e3, 0x589965cc75374cc3 };

inline fn wyMum32(a: *u64, b: *u64) void {
    const hh = (a.* >> 32) *% (b.* >> 32);
    const hl = (a.* >> 32) *% (b.* & 0xffffffff);
    const lh = (a.* & 0xffffffff) *% (b.* >> 32);
    const ll = (a.* & 0xffffffff) *% (b.* & 0xffffffff);
    a.* = std.math.rotr(u64, hl, 32) ^ hh;
    b.* = std.math.rotr(u64, lh, 32) ^ ll;
}

inline fn wyMix(a_: u64, b_: u64) u64 {
    var a = a_;
    var b = b_;
    wyMum32(&a, &b);
    return a ^ b;
}

inline fn wyRead64(s: []const u8, i: usize) u64 {
    return std.mem.readInt(u64, s[i..][0..8], .little);
}

inline fn wyRead32(s: []const u8, i: usize) u64 {
    return std.mem.readInt(u32, s[i..][0..4], .little);
}

pub fn wyhash32(seed: u64, input: []const u8) u64 {
    const s0 = seed ^ wyMix(seed ^ wy_secret[0], wy_secret[1]);
    var state = [3]u64{ s0, s0, s0 };
    var a: u64 = 0;
    var b: u64 = 0;
    if (input.len <= 16) {
        if (input.len >= 4) {
            const end = input.len - 4;
            const quarter = (input.len >> 3) << 2;
            a = (wyRead32(input, 0) << 32) | wyRead32(input, quarter);
            b = (wyRead32(input, end) << 32) | wyRead32(input, end - quarter);
        } else if (input.len > 0) {
            a = (@as(u64, input[0]) << 16) | (@as(u64, input[input.len >> 1]) << 8) | input[input.len - 1];
        }
    } else {
        var i: usize = 0;
        if (input.len >= 48) {
            while (i + 48 < input.len) : (i += 48) {
                wyRound(&state, input, i);
            }
            state[0] ^= state[1] ^ state[2];
        }
        const rest = input[i..];
        var j: usize = 0;
        while (j + 16 < rest.len) : (j += 16) {
            state[0] = wyMix(wyRead64(rest, j) ^ wy_secret[1], wyRead64(rest, j + 8) ^ state[0]);
        }
        a = wyRead64(input, input.len - 16);
        b = wyRead64(input, input.len - 8);
    }
    a ^= wy_secret[1];
    b ^= state[0];
    wyMum32(&a, &b);
    return wyMix(a ^ wy_secret[0] ^ @as(u64, input.len), b ^ wy_secret[1]);
}

fn str_index_any_byte(t: *cy.Thread) !C.Ret {
    const ret = t.ret(cy.value.Option(i64));
    const slice = t.param(*cy.heap.Str).slice();
    const set = t.param(cy.heap.Span).items(u8);
    const setIsAscii = cy.string.isAstring(set);
    if (setIsAscii) {
        if (cy.string.indexOfAsciiSet(slice, set)) |idx| {
            ret.* = cy.value.Option(i64).some(@intCast(idx));
            return C.RetOk;
        }
    } else {
        // Slow check against every byte.
        var minIndex: ?usize = null;
        for (set) |byte| {
            // Only the bytes before the best hit so far need a search.
            const end = minIndex orelse slice.len;
            if (cy.string.indexOfChar(slice[0..end], byte)) |idx| {
                minIndex = idx;
            }
        }
        if (minIndex) |idx| {
            ret.* = cy.value.Option(i64).some(@intCast(idx));
            return C.RetOk;
        }
    }
    ret.* = cy.value.Option(i64).none();
    return C.RetOk;
}

fn str_index_byte(t: *cy.Thread) !C.Ret {
    const ret = t.ret(cy.value.Option(i64));
    const slice = t.param(*cy.heap.Str).slice();
    const byte = t.param(u8);
    if (cy.string.indexOfChar(slice, @intCast(byte))) |idx| {
        ret.* = cy.value.Option(i64).some(@intCast(idx));
        return C.RetOk;
    }
    ret.* = cy.value.Option(i64).none();
    return C.RetOk;
}

fn str_fmt_bytes(t: *cy.Thread) anyerror!C.Ret {
    const ret = t.ret(cy.heap.Str);
    const obj = t.param(*cy.HeapObject);
    const str = obj.string.slice();
    const kind = std.enums.fromInt(NumberFormat, t.param(i64)) orelse return error.InvalidEnumTag;
    if (kind == .asc) {
        var buf: std.ArrayList(u8) = .empty;
        defer buf.deinit(t.alloc);

        for (str) |byte| {
            if (byte < 0 or byte > 127) {
                return error.InvalidArgument;
            }
        }
        t.heap.retainObject(obj);
        ret.* = obj.string;
        return C.RetOk;
    } else {
        var base: u8 = undefined;
        var width: u8 = undefined;
        switch (kind) {
            .bin => {
                base = 2;
                width = 8;
            },
            .oct => {
                base = 8;
                width = 3;
            },
            .dec => {
                base = 10;
                width = 3;
            },
            .hex => {
                base = 16;
                width = 2;
            },
            else => return error.InvalidArgument,
        }

        var aw: std.Io.Writer.Allocating = .init(t.alloc);
        defer aw.deinit();
        for (str) |byte| {
            try aw.writer.printInt(byte, base, .lower, .{ .width = width, .fill = '0' });
        }
        ret.* = try t.heap.init_astr(aw.written());
        return C.RetOk;
    }
}

pub fn gen_next(c: *cy.Chunk, ctx: *cy.BuiltinContext, out: *sema.ExprResult) !void {
    var gen = try c.sema_expr_cstr_template(ctx.args[0], c.sema.generator_tmpl);
    gen = try sema_move.semaEnsureAddressable(c, gen, ctx.args[0]);

    const ptr_t = try sema.getPtrType(c, gen.type);
    const addr = try sema_expr.semaAddressOf(c, gen, ptr_t, ctx.args[0]);

    const fn_ptr_t = gen.type.cast(.struct_t).base.sym().instance.?.params[0].asPtr(*cy.Type);
    const ret_t = try sema.getOptionType(c, fn_ptr_t.cast(.func_ptr).sig.ret);
    try cy.global_init.recordIndirectCall(c);
    // The generator body runs under this frame like a callee. A fiber can be cancelled while it is there.
    try sema_call.semaCancelHoist(c);
    const next = try c.ir.newExpr(.gen_next, ret_t, ctx.node, .{
        .gen = addr.ir,
    });
    try sema_call.semaCancelPad(c, @intFromPtr(next), ctx.node);
    out.* = sema.ExprResult.initOwned(next);
}

pub fn gen_end(c: *cy.Chunk, ctx: *cy.BuiltinContext, out: *sema.ExprResult) !void {
    var gen = try c.sema_expr_cstr_template(ctx.args[0], c.sema.generator_tmpl);
    gen = try sema_move.semaEnsureAddressable(c, gen, ctx.args[0]);

    const ptr_t = try sema.getPtrType(c, gen.type);
    const addr = try sema_expr.semaAddressOf(c, gen, ptr_t, ctx.args[0]);

    // The deinit block of the generator body runs under this frame. A fiber can be cancelled in a `@deinit` there.
    try sema_call.semaCancelHoist(c);
    const end = try c.ir.newExpr(.gen_end, c.sema.void_t, ctx.node, .{
        .gen = addr.ir,
    });
    try sema_call.semaCancelPad(c, @intFromPtr(end), ctx.node);
    out.* = sema.ExprResult.init2(end);
}

/// Creates a fiber that enters `entry(func, args)` on its first `resume`.
pub fn start_fiber(t: *cy.Thread) !C.Ret {
    const ret = t.ret(*vmc.Fiber);
    const entry_func = t.param(cy.Value);
    const func = t.param(cy.Value);
    const args_size: usize = @intCast(t.param(i64));
    const func_args = t.param_sized(args_size);
    const entry: [*]cy.Inst = @ptrFromInt(@as(usize, @truncate(entry_func.val)));
    ret.* = try t.newFiber(entry, func, func_args);
    return C.RetOk;
}

pub fn fiber_deinit(t: *cy.Thread) !C.Ret {
    _ = t.ret(void);
    const fiber = t.param(*vmc.Fiber);
    if (fiber.state != vmc.FIBER_DONE) {
        // Its frames hold values that only the fiber itself can release.
        return t.ret_panic("The fiber is still in progress.");
    }
    t.freeFiber(fiber);
    return C.RetOk;
}

fn fiber_status(t: *cy.Thread) callconv(.c) C.Ret {
    const ret = t.ret(i64);
    const fiber = t.param(*vmc.Fiber);
    ret.* = fiber.state;
    return C.RetOk;
}

/// Gives back the list that a fiber owns while it is suspended in `Future.wait_any`.
fn fiberClearAwait(t: *cy.Thread, fiber: *vmc.Fiber) void {
    cy.fiber_wait.unregister(t, fiber);
    const list: [*]*cy.heap.FutureValue = @ptrCast(@alignCast(fiber.await_ptr));
    for (list[0..fiber.await_len]) |future| {
        t.heap.release(Value.initPtr(future));
    }
    t.alloc.free(list[0..fiber.await_len]);
    fiber.await_ptr = null;
    fiber.await_len = 0;
    fiber.await_owned = false;
}

fn fiberFutures(fiber: *const vmc.Fiber) []const *cy.heap.FutureValue {
    if (fiber.await_len == 0) return &.{};
    const ptr: [*]const *cy.heap.FutureValue = @ptrCast(@alignCast(fiber.await_ptr));
    return ptr[0..fiber.await_len];
}

/// Whether a future that the suspended fiber awaits is done.
fn fiberFutureReady(fiber: *const vmc.Fiber) bool {
    for (fiberFutures(fiber)) |future| {
        if (cy.vm.futureDone(future)) return true;
    }
    return false;
}

/// `Fiber.wait_ready`: waits until a future that a suspended fiber of this thread awaits is done. Returns:
/// - 1 when such a future is done, or when a fiber waits in a scope whose deadline is due or whose thread ended
///   (`fiber_wait.deadlineWakes`)
/// - 0 when no fiber awaits a future
/// - -1 when the wait was interrupted (the caller loops, and the loop's checkpoint stops the eval)
///
/// It waits for futures of spawned threads like `await` does. When only the host can complete one, the eval is
/// suspended (`CL_AWAIT`) with all of the awaited futures pending, and a resume calls this function again. Inside a
/// fiber, the fiber is suspended instead and waits for the other fibers' futures.
pub fn fibers_wait(t: *cy.Thread) anyerror!C.Ret {
    const ret = t.ret(i64);
    if (t.c.cur_fiber) |fiber| {
        if (fiber.await_yielded) {
            // The call that suspended the fiber runs again, because the resumer saw a future that is done.
            fiber.await_yielded = false;
            ret.* = 1;
            return C.RetOk;
        }
    }
    const pool = &t.c.vm.worker_pool;
    while (true) {
        const epoch = pool.progressEpoch();
        cy.fiber_wait.fireTimers(t);
        if (t.scope_threads > 0) cy.fiber_wait.pollScopeThreads(t);
        var num_awaiting: usize = 0;
        var has_shared = false;
        var opt_fiber = t.c.fibers;
        if (t.c.cur_fiber) |cur| {
            // A fiber waits for the fibers that it runs and the ones that they run (`vmc.Fiber.owner`). It gives
            // control back once, even when one of their futures is done. Its resumer decides when it goes on
            // (`Fiber.waiting`), also for a fiber that this one does not run anymore.
            var it = cur;
            while (cy.thread.nextOwnedFiber(cur, it)) |fiber| : (it = fiber) {
                if (fiber.state != vmc.FIBER_SUSPENDED) continue;
                num_awaiting += fiberFutures(fiber).len;
                if (cy.fiber_wait.waitsForThreads(fiber)) num_awaiting += 1;
            }
        } else {
            while (opt_fiber) |fiber| : (opt_fiber = fiber.list_next) {
                if (fiber.state != vmc.FIBER_SUSPENDED) continue;
                if (cy.fiber_wait.deadlineWakes(fiber)) {
                    // The fiber waits in a scope whose deadline is due (`fiber_wait.deadlineDue`) or whose thread
                    // ended.
                    ret.* = 1;
                    return C.RetOk;
                }
                if (cy.fiber_wait.waitsForThreads(fiber)) {
                    // The fiber is in the `@scope_wait` of a scope with threads that did not end. Their progress
                    // wakes it.
                    num_awaiting += 1;
                    has_shared = true;
                }
                for (fiberFutures(fiber)) |future| {
                    num_awaiting += 1;
                    if (cy.vm.futureDone(future)) {
                        ret.* = 1;
                        return C.RetOk;
                    }
                    if (future.shared_state != null) has_shared = true;
                }
            }
        }
        if (num_awaiting == 0) {
            ret.* = 0;
            return C.RetOk;
        }
        if (t.c.cur_fiber) |fiber| {
            if (fiber.host_depth != t.c.host_depth) {
                return t.ret_panic("Cannot await across a host call.");
            }
            if (fiber.no_suspend != t.c.no_suspend) {
                return t.ret_panic(noSuspendAwaitMsg(t, fiber));
            }
            fiber.await_fibers = true;
            fiber.await_yielded = true;
            return vmc.RET_FIBER_AWAIT;
        }
        if (!has_shared) {
            const buf = awaitBuf(t);
            buf.list.clearRetainingCapacity();
            opt_fiber = t.c.fibers;
            while (opt_fiber) |fiber| : (opt_fiber = fiber.list_next) {
                if (fiber.state != vmc.FIBER_SUSPENDED) continue;
                try buf.list.appendSlice(buf.alloc, fiberFutures(fiber));
            }
            if (cy.fiber_wait.sleepsForTimers(t, buf.list.items)) {
                // Only time can wake the wait: the thread sleeps until the next timer.
                if (@atomicLoad(u8, t.c.interrupt, .acquire) != 0) {
                    ret.* = -1;
                    return C.RetOk;
                }
                cy.fiber_wait.waitTimer(t, epoch);
                continue;
            }
            if (!cy.vm.canSuspendEval(t)) return C.RetInterrupt;
            try setHostPending(t, buf.list.items);
            return vmc.RET_AWAIT;
        }
        if (@atomicLoad(u8, t.c.interrupt, .acquire) != 0) {
            ret.* = -1;
            return C.RetOk;
        }
        waitForThreads(t, epoch, canHelp(t));
    }
}

/// Returns the list in which a wait collects the futures of the fibers. The main thread uses the list that the host
/// reads (`cl_vm_pending_futures`). A spawned thread has its own list, because the threads can wait at the same time.
fn awaitBuf(t: *cy.Thread) struct { list: *std.ArrayListUnmanaged(*cy.heap.FutureValue), alloc: std.mem.Allocator } {
    if (t == t.c.vm.main_thread) return .{ .list = &t.c.vm.compiler.await_buf, .alloc = t.c.vm.compiler.alloc };
    return .{ .list = &t.await_scratch, .alloc = t.alloc };
}

/// Sets the futures that the host is asked to complete when the eval is suspended (`CL_AWAIT`,
/// `cl_vm_pending_futures`). These are the futures of `pending` without the timers, which the thread completes itself.
/// The host resumes the eval by the next timer at the latest (`cl_vm_next_timer`). `pending` can be `await_buf` itself.
fn setHostPending(t: *cy.Thread, pending: []const *cy.heap.FutureValue) !void {
    const compiler = t.c.vm.compiler;
    var n: usize = 0;
    compiler.await_timer = false;
    for (pending) |future| {
        if (cy.fiber_wait.isTimer(t, future)) compiler.await_timer = true;
    }
    if (pending.ptr == compiler.await_buf.items.ptr) {
        for (pending) |future| {
            if (cy.fiber_wait.isTimer(t, future)) continue;
            compiler.await_buf.items[n] = future;
            n += 1;
        }
        compiler.await_buf.items.len = n;
    } else {
        compiler.await_buf.clearRetainingCapacity();
        for (pending) |future| {
            if (cy.fiber_wait.isTimer(t, future)) continue;
            try compiler.await_buf.append(compiler.alloc, future);
        }
    }
    compiler.await_future = compiler.await_buf.items[0];
    compiler.await_any = compiler.await_buf.items;
}

/// `Fiber.cancel` for a fiber that was started (see `Thread.unwindFiber`).
fn fiber_unwind(t: *cy.Thread) callconv(.c) C.Ret {
    const ret = t.ret(bool);
    const fiber = t.param(*vmc.Fiber);
    ret.* = t.unwindFiber(fiber);
    if (ret.*) {
        cy.fiber_wait.unregister(t, fiber);
        // The wait is over. Give back the list of a `Future.wait_any`, because the call does not run again.
        if (fiber.await_owned) fiberClearAwait(t, fiber);
        fiber.await_len = 0;
        fiber.await_fibers = false;
        fiber.await_yielded = false;
    }
    return C.RetOk;
}

/// Whether the fiber is suspended at an `await` that cannot go on yet.
fn fiber_waiting(t: *cy.Thread) callconv(.c) C.Ret {
    const ret = t.ret(bool);
    const fiber = t.param(*vmc.Fiber);
    ret.* = false;
    // A loop that resumes fibers without `Fiber.wait_ready` must also see the timers that are due and the scope
    // threads that ended.
    cy.fiber_wait.fireTimers(t);
    if (t.scope_threads > 0) cy.fiber_wait.pollScopeThreads(t);
    if (fiber.state == vmc.FIBER_SUSPENDED) {
        // The context that asks is taken as the one that runs the fiber: a scheduler loop asks before it waits itself.
        cy.thread.setFiberOwner(fiber, t.c.cur_fiber);
        if (fiber.await_len > 0) {
            ret.* = !fiberFutureReady(fiber);
        } else if (fiber.await_fibers) {
            ret.* = !(cy.fiber_wait.deadlineWakes(fiber) or ownedFiberFutureReady(fiber));
        }
    }
    return C.RetOk;
}

/// Whether a suspended fiber that `root` runs, directly or through the fibers that it runs, awaits a future that
/// is done, or waits in a scope whose deadline is due or whose thread ended (`fiber_wait.deadlineWakes`). Only these
/// wake a fiber in `Fiber.wait_ready`. A future of another group does not.
fn ownedFiberFutureReady(root: *vmc.Fiber) bool {
    var it = root;
    while (cy.thread.nextOwnedFiber(root, it)) |fiber| : (it = fiber) {
        if (fiber.state != vmc.FIBER_SUSPENDED) continue;
        if (fiberFutureReady(fiber) or cy.fiber_wait.deadlineWakes(fiber)) return true;
    }
    return false;
}

const ScopeQueue = cy.fiber_wait.ScopeQueue;

fn scope_queue_new(t: *cy.Thread) anyerror!C.Ret {
    const ret = t.ret(*ScopeQueue);
    ret.* = try cy.fiber_wait.newQueue(t);
    return C.RetOk;
}

/// Whether a scope above can cancel the scope of `queue`. That is so for a scope inside a scope's thread
/// (`ScopeQueue.cancel_src`). `Scope.run` then looks for the cancel each round, like for a deadline.
fn scope_queue_stops(t: *cy.Thread) callconv(.c) C.Ret {
    const ret = t.ret(bool);
    ret.* = t.param(*ScopeQueue).cancel_src != null;
    return C.RetOk;
}

fn scope_queue_free(t: *cy.Thread) callconv(.c) C.Ret {
    _ = t.ret(void);
    cy.fiber_wait.freeQueue(t, t.param(*ScopeQueue));
    return C.RetOk;
}

fn scope_add(t: *cy.Thread) callconv(.c) C.Ret {
    _ = t.ret(void);
    const q = t.param(*ScopeQueue);
    q.add(t.param(*vmc.Fiber));
    return C.RetOk;
}

/// The next fiber of the scope that can run, or null.
fn scope_pop(t: *cy.Thread) callconv(.c) C.Ret {
    const ret = t.ret(?*vmc.Fiber);
    const q = t.param(*ScopeQueue);
    cy.fiber_wait.fireTimers(t);
    cy.fiber_wait.pollShared(t, false);
    ret.* = q.pop();
    return C.RetOk;
}

/// Records that a fiber of the scope, which `Scope.run` resumed, is suspended.
fn scope_park(t: *cy.Thread) callconv(.c) C.Ret {
    _ = t.ret(void);
    const q = t.param(*ScopeQueue);
    cy.fiber_wait.park(t, q, t.param(*vmc.Fiber));
    return C.RetOk;
}

/// Sets the deadline of the scope for `Scope.timeout` and `Scope.cancel_after`.
fn scope_set_deadline(t: *cy.Thread) anyerror!C.Ret {
    _ = t.ret(void);
    const q = t.param(*ScopeQueue);
    const ns = t.param(i64);
    const mode = t.param(i64);
    try cy.fiber_wait.setDeadline(t, q, ns, @intCast(mode));
    return C.RetOk;
}

/// Returns the mode of the deadline when it is due (1 `timeout`, 2 `cancel_after`), or 0. A due deadline is cleared, so
/// it is returned once. A request to stop a scope's thread (`@scope_link_cancel`) is due like a `cancel_after`
/// deadline.
fn scope_deadline_due(t: *cy.Thread) callconv(.c) C.Ret {
    const ret = t.ret(i64);
    const q = t.param(*ScopeQueue);
    cy.fiber_wait.fireTimers(t);
    ret.* = 0;
    if (q.cancelRequested()) {
        q.cancel_src = null;
        // 3: a scope inside a scope's thread, which a scope above cancelled (`Scope.run`).
        ret.* = if (q.entry_state != null) 2 else 3;
        return C.RetOk;
    }
    if (q.deadline_due) {
        ret.* = q.deadline_mode;
        q.deadline_due = false;
        q.deadline_mode = 0;
    }
    return C.RetOk;
}

fn scope_wake_all(t: *cy.Thread) callconv(.c) C.Ret {
    _ = t.ret(void);
    t.param(*ScopeQueue).wakeAll();
    return C.RetOk;
}

fn scope_count(t: *cy.Thread) callconv(.c) C.Ret {
    const ret = t.ret(i64);
    ret.* = @intCast(t.param(*ScopeQueue).count);
    return C.RetOk;
}

/// `Scope.spawn`: adds a thread that the scope waits for. The scope holds a use of the thread's state until it saw the
/// thread end. This is called before the thread is started, so nothing else uses the state yet.
fn scope_add_thread(t: *cy.Thread) anyerror!C.Ret {
    _ = t.ret(void);
    const q = t.param(*ScopeQueue);
    const state = t.param(*cy.sync.FutureSyncState);
    try q.threads.append(t.alloc, state);
    state.refs += 1;
    state.scoped = 1;
    if (ScopeQueue.entryState(t)) |parent| {
        _ = @atomicRmw(u32, &parent.refs, .Add, 1, .monotonic);
        state.parent = parent;
    }
    t.scope_threads += 1;
    return C.RetOk;
}

/// The number of threads that the scope has not seen end yet.
fn scope_thread_count(t: *cy.Thread) callconv(.c) C.Ret {
    const ret = t.ret(i64);
    ret.* = @intCast(t.param(*ScopeQueue).threads.items.len);
    return C.RetOk;
}

/// Takes out the threads of the scope that ended, and panics when one of them panicked. Returns whether a thread
/// returned an error, which `@scope_thread_err` hands out.
fn scope_threads_poll(t: *cy.Thread) anyerror!C.Ret {
    const ret = t.ret(bool);
    const q = t.param(*ScopeQueue);
    switch (q.takeEndedThreads(t)) {
        .returned => {},
        .panicked => |msg| {
            if (msg.len == 0) return t.ret_panic("Spawned thread did not finish.");
            return t.ret_panic_fmt("Spawned thread panicked: {}", &.{cy.fmt.v(msg)});
        },
        // A thread was stopped. The eval stops too, like at an `await` of such a thread (`vm.zAwait` returns
        // `RES_INTERRUPT`). It stops after the call, at the VM's check of the fuel. As for `await`, `handleStop` says
        // 'Interrupted.' for an interrupt of the VM and 'Out of fuel.' otherwise.
        .stopped => t.c.fuel = -1,
    }
    ret.* = q.thread_err != null;
    return C.RetOk;
}

/// Returns the error that `@scope_threads_poll` saw, and clears it in the queue.
fn scope_thread_err(t: *cy.Thread) callconv(.c) C.Ret {
    const ret = t.ret(u64);
    const q = t.param(*ScopeQueue);
    ret.* = q.thread_err.?;
    q.thread_err = null;
    return C.RetOk;
}

/// Stores the error that the entry of a scope's thread returned (`@scope_thread_entry`). This runs on the spawned
/// thread before its task ends. The end of the task publishes the error with `ended`.
fn thread_set_err(t: *cy.Thread) callconv(.c) C.Ret {
    _ = t.ret(void);
    const state = t.param(*cy.sync.FutureSyncState);
    state.err_val = t.param(u64);
    state.err_set = 1;
    return C.RetOk;
}

/// Asks the threads of the scope that did not end to stop. A thread stops where its entry waits, like a cancelled
/// fiber, and ends without a result (`@thread_cancelled`). The scope still waits for it.
fn scope_cancel_threads(t: *cy.Thread) callconv(.c) C.Ret {
    _ = t.ret(void);
    const q = t.param(*ScopeQueue);
    var any = false;
    for (q.threads.items) |state| {
        if (@atomicLoad(u8, &state.ended, .acquire) != 0) continue;
        if (@atomicLoad(u8, &state.cancel, .monotonic) != 0) continue;
        @atomicStore(u8, &state.cancel, 1, .release);
        any = true;
    }
    // Wake the threads that sleep in a wait, so that they look again (`scope_wait`, `fiber_wait.waitTimer`).
    if (any) t.c.vm.worker_pool.notifyProgress();
    return C.RetOk;
}

/// Links the requests to stop a scope's thread to the scope that runs the entry on that thread
/// (`@scope_thread_entry`). On a request, the `run` of that scope cancels the entry fiber. The queue of the scope is
/// marked with `ScopeQueue.entry_state`.
fn scope_link_cancel(t: *cy.Thread) callconv(.c) C.Ret {
    _ = t.ret(void);
    const q = t.param(*ScopeQueue);
    q.cancel_src = t.param(*cy.sync.FutureSyncState);
    q.entry_state = q.cancel_src;
    return C.RetOk;
}

/// Ends a scope's thread whose entry fiber was cancelled before it returned. The thread ends without a result: the
/// panic unwinds it and frees its heap, and the future gets state 7 (`worker.run_task`). The cancel already destructed
/// the values of the entry, with their `@deinit`.
fn thread_cancelled(t: *cy.Thread) callconv(.c) C.Ret {
    _ = t.ret(void);
    const state = t.param(*cy.sync.FutureSyncState);
    state.cancelled = 1;
    return t.ret_panic("The spawned thread was cancelled.");
}

fn scope_first(t: *cy.Thread) callconv(.c) C.Ret {
    const ret = t.ret(?*vmc.Fiber);
    ret.* = t.param(*ScopeQueue).first;
    return C.RetOk;
}

fn scope_next(t: *cy.Thread) callconv(.c) C.Ret {
    const ret = t.ret(?*vmc.Fiber);
    ret.* = t.param(*vmc.Fiber).scope_next;
    return C.RetOk;
}

/// Waits until a fiber of the scope can run. `Scope.run` calls this when all of the scope's fibers wait. Returns true
/// when a fiber can run, or after an interrupt (the caller loops, and the loop's checkpoint stops the eval). Returns
/// false when nothing can wake a fiber: no fiber of the thread awaits a future and no thread of a scope runs.
///
/// In a fiber, the fiber gives control back. It is woken when a fiber of the scope is put in the queue
/// (`fiber_wait.wakeFiber`), and the call returns true when it is resumed. The root context waits like
/// `Fiber.wait_ready`: it leaves queued thread tasks to the workers, sleeps until the worker pool makes progress, or
/// suspends the eval (`CL_AWAIT`) when only the host can complete the futures.
fn scope_wait(t: *cy.Thread) anyerror!C.Ret {
    const ret = t.ret(bool);
    const q = t.param(*ScopeQueue);
    ret.* = true;
    if (t.c.cur_fiber) |fiber| {
        if (fiber.await_yielded) {
            // The fiber is resumed after the wait. A waiter that is not a fiber of a scope is still linked to the queue
            // when its deadline woke it (`fiber_wait.deadlineDue`).
            fiber.await_yielded = false;
            if (fiber.waiting_in != null) {
                q.waiter = null;
                fiber.waiting_in = null;
            }
            return C.RetOk;
        }
    }
    const pool = &t.c.vm.worker_pool;
    while (true) {
        const epoch = pool.progressEpoch();
        cy.fiber_wait.fireTimers(t);
        cy.fiber_wait.pollShared(t, true);
        // Besides a fiber that can run, `Scope.run` handles three events:
        // - The deadline is due. `Scope.run` cancels the fibers.
        // - A thread ended. `Scope.run` takes the thread out.
        // - The owner's scope asked this scope's thread to stop. `Scope.run` cancels the entry fiber.
        if (q.ready_head != null or q.deadline_due or q.threads_ended or q.cancelRequested()) return C.RetOk;
        // The end of a scope's thread also wakes a wait, whether the thread belongs to this scope or to the scope of a
        // fiber that waits here.
        if (t.waits.count() == 0 and t.scope_threads == 0) {
            ret.* = false;
            return C.RetOk;
        }
        if (t.c.cur_fiber) |fiber| suspend_: {
            // A fiber that is being cancelled does not wait (`@in_fiber`). Its `Scope.@deinit` blocks the thread to
            // wait for the scope's threads, like the root context below.
            if (fiber.cancelled and q.threads.items.len > 0) break :suspend_;
            if (fiber.host_depth != t.c.host_depth) {
                return t.ret_panic("Cannot await across a host call.");
            }
            if (fiber.no_suspend != t.c.no_suspend) {
                return t.ret_panic(noSuspendAwaitMsg(t, fiber));
            }
            fiber.await_fibers = true;
            fiber.await_yielded = true;
            fiber.waiting_in = q;
            q.waiter = fiber;
            return vmc.RET_FIBER_AWAIT;
        }
        const has_shared = t.shared_waits.items.len > 0 or t.scope_threads > 0;
        if (!has_shared) {
            const buf = awaitBuf(t);
            buf.list.clearRetainingCapacity();
            // The same list as `Fiber.wait_ready` hands out, in the order of the thread's fibers.
            var opt_fiber = t.c.fibers;
            while (opt_fiber) |fiber| : (opt_fiber = fiber.list_next) {
                if (!fiber.wait_registered) continue;
                try buf.list.appendSlice(buf.alloc, fiberFutures(fiber));
            }
            if (cy.fiber_wait.sleepsForTimers(t, buf.list.items)) {
                // Only time can wake the wait: the thread sleeps until the next timer.
                if (@atomicLoad(u8, t.c.interrupt, .acquire) != 0) {
                    return C.RetOk;
                }
                cy.fiber_wait.waitTimer(t, epoch);
                continue;
            }
            if (!cy.vm.canSuspendEval(t)) return C.RetInterrupt;
            try setHostPending(t, buf.list.items);
            return vmc.RET_AWAIT;
        }
        if (@atomicLoad(u8, t.c.interrupt, .acquire) != 0) {
            return C.RetOk;
        }
        waitForThreads(t, epoch, canHelp(t));
    }
}

/// Calls `fiber_wait.waitProgress` for a wait of the root context. The queued thread tasks are left to the workers
/// (`Pool.beginWait`). If this thread ran a task, the wait would not look again until the task ends. The task can wait
/// for what this thread does next, or be a thread of the same scope that sleeps until it is cancelled.
///
/// This thread runs a task only when no worker can take the tasks and `can_help` is set. Errors and a cancel are then
/// seen late, but the threads do not wait on each other forever.
fn waitForThreads(t: *cy.Thread, epoch: u32, can_help: bool) void {
    const pool = &t.c.vm.worker_pool;
    if (!pool.beginWait(can_help)) {
        _ = pool.run_queued_task();
        return;
    }
    defer pool.endWait();
    cy.fiber_wait.waitProgress(t, epoch);
}

/// Whether a wait for fibers can run a queued task when no worker can. It can when at most one fiber waits and no fiber
/// waits for a timer or a socket. A task, such as a command of `os` that a fiber handed to the pool, would hold the
/// other fibers until it ends.
fn canHelp(t: *const cy.Thread) bool {
    return t.waits.count() <= 1 and !cy.fiber_wait.needsThread(t);
}

/// Marks a fiber that was never resumed as cancelled. Returns whether it did.
fn fiber_cancel(t: *cy.Thread) callconv(.c) C.Ret {
    const ret = t.ret(bool);
    const fiber = t.param(*vmc.Fiber);
    if (fiber.started) {
        ret.* = false;
        return C.RetOk;
    }
    fiber.cancelled = true;
    ret.* = true;
    return C.RetOk;
}

/// Whether the running fiber was cancelled before its first `resume`.
fn fiber_cancelled(t: *cy.Thread) callconv(.c) C.Ret {
    const ret = t.ret(bool);
    ret.* = if (t.c.cur_fiber) |fiber| fiber.cancelled else false;
    return C.RetOk;
}

pub fn fiber_resume(c: *cy.Chunk, ctx: *cy.BuiltinContext, out: *sema.ExprResult) !void {
    const fiber = try c.semaExpr(ctx.args[0], .{});
    // The fiber runs any function, like an indirect call.
    try cy.global_init.recordIndirectCall(c);
    const expr = try c.ir.newExpr(.fiber_resume, c.sema.i64_t, ctx.node, .{
        .expr = fiber.ir,
    });
    out.* = sema.ExprResult.init2(expr);
}

pub fn Generator_deinit(t: *cy.Thread) !C.Ret {
    _ = t.ret(void);
    const gen = t.param(*vmc.Generator);
    std.debug.assert(getGeneratorStatus(t, gen) == .done);

    // Allocated with `new_byte_buffer` in `thread.ret_generator`.
    t.heap.free_byte_buffer(@ptrCast(@alignCast(gen.frame_ptr)));

    return C.RetOk;
}

const GeneratorStatus = enum {
    suspended,
    running,
    done,
};

fn Generator_status(t: *cy.Thread) callconv(.c) C.Ret {
    const ret = t.ret(i64);
    const gen = t.param(*vmc.Generator);
    const status = getGeneratorStatus(t, gen);
    ret.* = @backingInt(status);
    return C.RetOk;
}

fn Generator_size(t: *cy.Thread) callconv(.c) C.Ret {
    const ret = t.ret(i64);
    ret.* = @intCast(@sizeOf(vmc.Generator));
    return C.RetOk;
}

fn getGeneratorStatus(t: *cy.Thread, gen: *vmc.Generator) GeneratorStatus {
    _ = t;
    if (gen.done) {
        return .done;
    }
    if (gen.running) {
        return .running;
    }
    return .suspended;
}

pub fn ptr_init(c: *cy.Chunk, ctx: *cy.BuiltinContext, out: *sema.ExprResult) !void {
    // const elem_t = ctx.func.parent.parent.?.cast(.type).type.cast(.pointer).child_t;
    const ptr = try c.semaExpr(ctx.args[0], .{});
    var right = try c.semaExpr(ctx.args[1], .{});
    right = try sema_move.semaOwn(c, right, right.ir.node);

    _ = try c.ir.pushStmt(.set_deref, ctx.node, .{
        .ptr = ptr.ir,
        .right = right.ir,
    });
    out.* = sema.ExprResult.initVoid(c.sema.void_t);
}

pub fn Ptr_add_eval(c: *cy.Chunk, ctx: *cy.ConstEvalContext) !cy.TypeValue {
    _ = c;
    const child_t = ctx.func.sig.params_ptr[0].get_type().cast(.pointer).child_t;
    const addr: usize = @intFromPtr(ctx.args[0].asPtr(?*anyopaque));
    // The arithmetic wraps as at runtime. A compile-time `Ptr` is not dereferenced (N-41), so a negative offset only
    // makes another address.
    const right: usize = @truncate(@as(u64, @bitCast(ctx.args[1].asInt() *% @as(i64, @intCast(child_t.size())))));
    return cy.TypeValue.init(ctx.func.sig.ret, Value.initPtr(@ptrFromInt(addr +% right)));
}

fn Func_size(t: *cy.Thread) callconv(.c) C.Ret {
    const ret = t.ret(i64);
    const func = t.getPtr(*cy.heap.Func, 0);
    if (func.kind == .closure or func.kind == .pinned_closure) {
        ret.* = @intCast(24 + func.data.closure.numCaptured * 8);
        return C.RetOk;
    } else {
        ret.* = 24;
        return C.RetOk;
    }
}

fn f32_fmt(t: *cy.Thread) anyerror!C.Ret {
    const ret = t.ret(cy.heap.Str);
    const val = t.param(f32);
    var buf: [cy.fmt.float_buf_size]u8 = undefined;
    ret.* = try t.heap.init_astr(cy.fmt.renderFloat(&buf, val));
    return C.RetOk;
}

fn f64_fmt(t: *cy.Thread) anyerror!C.Ret {
    const ret = t.ret(cy.heap.Str);
    const val = t.param(f64);
    var buf: [cy.fmt.float_buf_size]u8 = undefined;
    ret.* = try t.heap.init_astr(cy.fmt.renderFloat(&buf, val));
    return C.RetOk;
}

fn f64_fmt_config(t: *cy.Thread) anyerror!C.Ret {
    return floatFmtConfig(t, f64);
}

fn f32_fmt_config(t: *cy.Thread) anyerror!C.Ret {
    return floatFmtConfig(t, f32);
}

/// The largest number of digits after the point that `float.fmt` writes.
const max_float_places: i64 = 100;

/// The largest number of significant digits that `float.fmt` writes. 17 digits tell any two `f64` apart.
const max_float_digits: i64 = 17;

/// Returns `val` rounded to `n` significant digits and written without an exponent: `3.10686`, `0.000000621371`,
/// `1200.0`. As with `places`, the shortest digits are rounded half away from zero. Zeros at the end of the fraction
/// are dropped, but one digit stays after the point (`.0`), the form of `fmt()`. The longest result, the digits of
/// `f64` max or of the smallest subnormal, fits in `buf`.
fn renderSignificant(buf: *[cy.fmt.float_buf_size + max_float_places]u8, val: anytype, n: usize) []const u8 {
    if (std.math.isNan(val)) return "nan";
    var sci_buf: [64]u8 = undefined;
    const sci = std.fmt.float.render(&sci_buf, val, .{ .mode = .scientific, .precision = n - 1 }) catch unreachable;
    if (!std.math.isFinite(val)) {
        @memcpy(buf[0..sci.len], sci);
        return buf[0..sci.len];
    }
    // Split `-d.ddde-x` into the sign, the digits without the point and the exponent of the first digit.
    const e_idx = std.mem.indexOfScalar(u8, sci, 'e').?;
    const exp = std.fmt.parseInt(i32, sci[e_idx + 1 ..], 10) catch unreachable;
    const neg = sci[0] == '-';
    var mant: [32]u8 = undefined;
    var mlen: usize = 0;
    for (sci[@intFromBool(neg)..e_idx]) |c| {
        if (c == '.') continue;
        mant[mlen] = c;
        mlen += 1;
    }
    var i: usize = 0;
    if (neg) {
        buf[0] = '-';
        i = 1;
    }
    if (exp < 0) {
        // 0.000ddd
        const zeros: usize = @intCast(-exp - 1);
        @memcpy(buf[i..][0..2], "0.");
        i += 2;
        @memset(buf[i..][0..zeros], '0');
        i += zeros;
        @memcpy(buf[i..][0..mlen], mant[0..mlen]);
        i += mlen;
    } else {
        const whole: usize = @as(usize, @intCast(exp)) + 1;
        for (0..whole) |j| {
            buf[i] = if (j < mlen) mant[j] else '0';
            i += 1;
        }
        buf[i] = '.';
        i += 1;
        if (mlen > whole) {
            @memcpy(buf[i..][0 .. mlen - whole], mant[whole..mlen]);
            i += mlen - whole;
        } else {
            buf[i] = '0';
            i += 1;
        }
    }
    // Drop the zeros at the end of the fraction, keeping one after the point.
    while (buf[i - 1] == '0' and buf[i - 2] != '.') i -= 1;
    return buf[0..i];
}

/// Returns `val` with an exponent: `1.5e20`, `2.5e-7`. With `precision`, the mantissa has that many digits after the
/// point, else the shortest digits that read back. With `trim`, the zeros at the end of the mantissa are dropped down to
/// `.0`, and a mantissa without a point gets `.0`, the form of `fmt()`.
fn renderExp(buf: *[cy.fmt.float_buf_size + max_float_places]u8, val: anytype, precision: ?usize, trim: bool) []const u8 {
    if (std.math.isNan(val)) return "nan";
    var sci_buf: [cy.fmt.float_buf_size + max_float_places]u8 = undefined;
    const sci = std.fmt.float.render(&sci_buf, val, .{ .mode = .scientific, .precision = precision }) catch unreachable;
    if (!std.math.isFinite(val)) {
        @memcpy(buf[0..sci.len], sci);
        return buf[0..sci.len];
    }
    const e_idx = std.mem.indexOfScalar(u8, sci, 'e').?;
    var mant = sci[0..e_idx];
    var i: usize = 0;
    if (trim) {
        if (std.mem.indexOfScalar(u8, mant, '.') != null) {
            while (mant[mant.len - 1] == '0' and mant[mant.len - 2] != '.') mant = mant[0 .. mant.len - 1];
            @memcpy(buf[0..mant.len], mant);
            i = mant.len;
        } else {
            @memcpy(buf[0..mant.len], mant);
            @memcpy(buf[mant.len..][0..2], ".0");
            i = mant.len + 2;
        }
    } else {
        @memcpy(buf[0..mant.len], mant);
        i = mant.len;
    }
    const exp_part = sci[e_idx..];
    @memcpy(buf[i..][0..exp_part.len], exp_part);
    return buf[0 .. i + exp_part.len];
}

/// The exponent of the first digit of `val` rounded to `n` significant digits: 2 for `123.4`, -7 for `2.5e-7`. 0 for a
/// value that is not finite or is 0.
fn significantExp(val: anytype, n: usize) i32 {
    if (!std.math.isFinite(val) or val == 0) return 0;
    var sci_buf: [64]u8 = undefined;
    const sci = std.fmt.float.render(&sci_buf, val, .{ .mode = .scientific, .precision = n - 1 }) catch unreachable;
    const e_idx = std.mem.indexOfScalar(u8, sci, 'e').?;
    return std.fmt.parseInt(i32, sci[e_idx + 1 ..], 10) catch unreachable;
}

pub const FloatBuf = [cy.fmt.float_buf_size + max_float_places]u8;

/// `val` with up to `n` significant digits, as Python's `g`: with an exponent when the zeros that fill the place of
/// digits would look like digits.
pub fn renderDigits(buf: *FloatBuf, val: anytype, n: usize) []const u8 {
    const e = significantExp(val, n);
    return if (e <= -5 or e >= n) renderExp(buf, val, n - 1, true) else renderSignificant(buf, val, n);
}

fn floatFmtConfig(t: *cy.Thread, comptime F: type) anyerror!C.Ret {
    const ret = t.ret(cy.heap.Str);
    const val = t.param(F);
    const config = t.param(cy.heap.FloatFormatConfig);
    if (checkFormatConfig(t, config.number())) |panic_ret| return panic_ret;
    var buf: [cy.fmt.float_buf_size + max_float_places]u8 = undefined;
    var digits: []const u8 = undefined;
    if (config.digits.from()) |n| {
        if (config.places.from() != null) {
            return t.ret_panic("Give `places` or `digits`, not both.");
        }
        if (n < 1 or n > max_float_digits) {
            return t.ret_panic_fmt("Invalid digits {}. Expected 1 to {}.", &.{ cy.fmt.v(n), cy.fmt.v(max_float_digits) });
        }
        const nd: usize = @intCast(n);
        digits = if (config.exp.from()) |use_exp|
            (if (use_exp) renderExp(&buf, val, nd - 1, true) else renderSignificant(&buf, val, nd))
        else
            renderDigits(&buf, val, nd);
    } else if (config.places.from()) |places| {
        if (places < 0 or places > max_float_places) {
            return t.ret_panic_fmt("Invalid places {}. Expected 0 to {}.", &.{ cy.fmt.v(places), cy.fmt.v(max_float_places) });
        }
        if (config.exp.from() orelse false) {
            digits = renderExp(&buf, val, @intCast(places), false);
        } else {
            // Zig rounds the shortest digits half away from zero, so `2.675` gives `2.68`, as it reads.
            digits = if (std.math.isNan(val)) "nan" else
                std.fmt.float.render(&buf, val, .{ .mode = .decimal, .precision = @intCast(places) }) catch unreachable;
        }
    } else if (config.exp.from() orelse false) {
        digits = renderExp(&buf, val, null, true);
    } else {
        digits = cy.fmt.renderFloat(buf[0..cy.fmt.float_buf_size], val);
    }
    ret.* = try initPaddedDigits(&t.heap, digits, 3, true, config.number());
    return C.RetOk;
}

/// Whether `s` is a decimal number that `float.parse` reads: an optional sign, digits with an optional point (at least one
/// digit), and an optional exponent (`e`, an optional sign and digits), or `inf`, `infinity` or `nan` in any case. Zig's
/// `parseFloat` also reads `_` between digits and hex (`0x1p3`), which are Cyber literals, not data.
pub fn isDecimalFloat(s: []const u8) bool {
    var i: usize = 0;
    if (i < s.len and (s[i] == '+' or s[i] == '-')) i += 1;
    const word = s[i..];
    if (std.ascii.eqlIgnoreCase(word, "inf") or std.ascii.eqlIgnoreCase(word, "infinity") or
        std.ascii.eqlIgnoreCase(word, "nan")) return true;
    var digits: usize = 0;
    while (i < s.len and std.ascii.isDigit(s[i])) : (i += 1) digits += 1;
    if (i < s.len and s[i] == '.') {
        i += 1;
        while (i < s.len and std.ascii.isDigit(s[i])) : (i += 1) digits += 1;
    }
    if (digits == 0) return false;
    if (i < s.len and (s[i] == 'e' or s[i] == 'E')) {
        i += 1;
        if (i < s.len and (s[i] == '+' or s[i] == '-')) i += 1;
        const start = i;
        while (i < s.len and std.ascii.isDigit(s[i])) i += 1;
        if (i == start) return false;
    }
    return i == s.len;
}

fn atof(t: *cy.Thread) !C.Ret {
    const ret = t.ret(f64);
    const s = t.param(cy.heap.Str);
    const str = s.slice();
    if (!isDecimalFloat(str)) {
        ret.* = 0;
        return C.RetOk;
    }
    const res = std.fmt.parseFloat(f64, str) catch {
        ret.* = 0;
        return C.RetOk;
    };
    ret.* = res;
    return C.RetOk;
}

/// Whether `atof` would read the whole string as a number, for `float.parse`.
fn is_float_str(t: *cy.Thread) !C.Ret {
    const ret = t.ret(bool);
    const s = t.param(cy.heap.Str);
    if (!isDecimalFloat(s.slice())) {
        ret.* = false;
        return C.RetOk;
    }
    _ = std.fmt.parseFloat(f64, s.slice()) catch {
        ret.* = false;
        return C.RetOk;
    };
    ret.* = true;
    return C.RetOk;
}

fn atof32(t: *cy.Thread) !C.Ret {
    const ret = t.ret(f32);
    const s = t.param(cy.heap.Str);
    const str = s.slice();
    if (!isDecimalFloat(str)) {
        ret.* = 0;
        return C.RetOk;
    }
    const res = std.fmt.parseFloat(f32, str) catch {
        ret.* = 0;
        return C.RetOk;
    };
    ret.* = res;
    return C.RetOk;
}

pub const NumberFormat = enum {
    asc,
    bin,
    dec,
    hex,
    oct,
};

fn raw_fmt(t: *cy.Thread) anyerror!C.Ret {
    const ret = t.ret(cy.heap.Str);
    const val = t.param(u64);
    const format = std.enums.fromInt(NumberFormat, t.param(i64)) orelse return error.InvalidEnumTag;
    const config = t.param(cy.heap.NumberFormatConfig);
    if (checkFormatConfig(t, config)) |panic_ret| return panic_ret;
    ret.* = try rawFmtExt(t, val, format, config);
    return C.RetOk;
}

/// Panics for a width, pad or separator that `initPaddedDigits` would reject, so the script sees why.
fn checkFormatConfig(t: *cy.Thread, config: cy.heap.NumberFormatConfig) ?C.Ret {
    if (config.width.from()) |width| {
        if (!validFormatWidth(width)) {
            return t.ret_panic_fmt("Invalid width {}.", &.{cy.fmt.v(width)});
        }
    }
    if (config.pad.from()) |pad| {
        if (!validFormatPad(pad)) {
            return t.ret_panic_fmt("Invalid pad {}. Expected an ASCII rune.", &.{cy.fmt.v(pad)});
        }
    }
    if (config.sep.from()) |sep| {
        if (!validFormatPad(sep)) {
            return t.ret_panic_fmt("Invalid sep {}. Expected an ASCII rune.", &.{cy.fmt.v(sep)});
        }
    }
    return null;
}

pub fn int_fmt_eval(c: *cy.Chunk, ctx: *cy.ConstEvalContext) !cy.TypeValue {
    const val = ctx.args[0].asInt();
    const format = std.enums.fromInt(NumberFormat, ctx.args[1].asInt()) orelse return error.InvalidEnumTag;
    const res = try intFmtExt(c.heap, val, format, .{});
    const box = try c.heap.lift(bt.Str, res);
    return TypeValue.init(c.sema.str_t, box);
}

fn int_fmt(t: *cy.Thread) anyerror!C.Ret {
    const ret = t.ret(cy.heap.Str);
    const val = t.param(i64);
    const format = std.enums.fromInt(NumberFormat, t.param(i64)) orelse return error.InvalidEnumTag;
    ret.* = try intFmtExt(&t.heap, val, format, .{});
    return C.RetOk;
}

fn int_fmt_config(t: *cy.Thread) anyerror!C.Ret {
    const ret = t.ret(cy.heap.Str);
    const val = t.param(i64);
    const format = std.enums.fromInt(NumberFormat, t.param(i64)) orelse return error.InvalidEnumTag;
    const config = t.param(cy.heap.NumberFormatConfig);
    if (checkFormatConfig(t, config)) |panic_ret| return panic_ret;
    ret.* = try intFmtExt(&t.heap, val, format, config);
    return C.RetOk;
}

// The width cap matches `str.repeat`.
fn validFormatWidth(width: i64) bool {
    return width >= 0 and width <= std.math.maxInt(u32);
}

fn validFormatPad(pad: u8) bool {
    return pad < 128;
}

/// Returns `digits` with `opts.sep` between each group of `group` digits before the point, padded at the start to
/// `opts.width` with `opts.pad`. A leading `-` stays in front of a `0` pad. The padding goes straight to the result,
/// so a width can be larger than the digits buffer. An invalid width, pad or separator gives `error.InvalidArgument`.
/// A caller for a script checks them first (`checkFormatConfig`) to panic with a message.
/// `float` tells that `digits` is a float, whose mantissa can end at an exponent. In hex digits an `e` is a digit.
fn initPaddedDigits(heap: *cy.Heap, digits: []const u8, group: usize, float: bool, opts: cy.heap.NumberFormatConfig) !cy.heap.Str {
    var width: usize = 0;
    if (opts.width.from()) |w| {
        if (!validFormatWidth(w)) return error.InvalidArgument;
        width = @intCast(w);
    }
    const pad = opts.pad.from() orelse ' ';
    if (!validFormatPad(pad)) return error.InvalidArgument;
    const sep = opts.sep.from();
    if (sep) |c| {
        if (!validFormatPad(c)) return error.InvalidArgument;
    }

    const sign: []const u8 = if (digits.len > 0 and digits[0] == '-') digits[0..1] else "";
    const body = digits[sign.len..];
    // Only the whole part is grouped: `1,234.5678`. A mantissa ends at its exponent (`2e20`).
    const whole = std.mem.indexOfAny(u8, body, if (float) ".e" else ".") orelse body.len;
    const nseps = if (sep != null and whole > 0) (whole - 1) / group else 0;
    const n = sign.len + body.len + nseps;
    const res = try heap.init_astr_undef(@max(width, n));
    const dst = res.mutSlice();
    const npad = dst.len - n;
    // A `0` pad reads as more digits, so it goes after the sign.
    if (pad == '0') {
        @memcpy(dst[0..sign.len], sign);
        @memset(dst[sign.len .. sign.len + npad], pad);
    } else {
        @memset(dst[0..npad], pad);
        @memcpy(dst[npad .. npad + sign.len], sign);
    }
    var i = npad + sign.len;
    for (body, 0..) |d, j| {
        if (nseps > 0 and j > 0 and j < whole and (whole - j) % group == 0) {
            dst[i] = sep.?;
            i += 1;
        }
        dst[i] = d;
        i += 1;
    }
    return res;
}

/// Digits between separators: 3 in decimal, 4 in the other bases (Python's `,` and `_` groups).
fn digitGroup(base: u8) usize {
    return if (base == 10) 3 else 4;
}

pub fn intFmtExt(heap: *cy.Heap, val: i64, format: NumberFormat, opts: cy.heap.NumberFormatConfig) !cy.heap.Str {
    if (format == .asc) {
        if (val < 0 or val > 127) {
            return error.InvalidArgument;
        }
        const uchar: u8 = @intCast(val);
        return heap.init_astr(&.{uchar});
    } else {
        const base: u8 = switch (format) {
            .bin => 2,
            .oct => 8,
            .dec => 10,
            .hex => 16,
            else => return error.InvalidArgument,
        };
        // 65 bytes hold any `i64` in base 2 with a sign.
        var buf: [65]u8 = undefined;
        // A negative number is written as a `-` and the digits of its magnitude in every base, so that
        // `int.parse(s, format)` reads it back. `ufmt` writes the two's complement bits instead. The magnitude is a u64
        // so that no `+` is emitted.
        const sign: usize = if (val < 0) 1 else 0;
        buf[0] = '-';
        const n = sign + std.fmt.printInt(buf[sign..], @abs(val), base, .lower, .{});
        return initPaddedDigits(heap, buf[0..n], digitGroup(base), false, opts);
    }
}

pub fn rawFmtExt(t: *cy.Thread, val: u64, format: NumberFormat, opts: cy.heap.NumberFormatConfig) !cy.heap.Str {
    if (format == .asc) {
        if (val < 0 or val > 127) {
            return error.InvalidArgument;
        }
        const uchar: u8 = @intCast(val);
        return t.heap.init_astr(&.{uchar});
    } else {
        const base: u8 = switch (format) {
            .bin => 2,
            .oct => 8,
            .dec => 10,
            .hex => 16,
            else => return error.InvalidArgument,
        };
        // 64 digits hold any `u64` in base 2.
        var buf: [64]u8 = undefined;
        const n = std.fmt.printInt(&buf, val, base, .lower, .{});
        return initPaddedDigits(&t.heap, buf[0..n], digitGroup(base), false, opts);
    }
}

test "intFmtExt pads past the digits buffer." {
    // An eval loads the core types that the string heap objects need.
    const cvm = C.vm_initx(std.testing.allocator);
    defer C.vm_deinit(cvm);
    var eval_res: C.EvalResult = undefined;
    try std.testing.expectEqual(C.Success, C.vm_eval(cvm, "_ = 1", &eval_res));
    const vm: *cy.VM = @ptrCast(@alignCast(cvm));
    const heap = &vm.main_thread.heap;

    const plain = try intFmtExt(heap, -42, .dec, .{});
    defer heap.destructStr(&plain);
    try std.testing.expectEqualStrings("-42", plain.slice());

    // A width beyond 64 digits. With a fixed buffer this aborted the host.
    const wide = try intFmtExt(heap, 255, .hex, .{ .pad = .some('0'), .width = .some(100) });
    defer heap.destructStr(&wide);
    try std.testing.expectEqual(100, wide.slice().len);
    try std.testing.expect(std.mem.allEqual(u8, wide.slice()[0..98], '0'));
    try std.testing.expectEqualStrings("ff", wide.slice()[98..]);

    const short = try intFmtExt(heap, 12345, .dec, .{ .width = .some(2) });
    defer heap.destructStr(&short);
    try std.testing.expectEqualStrings("12345", short.slice());

    const spaced = try intFmtExt(heap, -5, .dec, .{ .width = .some(4) });
    defer heap.destructStr(&spaced);
    try std.testing.expectEqualStrings("  -5", spaced.slice());

    const grouped = try intFmtExt(heap, -1234567, .dec, .{ .sep = .some(',') });
    defer heap.destructStr(&grouped);
    try std.testing.expectEqualStrings("-1,234,567", grouped.slice());

    const zeros = try intFmtExt(heap, -42, .dec, .{ .pad = .some('0'), .width = .some(6) });
    defer heap.destructStr(&zeros);
    try std.testing.expectEqualStrings("-00042", zeros.slice());

    const hex = try intFmtExt(heap, 0xdeadbeef, .hex, .{ .sep = .some('_'), .width = .some(12) });
    defer heap.destructStr(&hex);
    try std.testing.expectEqualStrings("   dead_beef", hex.slice());

    try std.testing.expectError(error.InvalidArgument, intFmtExt(heap, 1, .dec, .{ .sep = .some(200) }));
    try std.testing.expectError(error.InvalidArgument, intFmtExt(heap, 1, .dec, .{ .width = .some(-1) }));
    try std.testing.expectError(error.InvalidArgument, intFmtExt(heap, 1, .dec, .{ .width = .some(1 << 40) }));
    try std.testing.expectError(error.InvalidArgument, intFmtExt(heap, 1, .dec, .{ .pad = .some(200), .width = .some(3) }));
}

pub fn getDeinitObject(t: *cy.Thread) anyerror!C.Ret {
    const ret = t.ret(u64);
    const obj = t.param(*cy.HeapObject);
    const type_ = t.c.vm.sema.getType(obj.getTypeId());
    const func_ = type_.deinit_obj orelse {
        return t.ret_panic("Missing deinitObject.");
    };
    const sym = t.c.vm.compiler.genSymMap.get(func_) orelse {
        return t.ret_panic("No code was generated for deinitObject.");
    };
    const pc = sym.func.static_pc orelse {
        return t.ret_panic("No code was generated for deinitObject.");
    };
    ret.* = @intFromPtr(pc);
    return C.RetOk;
}

/// `@getSendObject(obj)`: the `@sendObject` of the type of `obj` (`docs/decisions/project_dyn_send.md`).
pub fn getSendObject(t: *cy.Thread) anyerror!C.Ret {
    const ret = t.ret(u64);
    const obj = t.param(*cy.HeapObject);
    const type_ = t.c.vm.sema.getType(obj.getTypeId());
    const func_ = type_.send_obj orelse {
        return t.ret_panic("Missing sendObject.");
    };
    const sym = t.c.vm.compiler.genSymMap.get(func_) orelse {
        return t.ret_panic("No code was generated for sendObject.");
    };
    const pc = sym.func.static_pc orelse {
        return t.ret_panic("No code was generated for sendObject.");
    };
    ret.* = @intFromPtr(pc);
    return C.RetOk;
}

pub fn getTypeDtor(t: *cy.Thread) anyerror!C.Ret {
    const ret = t.ret(?*anyopaque);
    const type_id: cy.TypeId = @intCast(t.param(i64));
    const type_ = t.c.vm.sema.getType(type_id);
    const dtor = type_.dtor orelse {
        ret.* = null;
        return C.RetOk;
    };
    // A destructor that the program does not reach has no code (`str_t.dtor` is set by `bc_emit.prepareAll`).
    const sym = t.c.vm.compiler.genSymMap.get(dtor) orelse {
        return t.ret_panic("No code was generated for the destructor.");
    };
    const pc = sym.func.static_pc orelse {
        return t.ret_panic("No code was generated for the destructor.");
    };
    ret.* = pc;
    return C.RetOk;
}

const Object = extern struct {
    inner: *cy.HeapObject,
};

pub fn Object_type(t: *cy.Thread) anyerror!C.Ret {
    const ret = t.ret(i64);
    const obj = t.param(*Object);
    ret.* = @intCast(obj.inner.getTypeId());
    return C.RetOk;
}

pub fn retain(t: *cy.Thread) anyerror!C.Ret {
    _ = t.ret(void);
    const obj = t.param(*cy.HeapObject);
    t.heap.retainObject(obj);
    return C.RetOk;
}

pub fn releaseOnly(t: *cy.Thread) anyerror!C.Ret {
    const ret = t.ret(bool);
    const obj = t.param(*cy.HeapObject);
    const free_ = t.heap.releaseOnly(obj);
    ret.* = free_;
    return C.RetOk;
}

pub fn f32_to_f64(t: *cy.Thread) callconv(.c) C.Ret {
    const ret = t.ret(f64);
    ret.* = @floatCast(t.param(f32));
    return C.RetOk;
}

pub fn f64_to_f32(t: *cy.Thread) callconv(.c) C.Ret {
    const ret = t.ret(f32);
    ret.* = @floatCast(t.param(f64));
    return C.RetOk;
}
