const std = @import("std");
const dynlib = @import("../dynlib.zig");
const stdx = @import("stdx");
const builtin = @import("builtin");
const cy = @import("../cyber.zig");
const sema = cy.sema;
const tcc = @import("tcc");
const C = @import("../capi.zig");
const core = @import("../builtins/core.zig");
const os = @import("../std/os.zig");
const bc = @import("../bc_emit.zig");
const os_mod = @import("../std/os.zig");
const ffi_tramp = @import("ffi_tramp.zig");

const Src = @embedFile("c.cy");

const types = [_]struct { []const u8, C.BindType }{
    .{ "u32", C.TYPE_CREATE(createU32Type) },
    .{ "variadic", C.TYPE_CREATE(createVariadicType) },
};

comptime {
    @export(&bind, .{ .name = "cl_mod_bind_c", .linkage = .strong });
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

const funcs = [_]struct{[]const u8, C.BindFunc}{
    .{"@initBindLib", core.zErrFunc(initBindLib)},
    .{"include",  core.zErrConstEvalFunc(import)},
    .{"blocking_begin", core.zErrFunc(core.blocking_begin)},
    .{"blocking_end", core.zErrFunc(core.blocking_end)},
    .{"flag",     core.zErrConstEvalFunc(flag)},
    .{"bind_lib",  core.zErrConstEvalFunc(bind_lib)},
    .{"from_strz", core.zErrFunc(from_strz)},
    .{"to_strz",   core.zErrFunc(to_strz)},
};

/// Call `dlopen` for each chunk that needs it and assume `dlopen` caches duplicate libraries.
fn getDynLib(vm: *cy.VM, c: *cy.Chunk) !*dynlib.DynLib {
    const lib = try vm.alloc.create(dynlib.DynLib);
    errdefer vm.alloc.destroy(lib);
    if (c.bind_lib) |path| {
        var final_path: C.Bytes = undefined;
        if (!vm.compiler.dl_resolver.?(@ptrCast(vm), C.to_bytes(path), &final_path)) {
            // The host's resolver refused the path. This used to abort the host.
            std.debug.print("{s}\nCannot resolve {s}.\n", .{ c.srcUri, path });
            return error.FileNotFound;
        }
        defer C.vm_freeb(@ptrCast(vm), C.from_bytes(final_path));
        lib.* = os.dlopen(C.from_bytes(final_path)) catch |err| {
            std.debug.print("{s}\nCannot dlopen {s}.\n", .{ c.srcUri, path });
            return err;
        };
    } else {
        if (builtin.target.os.tag == .macos) {
            const exe = try std.process.executablePathAlloc(stdx.io(), vm.alloc);
            defer vm.alloc.free(exe);
            lib.* = os.dlopen(exe) catch |err| {
                std.debug.print("Cannot dlopen {s}.\n", .{exe});
                return err;
            };
        } else if (builtin.target.os.tag == .windows) {
            // Windows: GetModuleHandleW(null) returns handle to current executable
            // This is equivalent to dlopen(NULL) on Unix systems
            lib.* = dynlib.DynLib.openSelf() catch |err| {
                std.debug.print("Cannot get module handle for self exe.\n", .{});
                return err;
            };
        } else {
            lib.* = os.dlopen("") catch |err| {
                std.debug.print("Cannot dlopen main.\n", .{});
                return err;
            };
        }
    }
    try vm.dyn_libs.append(vm.alloc, lib);
    return lib;
}

/// Creates the TCC state of one `initBindLib` call. The VM keeps the state until the VM is destroyed, because the
/// bound functions run its code.
fn newTccState(vm: *cy.VM) !*tcc.TCCState {
    const state = tcc.tcc_new() orelse return error.OutOfMemory;
    errdefer tcc.tcc_delete(state);
    // Don't include libtcc1.a.
    _ = tcc.tcc_set_options(state, "-nostdlib");
    _ = tcc.tcc_set_output_type(state, tcc.TCC_OUTPUT_MEMORY);
    try vm.tcc_states.append(vm.alloc, state);
    return state;
}

/// Whether there is something for `initBindLib` to compile: an extern function, an extern variable, a variant of a
/// variadic function or the dispatch of an extern function pointer type that no earlier call bound.
fn hasUnbound(c: *cy.Compiler) !bool {
    for (c.chunks.items) |chunk| {
        if (!chunk.has_extern_func or !chunk.rt_ready) {
            continue;
        }
        if (!chunk.extern_vars_bound) return true;
        for (chunk.funcs.items) |func| {
            if (func.type == .extern_ and func.data.extern_.vm_variadic) continue;
            if (waitsForReach(chunk, func)) continue;
            if (!try isBound(c, func)) return true;
        }
    }
    for (c.sema.types.items) |type_| {
        if (type_.kind() == .func_ptr) {
            const func_ptr = type_.cast(.func_ptr);
            if (func_ptr.extern_is_called) {
                const id = try bc.ensureExternFuncPtrDispatch(c, func_ptr);
                if (c.vm.funcSyms.items[id].type == .null) return true;
            }
        }
    }
    return false;
}

/// Whether an extern function of a standard module is left unbound until IR calls it or takes it as a value
/// (`FuncInfo.reached`, `Chunk.lazy_bodies`). `use os` declares about 50 libc functions and a script calls a few of
/// them. Compiling the C glue of all of them took about 1 ms of every run. When a later eval of a session reaches such
/// a function, that eval binds it (`hasUnbound`).
/// Two kinds of functions never wait: an extern function with a body, because C calls it, and a variadic one, because
/// its variants declare it.
fn waitsForReach(chunk: *cy.Chunk, func: *cy.Func) bool {
    if (func.type != .extern_ or !chunk.lazy_bodies or func.info.reached) return false;
    return !func.data.extern_.has_impl and !func.data.extern_.vm_variadic;
}

/// Whether an earlier `initBindLib` of this VM bound `func`. In a `persist_main` session a later eval can load a
/// module with extern functions. The functions of the earlier evals then keep the bindings they have.
fn isBound(c: *cy.Compiler, func: *cy.Func) !bool {
    if (func.type == .extern_) {
        // A variadic extern function has no binding of its own. Every state declares it for the variants
        // that call it.
        if (func.data.extern_.vm_variadic) return false;
        const entry = try bc.ensureExternFunc(c, func);
        return c.vm.funcSyms.items[entry.id].type != .null;
    } else if (func.type == .vm_extern_variant) {
        const id = try bc.ensureFunc(c, func);
        return c.vm.funcSyms.items[id].type != .null;
    }
    return true;
}

fn genFunc(c: *cy.cgen.Chunk, lib: *dynlib.DynLib, state: *tcc.TCCState, w: anytype, func: *cy.Func) !void {
    if (func.type == .extern_) {
        try cy.cgen.genFuncForwardDecl(c, w, func);
        if (func.data.extern_.has_impl) {
            if (func.data.extern_.vm_variadic) {
                return error.TODO;
            }
            try cy.cgen.genExternToVmFunc(c, w, func, @ptrCast(func.decl));
        } else {
            const extern_name = func.data.extern_.externName();
            const extern_namez = try c.alloc.dupeSentinel(u8, extern_name, 0);
            defer c.alloc.free(extern_namez);
            const ptr = lib.lookup(*anyopaque, extern_namez) orelse {
                std.debug.print("Missing symbol `{s}`.", .{extern_name});
                return error.MissingSymbol;
            };
            _ = tcc.tcc_add_symbol(state, extern_namez, ptr);

            if (!func.data.extern_.vm_variadic) {
                try cy.cgen.genVmToExternFunc(c, w, func, func, @ptrCast(func.decl));
            }
        }
    } else if (func.type == .vm_extern_variant) {
        try cy.cgen.genFuncForwardDecl(c, w, func.data.vm_extern_variant.extern_func);
        try cy.cgen.genVmToExternFunc(c, w, func, func.data.vm_extern_variant.extern_func, @ptrCast(func.decl));
    } else {
        return;
    }
}

fn bindExternFuncPtrDispatch(c: *cy.cgen.Compiler, state: *tcc.TCCState, func_ptr: *cy.types.FuncPtr) !void {
    var buf: [32]u8 = undefined;
    const cname = try std.mem.printSentinel(&buf, "cb_func_ptr{}", .{func_ptr.sig.id}, 0);
    const ptr = tcc.tcc_get_symbol(state, cname.ptr) orelse {
        cy.panic("Failed to get symbol.");
    };
    const rt_id = try bc.ensureExternFuncPtrDispatch(c.base, func_ptr);
    const rt_func = cy.vm.FuncSymbol.initHostFunc(@ptrCast(@alignCast(ptr)));
    c.base.vm.funcSyms.items[rt_id] = rt_func;
}

fn bindFunc(c: *cy.cgen.Compiler, state: *tcc.TCCState, func: *cy.Func) !void {
    if (func.type == .extern_ and !func.data.extern_.vm_variadic) {
        const cname = try c.alloc.dupeSentinel(u8, func.data.extern_.externName(), 0);
        defer c.alloc.free(cname);
        const func_ptr = tcc.tcc_get_symbol(state, cname.ptr) orelse {
            cy.panic("Failed to get symbol.");
        };

        const entry = try bc.ensureExternFunc(c.base, func);
        // Bind extern ptr.
        const rt_func = cy.vm.FuncSymbol.initHostFunc(@ptrCast(@alignCast(func_ptr)));
        bc.completeFunc(c.base, entry.id, func, rt_func);
        try c.base.vm.host_funcs.put(c.alloc, @ptrCast(@alignCast(func_ptr)), entry.id);

        if (!func.data.extern_.has_impl) {
            const vm_func_name = try c.alloc.printSentinel("CB_{s}", .{func.data.extern_.externName()}, 0);
            defer c.alloc.free(vm_func_name);
            const vm_func_ptr = tcc.tcc_get_symbol(state, vm_func_name.ptr) orelse {
                cy.panic("Failed to get symbol.");
            };

            // Bind VM host to extern call.
            const vm_func = cy.vm.FuncSymbol.initHostFunc(@ptrCast(@alignCast(vm_func_ptr)));
            bc.completeFunc(c.base, entry.vm_id, func, vm_func);
            try c.base.vm.host_funcs.put(c.alloc, @ptrCast(@alignCast(vm_func_ptr)), entry.vm_id);
        }
    } else if (func.type == .vm_extern_variant) {
        const csym = c.syms.get(func).?;
        const vm_func_name = try c.alloc.printSentinel("{s}", .{csym.name()}, 0);
        defer c.alloc.free(vm_func_name);

        const func_ptr = tcc.tcc_get_symbol(state, vm_func_name.ptr) orelse {
            cy.panic("Failed to get symbol.");
        };

        const id = try bc.ensureFunc(c.base, func);
        const rt_func = cy.vm.FuncSymbol.initHostFunc(@ptrCast(@alignCast(func_ptr)));
        bc.completeFunc(c.base, id, func, rt_func);
        try c.base.vm.host_funcs.put(c.alloc, @ptrCast(@alignCast(func_ptr)), id);
    } else {
        return;
    }
}

fn externWithoutFFI(t: *cy.Thread) callconv(.c) C.Ret {
    return t.ret_panic("Calling an extern function requires FFI, which this build disables (-Dffi=false).");
}

/// Without TCC there is no C glue for extern functions. Bind their VM entries to a panic
/// so that a call reports the missing FFI instead of jumping to a null function.
fn bindExternFuncsWithoutFFI(c: *cy.Compiler) !void {
    const vm_func = cy.vm.FuncSymbol.initHostFunc(@ptrCast(@alignCast(&externWithoutFFI)));
    for (c.chunks.items) |chunk| {
        // A chunk of a failed compile has no code (`Compiler.carryFailedCompile`).
        if (!chunk.has_extern_func or !chunk.rt_ready) {
            continue;
        }
        for (chunk.funcs.items) |func| {
            var id: u32 = undefined;
            if (func.type == .extern_ and !func.data.extern_.vm_variadic) {
                if (func.data.extern_.has_impl) {
                    continue;
                }
                id = (try bc.ensureExternFunc(c, func)).vm_id;
            } else if (func.type == .vm_extern_variant) {
                id = try bc.ensureFunc(c, func);
            } else {
                continue;
            }
            if (c.vm.funcSyms.items[id].type == .null) {
                bc.completeFunc(c, id, func, vm_func);
            }
        }
    }
    for (c.sema.types.items) |type_| {
        if (type_.kind() == .func_ptr) {
            const func_ptr = type_.cast(.func_ptr);
            if (func_ptr.extern_is_called) {
                const id = try bc.ensureExternFuncPtrDispatch(c, func_ptr);
                c.vm.funcSyms.items[id] = vm_func;
            }
        }
    }
}

/// Returns the library of a chunk. Each `initBindLib` opens it once (`getDynLib`).
fn libFor(vm: *cy.VM, libs: *std.AutoHashMapUnmanaged(*cy.Chunk, *dynlib.DynLib), c: *cy.Chunk) !*dynlib.DynLib {
    const res = try libs.getOrPut(vm.alloc, c);
    if (!res.found_existing) {
        res.value_ptr.* = getDynLib(vm, c) catch |err| {
            libs.removeByPtr(res.key_ptr);
            return err;
        };
    }
    return res.value_ptr.*;
}

/// Binds the extern variables, and the extern functions whose signature has a prebuilt trampoline
/// (`ffi_tramp.zig`). Returns whether something is left for TinyCC:
/// - a function with a body that C calls
/// - a variant of a variadic function
/// - a signature without a trampoline
/// - the dispatch of an extern function pointer type
fn bindWithoutTcc(vm: *cy.VM, libs: *std.AutoHashMapUnmanaged(*cy.Chunk, *dynlib.DynLib)) !bool {
    const compiler = vm.compiler;
    var needs_tcc = false;
    for (compiler.chunks.items) |c| {
        // A chunk of a failed compile has no code (`Compiler.carryFailedCompile`).
        if (!c.has_extern_func or !c.rt_ready) {
            continue;
        }
        const lib = try libFor(vm, libs, c);

        for (c.syms.items) |sym| {
            if (sym.type == .extern_var) {
                const extern_var = sym.cast(.extern_var);
                const extern_namez = try vm.alloc.dupeSentinel(u8, extern_var.externName(), 0);
                defer vm.alloc.free(extern_namez);
                const ptr = lib.lookup(*anyopaque, extern_namez) orelse {
                    std.debug.print("Missing symbol `{s}`.", .{extern_var.externName()});
                    return error.MissingSymbol;
                };

                const rt_id = c.compiler.genSymMap.get(sym).?.varSym.id;
                vm.globals.items[rt_id].value.ptr = @ptrCast(@alignCast(ptr));
            }
        }
        c.extern_vars_bound = true;

        for (c.funcs.items) |func| {
            if (waitsForReach(c, func)) continue;
            if (func.type == .extern_ and func.data.extern_.vm_variadic) continue;
            if (try isBound(compiler, func)) continue;
            if (func.type == .extern_ and !func.data.extern_.has_impl) {
                const extern_name = func.data.extern_.externName();
                const extern_namez = try vm.alloc.dupeSentinel(u8, extern_name, 0);
                defer vm.alloc.free(extern_namez);
                const ptr = lib.lookup(*anyopaque, extern_namez) orelse {
                    std.debug.print("Missing symbol `{s}`.", .{extern_name});
                    return error.MissingSymbol;
                };
                if (ffi_tramp.bind(func, ptr)) |vm_func| {
                    // Like `bindFunc`, bind both the C function itself and the entry that the VM calls.
                    const entry = try bc.ensureExternFunc(compiler, func);
                    bc.completeFunc(compiler, entry.id, func, cy.vm.FuncSymbol.initHostFunc(@ptrCast(@alignCast(ptr))));
                    try vm.host_funcs.put(vm.alloc, ptr, entry.id);
                    bc.completeFunc(compiler, entry.vm_id, func, vm_func);
                    try vm.host_funcs.put(vm.alloc, @ptrCast(@constCast(vm_func.data.host_func)), entry.vm_id);
                    continue;
                }
            }
            needs_tcc = true;
        }
    }
    for (compiler.sema.types.items) |type_| {
        if (type_.kind() == .func_ptr) {
            const func_ptr = type_.cast(.func_ptr);
            if (func_ptr.extern_is_called) {
                const id = try bc.ensureExternFuncPtrDispatch(compiler, func_ptr);
                if (vm.funcSyms.items[id].type == .null) needs_tcc = true;
            }
        }
    }
    return needs_tcc;
}

/// First compile C bindings and link with dll symbols.
/// Second iteration, gets the generated symbols and binds them to the VM symbols.
pub fn initBindLib(t: *cy.Thread) !C.Ret {
    if (!cy.hasFFI) {
        try bindExternFuncsWithoutFFI(t.c.vm.compiler);
        performRtRelocations(t.c.vm.compiler);
        return C.RetOk;
    }
    if (!try hasUnbound(t.c.vm.compiler)) {
        // This is a later eval of a session, and it only calls what the earlier evals bound. Only its call sites
        // need the addresses.
        performRtRelocations(t.c.vm.compiler);
        return C.RetOk;
    }
    var libs: std.AutoHashMapUnmanaged(*cy.Chunk, *dynlib.DynLib) = .empty;
    defer libs.deinit(t.alloc);
    if (!try bindWithoutTcc(t.c.vm, &libs)) {
        performRtRelocations(t.c.vm.compiler);
        return C.RetOk;
    }
    var compiler = cy.cgen.Compiler{
        .base = t.c.vm.compiler,
        .alloc = t.alloc,
        .syms = .empty,
        .c_names = .empty,
    };
    defer compiler.deinit();

    // First register the types and functions that will be needed for the C compiler.
    try compiler.createPredefinedSym(compiler.base.sema.bool_t.sym(), "CB_bool");
    try compiler.createPredefinedSym(compiler.base.sema.i32_t.sym(), "CB_i32");
    try compiler.createPredefinedSym(compiler.base.sema.i16_t.sym(), "CB_i16");
    try compiler.createPredefinedSym(compiler.base.sema.i8_t.sym(), "CB_i8");
    try compiler.createPredefinedSym(compiler.base.sema.r8_t.sym(), "CB_byte");
    try compiler.createPredefinedSym(compiler.base.sema.r32_t.sym(), "CB_r32");
    try compiler.createPredefinedSym(compiler.base.sema.r64_t.sym(), "CB_r64");
    try compiler.createPredefinedSym((try t.c.vm.findType("c.variadic")).?.sym(), "...");
    try compiler.createPredefinedSym(compiler.base.sema.void_t.sym(), "CB_void");
    for (t.c.vm.compiler.chunks.items) |c| {
        // A chunk of a failed compile has no code (`Compiler.carryFailedCompile`).
        if (!c.has_extern_func or !c.rt_ready) {
            continue;
        }

        for (c.funcs.items) |func| {
            if (waitsForReach(c, func)) continue;
            if (func.type == .extern_) {
                const extern_name = func.data.extern_.externName();
                try compiler.createSymExact(func, extern_name, false);
            } else if (func.type == .vm_extern_variant) {
                try compiler.createSym(func, func.name());
            } else {
                continue;
            }
            const params = func.sig.params();
            for (params) |param| {
                try compiler.ensureSym(&param.get_type().sym().head);
            }
            try compiler.ensureSym(&func.sig.ret.sym().head);
        }
    }

    // Generate c code.
    var csrc: std.ArrayList(u8) = .empty;
    defer csrc.deinit(t.alloc);
    const w = stdx.listWriter(&csrc, t.alloc);

    try cy.cgen.genVmHeaders(w);

    // Begin func binding generation.

    // Each `initBindLib` compiles into its own state. With one state for the whole VM, the functions of the earlier
    // evals were compiled again, which failed with 'defined twice' and ended the host.
    const state = try newTccState(t.c.vm);

    for (t.c.vm.compiler.chunks.items) |c| {
        // A chunk of a failed compile has no code (`Compiler.carryFailedCompile`).
        if (!c.has_extern_func or !c.rt_ready) {
            continue;
        }

        const lib = try libFor(t.c.vm, &libs, c);

        var chunk_gen = cy.cgen.Chunk.init(&compiler, c);

        for (c.funcs.items) |func| {
            if (waitsForReach(c, func)) continue;
            if (try isBound(compiler.base, func)) continue;
            try genFunc(&chunk_gen, lib, state, w, func);
        }
    }
    var chunk_gen = cy.cgen.Chunk.init(&compiler, compiler.base.main_chunk);
    for (compiler.base.sema.types.items) |type_| {
        if (type_.kind() == .func_ptr) {
            const func_ptr = type_.cast(.func_ptr);
            if (func_ptr.extern_is_called) {
                try cy.cgen.gen_extern_func_ptr_wrapper(&chunk_gen, w, func_ptr);
            }
        }
    }

    try w.writeByte(0);
    if (cy.cgen.DumpCGen) {
        try cy.cgen.dumpSource(csrc.items);
    }

    if (tcc.tcc_compile_string(state, csrc.items.ptr) == -1) {
        cy.panic("Failed to compile c source.");
    }

    // const __floatundisf = @extern(*anyopaque, .{ .name = "__floatundisf", .linkage = .Strong });
    if (builtin.target.cpu.arch != .aarch64) {
        _ = tcc.tcc_add_symbol(state, "__fixunsdfdi", __fixunsdfdi);
        _ = tcc.tcc_add_symbol(state, "__floatundidf", __floatundidf);
    }
    // _ = tcc.tcc_add_symbol(state, "__floatundisf", __floatundisf);
    // _ = tcc.tcc_add_symbol(state, "printf", std.c.printf);
    // _ = tcc.tcc_add_symbol(state, "exit", std.c.exit);
    // _ = tcc.tcc_add_symbol(state, "breakpoint", breakpoint);
    // _ = tcc.tcc_add_symbol(state, "icyAllocObject", cAllocObject);
    _ = tcc.tcc_add_symbol(state, "host_new_obj_init", cy.cgen.host_new_obj_init);
    _ = tcc.tcc_add_symbol(state, "host_call_func", cy.cgen.host_call_func);
    _ = tcc.tcc_add_symbol(state, "host_ensure_thread", cy.cgen.host_ensure_thread);
    // _ = tcc.tcc_add_symbol(state, "printValue", cPrintValue);
    if (builtin.target.cpu.arch == .aarch64) {
        _ = tcc.tcc_add_symbol(state, "memmove", cy.cgen.memmove);
    }

    if (tcc.tcc_relocate(state, tcc.TCC_RELOCATE_AUTO) < 0) {
        cy.panic("Failed to relocate compiled code.");
    }

    for (t.c.vm.compiler.chunks.items) |c| {
        // A chunk of a failed compile has no code (`Compiler.carryFailedCompile`).
        if (!c.has_extern_func or !c.rt_ready) {
            continue;
        }

        // Bind VM function pointers.
        for (c.funcs.items) |func| {
            if (waitsForReach(c, func)) continue;
            if (try isBound(compiler.base, func)) continue;
            try bindFunc(&compiler, state, func);
        }
    }

    for (compiler.base.sema.types.items) |type_| {
        if (type_.kind() == .func_ptr) {
            const func_ptr = type_.cast(.func_ptr);
            if (func_ptr.extern_is_called) {
                try bindExternFuncPtrDispatch(&compiler, state, func_ptr);
            }
        }
    }

    performRtRelocations(t.c.vm.compiler);
    return C.RetOk;
}

/// Writes the bound extern function and variable addresses into the call sites.
fn performRtRelocations(compiler: *cy.Compiler) void {
    for (compiler.chunks.items) |c| {
        // A chunk of a failed compile has no code (`Compiler.carryFailedCompile`).
        if (!c.rt_ready) continue;
        for (c.rt_relocations.items) |rel| {
            const ptr: *align(2) [6]u8 = @ptrCast(&c.buf.ops.items[rel.pc]);
            switch (rel.kind) {
                .extern_func_ptr => {
                    const rt_id = c.compiler.genSymMap.get(rel.data.extern_func_ptr).?.func.id;
                    const func_ptr = c.vm.funcSyms.items[rt_id].data.host_func;
                    const addr: u48 = @intCast(@intFromPtr(func_ptr));
                    std.mem.writeInt(u48, ptr, addr, .little);
                },
                .func => {
                    if (rel.data.func.type == .extern_) {
                        // An extern function with a body does not get here. A call of it is a `call` of its VM body
                        // with a static relocation (`bc_emit.pushCall`, N-104). Its C entry is not a VM host
                        // function.
                        std.debug.assert(!rel.data.func.data.extern_.has_impl);
                        const id = c.compiler.genSymMap.get(rel.data.func).?.extern_func.vm_id;
                        const func_ptr = c.vm.funcSyms.items[id].data.host_func;
                        const addr: u48 = @intCast(@intFromPtr(func_ptr));
                        std.mem.writeInt(u48, ptr, addr, .little);
                    } else {
                        const id = c.compiler.genSymMap.get(rel.data.func).?.func.id;
                        const func_ptr = c.vm.funcSyms.items[id].data.host_func;
                        const addr: u48 = @intCast(@intFromPtr(func_ptr));
                        std.mem.writeInt(u48, ptr, addr, .little);
                    }
                },
                .global => {
                    const addr: u48 = @intCast(@intFromPtr(c.vm.globals.items[rel.data.global].value.ptr));
                    std.mem.writeInt(u48, ptr, addr, .little);
                },
            }
        }
    }
}

fn createVariadicType(vm: ?*C.VM, c_mod: ?*C.Sym, decl: ?*C.Node) callconv(.c) ?*C.Type {
    _ = vm;
    _ = decl;
    const chunk_sym = cy.Sym.fromC(c_mod).cast(.chunk);
    const c = chunk_sym.chunk;

    const new_t = c.sema.createType(.c_variadic, .{}) catch |err| return cy.compiler.failCreateType(c, err);
    return @ptrCast(new_t);
}

fn createU32Type(vm: ?*C.VM, c_mod: ?*C.Sym, decl: ?*C.Node) callconv(.c) ?*C.Type {
    _ = vm;
    _ = decl;
    const chunk_sym = cy.Sym.fromC(c_mod).cast(.chunk);
    const c = chunk_sym.chunk;

    const new_t = c.sema.createType(.int, .{ .bits = 32 }) catch |err| return cy.compiler.failCreateType(c, err);
    return @ptrCast(new_t);
}

pub fn from_strz(t: *cy.Thread) !C.Ret {
    if (cy.isWasm) return t.ret_panic("This is not supported.");
    const ret = t.ret(cy.heap.Str);
    const ptr = t.param([*]const u8);
    const bytes = std.mem.span(@as([*:0]const u8, @ptrCast(ptr)));
    ret.* = try t.heap.init_str(bytes);
    return C.RetOk;
}

fn to_strz(t: *cy.Thread) !C.Ret {
    if (cy.isWasm) return t.ret_panic("This is not supported.");
    const ret = t.ret([*]u8);
    const str = t.param(cy.heap.Str);
    defer t.heap.destructStr(&str);
    const slice = str.slice();
    const new: [*]u8 = @ptrCast(std.c.malloc(slice.len + 1));
    @memcpy(new[0..slice.len], slice);
    new[slice.len] = 0;
    ret.* = new;
    return C.RetOk;
}

pub fn bind_lib(c: *cy.Chunk, ctx: *cy.ConstEvalContext) !cy.TypeValue {
    const opt_path = ctx.args[0].asPtr(?*cy.heap.EvalStr);
    defer c.heap.release_object_opt(@ptrCast(opt_path));
    c.has_bind_lib = true;
    if (c.bind_lib) |dl_bind| {
        c.alloc.free(dl_bind);
    }
    c.bind_lib = null;
    if (opt_path) |path| {
        const new_dl_bind = try c.alloc.dupe(u8, path.slice());
        c.bind_lib = new_dl_bind;
    }
    return cy.TypeValue.init(c.sema.void_t, cy.Value.Void);
}

pub fn import(c: *cy.Chunk, ctx: *cy.ConstEvalContext) !cy.TypeValue {
    const spec = ctx.args[0].as_eval_str();
    defer c.heap.release(ctx.args[0]);
    const dupe = try c.alloc.dupe(u8, spec);
    try c.compiler.c_includes.append(c.alloc, dupe);
    return cy.TypeValue.init(c.sema.void_t, cy.Value.Void);
}

pub fn flag(c: *cy.Chunk, ctx: *cy.ConstEvalContext) !cy.TypeValue {
    const str = ctx.args[0].as_eval_str();
    defer c.heap.release(ctx.args[0]);
    const dupe = try c.alloc.dupe(u8, str);
    try c.compiler.c_flags.append(c.alloc, dupe);
    return cy.TypeValue.init(c.sema.void_t, cy.Value.Void);
}

pub extern fn __floatundidf(u64) f64;
pub extern fn __fixunsdfdi(f64) u64;
