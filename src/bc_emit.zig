//! Bytecode emitter: writes ops into a chunk's `ByteCodeBuffer` and keeps the state around them. Registers and
//! frames (`Proc`, `Block`, `reserve_reg`, `pop_regs`), the pointer layout of a frame (`ptr_layout_builder`,
//! `ptr_table`), calls and returns, relocations, debug symbols, function symbols and vtables.
//! It does not walk any IR: a generator (`bc_gen.zig` for the tree IR) drives it. See
//! `docs/specs/2026-12-14-mid-ir-plan.md` step 0.

const std = @import("std");
const cy = @import("cyber.zig");
const log = cy.log.scoped(.bc_emit);
const ir = cy.ir;
const sema = cy.sema;
const types = cy.types;
const bt = types.BuiltinTypes;
const v = cy.fmt.v;
const vmc = cy.vmc;
const ast = cy.ast;

const Chunk = cy.chunk.Chunk;

pub const Reg = u16;

/// Prepares the types, symbols, functions and vtables of the chunks that are new to this compile, before any of
/// them is generated.
pub fn prepareAll(c: *cy.Compiler) !void {
    // Prepare types.
    for (c.newTypes(), c.type_start..) |stype, typeId| {
        _ = typeId;
    
        if (stype.kind() == .null) {
            // Skip placeholders.
            continue;
        }
        log.tracev("prep type: {s}", .{stype.name()});

        switch (stype.kind()) {
            .eval_ref,
            .eval_int,
            .c_variadic,
            .c_union,
            .never,
            .generic_vector,
            .generic,
            .generic_trait,
            .struct_t,
            .dyn_trait,
            .borrow_trait,
            .ref_trait,
            .void,
            .bool,
            .raw,
            .int,
            .float,
            .partial_vector,
            .vector,
            .option,
            .result,
            .func,
            .func_sym,
            .func_ptr,
            .choice,
            .pointer,
            .borrow,
            .ex_borrow,
            .enum_t => {},
            .null,
            .bare => {
                return error.Unexpected;
            },
        }
    }

    // Register intrinsics.
    // Made by the first body that destroys a `str`. Every compile so far has one, in core.
    if (c.sema.str_t.dtor) |dtor| dtor.info.gen_intrinsic = @backingInt(Intrinsic.dtor_str);
    (try sema.getEqFunc(c.main_chunk, c.sema.str_t, null)).info.gen_intrinsic = @backingInt(Intrinsic.cmp_str);
    if (c.sema.str_t.copy_ctor) |copy_ctor| {
        if (!c.sema.str_t.info.copy_user) {
            copy_ctor.info.gen_intrinsic = @backingInt(Intrinsic.copy_str);
        }
    }

    for (c.newChunks()) |chunk| {
        log.tracev("prep chunk", .{});

        // Perform big allocation for instruction buffer for more consistent heap allocation.
        try chunk.buf.ops.ensureTotalCapacityPrecise(c.alloc, 4096 / 2);

        for (chunk.syms.items) |sym| {
            try prepareSym(c, sym);
        }
        for (chunk.funcs.items) |func| {
            try prepareFunc(c, func);
        }
    }
    // What a failed compile left behind is generated with the main chunk (`Compiler.carry_funcs`).
    for (c.carry_syms.items) |sym| {
        try prepareSym(c, sym);
    }
    for (c.carry_funcs.items) |func| {
        try prepareFunc(c, func);
    }

    for (c.newChunks()) |chunk| {
        for (chunk.syms.items) |sym| {
            try reserveVtables(c, sym);
        }
    }
    for (c.carry_syms.items) |sym| {
        try reserveVtables(c, sym);
    }
}

/// Ends the generation of a chunk: the code is final, so the function pcs are fixed and the debug table gets the
/// chunk's entry. `funcs` gives each function whose code the chunk holds (`next() ?*cy.Func`).
pub fn finishChunk(c: *Chunk, funcs: anytype) !void {
    // The code of the chunk is final. Give back the room of the first allocation (`prepareAll`) before the pcs
    // are taken: a session keeps the chunk of every eval.
    if (c.buf.ops.items.len > 0) c.buf.ops.shrinkAndFree(c.alloc, c.buf.ops.items.len);

    // Get stable func pcs after final buffer size.
    var it = funcs;
    while (it.next()) |func| {
        if (func.type == .extern_) {
            std.debug.assert(func.data.extern_.has_impl);
            const res = c.compiler.genSymMap.get(func).?;
            const id = res.extern_func.vm_id;
            const pc = res.extern_func.vm_pc;
            c.vm.funcSyms.items[id].data.func.pc = c.buf.ops.items.ptr + pc;
        } else {
            const res = c.compiler.genSymMap.getPtr(func).?;
            const id = res.func.id;
            res.func.static_pc = c.buf.ops.items.ptr + res.func.pc;
            c.vm.funcSyms.items[id].data.func.pc = c.buf.ops.items.ptr + res.func.pc;
        }
    }

    // Insert debug table entry in order.
    const S = struct {
        fn compare(context: [*]cy.Inst, item: cy.DebugTableEntry) std.math.Order {
            return std.math.order(@intFromPtr(context), @intFromPtr(item.ptr));
        }
    };
    const idx = std.sort.lowerBound(cy.DebugTableEntry, c.compiler.debug_tables.items, c.buf.ops.items.ptr, S.compare);
    try c.compiler.debug_tables.insert(c.alloc, idx, .{
        .chunk = c,
        .ptr = c.buf.ops.items.ptr,
    });
}

/// After every new chunk was generated: static relocations, vtables and the runtime type info.
pub fn finishAll(c: *cy.Compiler) !void {
    // Perform static relocations.
    for (c.newChunks()) |chunk| {
        for (chunk.relocations.items) |rel| {
            const ptr: *align(2) [6]u8 = @ptrCast(&chunk.buf.ops.items[rel.pc]);
            switch (rel.kind) {
                .extern_func_ptr => {
                    return error.Unexpected;
                },
                .func => {
                    const addr: u48 = @intCast(@intFromPtr(c.genSymMap.get(rel.data.func).?.func.static_pc));
                    std.mem.writeInt(u48, ptr, addr, .little);
                },
                .global => {
                    const addr: u48 = @intCast(@intFromPtr(c.vm.globals.items[rel.data.global].value.ptr));
                    std.mem.writeInt(u48, ptr, addr, .little);
                },
            }
        }

        for (chunk.syms.items) |sym| {
            fillVtables(c, chunk, sym);
        }
    }
    // The carried methods were generated in the main chunk.
    for (c.carry_syms.items) |sym| {
        fillVtables(c, c.main_chunk, sym);
    }

    // Update runtime type info.
    if (cy.Trace) {
        c.vm.c.rw_lock.write_lock();
        defer c.vm.c.rw_lock.write_unlock();

        if (c.vm.types.items.len == 0) {
            // Reserve null type.
            try c.vm.types.ensureUnusedCapacity(c.alloc, 1);
            const name = try c.alloc.dupe(u8, "<null>");
            c.vm.types.appendAssumeCapacity(.{ .name_ptr = name.ptr, .name_len = name.len });
        }
        // Every type without a name yet, by id. A failed compile adds types and generates nothing.
        const unnamed = c.sema.types.items[c.vm.types.items.len..];
        // Reserved first, so that a name that was allocated is always handed to `vm.types`.
        try c.vm.types.ensureUnusedCapacity(c.alloc, unnamed.len);
        for (unnamed) |type_| {
            const name = try c.sema.allocTypeName(type_);
            c.vm.types.appendAssumeCapacity(.{ .name_ptr = name.ptr, .name_len = name.len });
        }

        c.vm.c.types_ptr = @ptrCast(c.vm.types.items.ptr);
        c.vm.c.types_len = c.vm.types.items.len;
    }

    for (c.newChunks()) |chunk| {
        chunk.rt_ready = true;
        chunk.freeEmptyStacks();
    }
}

pub const VtableKey = packed struct {
    type: cy.TypeId,
    trait: cy.TypeId,
};

pub const Intrinsic = enum {
    null,
    dtor_str,
    cmp_str,
    copy_str,
};

pub fn reserveVtables(c: *cy.Compiler, sym: *cy.Sym) !void {
    if (sym.type != .type) return;
    const type_sym = sym.cast(.type);
    // rt funcs have been reserved. Create impl vtables.
    const impl_t = type_sym.type;
    for (impl_t.impls()) |impl| {
        // Reserved first, so that a vtable that was allocated is always handed to `vm.vtables`.
        try c.vm.vtables.ensureUnusedCapacity(c.alloc, 1);
        try c.gen_vtables.ensureUnusedCapacity(c.alloc, 1);
        const vtable = try c.alloc.alloc(u64, impl.funcs.len);
        const vtable_idx = c.vm.vtables.items.len;
        c.vm.vtables.appendAssumeCapacity(vtable);
        c.gen_vtables.putAssumeCapacity(VtableKey{ .type = impl_t.id(), .trait = impl.trait.base.id() }, @intCast(vtable_idx));
    }
}

/// `chunk` is the chunk whose code holds the methods.
pub fn fillVtables(c: *cy.Compiler, chunk: *cy.Chunk, sym: *cy.Sym) void {
    if (sym.type != .type) return;
    const type_sym = sym.cast(.type);
    const impl_t = type_sym.type;
    for (impl_t.impls()) |impl| {
        const vtable_idx = c.gen_vtables.get(VtableKey{ .type = impl_t.id(), .trait = impl.trait.base.id() }).?;
        const vtable = c.vm.vtables.items[vtable_idx];
        for (impl.funcs, 0..) |func, i| {
            // A host function has no bytecode: the entry is the function pointer with the top bit set (`zCallTrait`).
            vtable[i] = if (func.type == .hostFunc)
                @as(u64, @intFromPtr(func.data.hostFunc.ptr)) | (@as(u64, 1) << 63)
            else
                @intFromPtr(&chunk.buf.ops.items[c.genSymMap.get(func).?.func.pc]);
        }
    }
}

pub fn prepareSym(c: *cy.Compiler, sym: *cy.Sym) !void {
    log.tracev("prep sym: {s}", .{sym.name()});
    switch (sym.type) {
        .hostVar, .extern_var, .userVar => {
            // Reserved first, so that a global that was created is always handed to `vm.globals`, its owner.
            try c.vm.globals.ensureUnusedCapacity(c.alloc, 1);
            try c.genSymMap.ensureUnusedCapacity(c.alloc, 1);
        },
        else => {},
    }
    switch (sym.type) {
        .hostVar => {
            const id = c.vm.globals.items.len;
            const global_sym = try c.alloc.create(cy.vm.GlobalSym);
            var val: []align(8) u8 = &.{};
            val.ptr = @ptrCast(@alignCast(sym.cast(.hostVar).val.?));
            global_sym.* = .init(val, sym);
            c.vm.globals.appendAssumeCapacity(global_sym);
            c.genSymMap.putAssumeCapacityNoClobber(sym, .{ .varSym = .{ .id = @intCast(id) }});
        },
        .extern_var => {
            const id = c.vm.globals.items.len;
            const global_sym = try c.alloc.create(cy.vm.GlobalSym);
            // value ptr is relocated at runtime.
            global_sym.* = .init(&.{}, sym);
            c.vm.globals.appendAssumeCapacity(global_sym);
            c.genSymMap.putAssumeCapacityNoClobber(sym, .{ .varSym = .{ .id = @intCast(id) }});
        },
        .userVar => {
            const id = c.vm.globals.items.len;
            const global_sym = try c.alloc.create(cy.vm.GlobalSym);
            errdefer c.alloc.destroy(global_sym);
            const global_t = sym.getValueType().?;
            // A global with no size (`void`, `[0]int`) still gets a word: an empty allocation has no address that
            // fits the relocation of `finishAll` (N-82).
            const value = try c.alloc.alignedAlloc(u8, .@"8", @max(global_t.size(), 8));
            global_sym.* = .init(value, sym);
            c.vm.globals.appendAssumeCapacity(global_sym);
            c.genSymMap.putAssumeCapacityNoClobber(sym, .{ .varSym = .{ .id = @intCast(id) }});
        },
        .func,
        .const_,
        .template,
        .func_template,
        .ct_value,
        .type,
        .type_const,
        .chunk,
        .field,
        .variant_func,
        .variant_member,
        .enum_case,
        .choice_case,
        .union_case,
        .type_alias,
        .use_alias,
        .module_alias => {},
        else => {
            log.tracev("{}", .{sym.type});
            return error.Unsupported;
        }
    }
}

pub fn prepareFunc(c: *cy.Compiler, func: *cy.Func) !void {
    switch (func.type) {
        .unresolved,
        .reserved,
        .vm_extern_variant,
        .host_builtin,
        .host_const_eval,
        .generic,
        .trait => return,
        .userLambda => {
            if (cy.Trace) {
                const symPath = try cy.sym.allocSymName(&c.sema, c.alloc, func.parent, .{});
                defer c.alloc.free(symPath);
                log.tracev("prep lambda in: {s}", .{symPath});
            }
            _ = try ensureFunc(c, func);
        },
        .hostFunc => {
            if (cy.Trace) {
                const symPath = try cy.sym.allocSymName(&c.sema, c.alloc, func.parent, .{});
                defer c.alloc.free(symPath);
                log.tracev("prep func: {s}", .{symPath});
            }
            const rtFunc = cy.vm.FuncSymbol.initHostFunc(@ptrCast(func.data.hostFunc.ptr));
            const id = try ensureFunc(c, func);
            try c.vm.host_funcs.put(c.alloc, @constCast(@ptrCast(func.data.hostFunc.ptr)), id);
            if (c.vm.funcSyms.items[id].type == .null) {
                completeFunc(c, id, func, rtFunc);
            }
        },
        .userFunc => {
            if (cy.Trace) {
                const symPath = try cy.sym.allocSymName(&c.sema, c.alloc, func.parent, .{});
                defer c.alloc.free(symPath);
                log.tracev("prep func: {s}", .{symPath});
            }
            _ = try ensureFunc(c, func);
            // Func is patched later once funcPc and stackSize is obtained.
        },
        .extern_ => {
            _ = try ensureExternFunc(c, func);
        },
    }
}

pub const ExternFunc = struct {
    id: u32,
    vm_id: u32,

    // For externs with user implementation.
    vm_pc: u32,
};

pub fn ensureExternFunc(c: *cy.Compiler, func: *cy.Func) !ExternFunc {
    const res = try c.genSymMap.getOrPut(c.alloc, func);
    if (!res.found_existing) {
        const id = try c.vm.addFunc(func, func.name(), func.sig, cy.vm.FuncSymbol.initNull());
        const vm_id = try c.vm.addFunc(func, func.name(), func.sig, cy.vm.FuncSymbol.initNull());
        res.value_ptr.* = .{ .extern_func = .{ .id = id, .vm_id = vm_id, .vm_pc = cy.NullId }};
    }
    return res.value_ptr.extern_func;
}

pub fn ensureFunc(c: *cy.Compiler, func: *cy.Func) !u32 {
    const res = try c.genSymMap.getOrPut(c.alloc, func);
    if (!res.found_existing) {
        const id = try c.vm.addFunc(func, func.name(), func.sig, cy.vm.FuncSymbol.initNull());
        res.value_ptr.* = .{ .func = .{ .static_pc = undefined, .id = id, .pc = 0, .end_pc = 0 }};
    }
    return res.value_ptr.func.id;
}

pub fn ensureExternFuncPtrDispatch(c: *cy.Compiler, func_ptr: *cy.types.FuncPtr) !u32 {
    const res = try c.genSymMap.getOrPut(c.alloc, func_ptr);
    if (!res.found_existing) {
        const id = try c.vm.addFunc(null, "extern_func_ptr", func_ptr.sig, cy.vm.FuncSymbol.initNull());
        res.value_ptr.* = .{ .func = .{ .static_pc = undefined, .id = id, .pc = 0, .end_pc = 0 }};
    }
    return res.value_ptr.func.id;
}

pub fn completeFunc(c: *cy.Compiler, id: u32, func: *cy.Func, sym: cy.vm.FuncSymbol) void {
    log.tracev("complete func gen: {s} {}", .{func.name(), id});
    if (c.vm.funcSyms.items[id].type != .null) {
        std.debug.panic("Func already completed: {s} {}", .{func.name(), id});
    }
    c.vm.funcSyms.items[id] = sym;
}

/// A `nops` with a label that the bytecode dump shows.
pub fn pushNopLabel(c: *Chunk, label: []const u8, node: *ast.Node) !void {
    const res = try c.buf.getOrPushConstString(label);
    const ptr_len = (@as(u64, @intFromPtr(res.slice.ptr)) & 0xffffffffffff) | (@as(u64, res.slice.len) << 48);
    const pc = c.buf.ops.items.len;
    try c.pushCode(.nops, &.{ 0, 0, 0, 0 }, node);
    c.buf.setOpArgU64(pc + 1, ptr_len);
}

/// The address of a global into `dst`, through a relocation.
pub fn pushGlobalAddr(c: *Chunk, dst: Reg, global: *cy.Sym, node: *ast.Node) !void {
    const global_id = c.compiler.genSymMap.get(global).?.varSym.id;
    if (cy.Trace) {
        var buf: [128]u8 = undefined;
        const label = try std.mem.print(&buf, "&global {s}", .{global.name()});
        try pushNopLabel(c, label, node);
    }
    const pc = c.buf.len();
    if (global.type != .extern_var and global.getValueType().?.isManaged()) {
        // A global that holds heap values belongs to the main thread: `global_addr` panics in a spawned thread.
        // See `docs/decisions/project_spawn_globals.md`.
        try c.pushFCode(.global_addr, &.{dst, 0, 0, 0, 0, 0, 0, 0}, node);
        c.buf.setOpArgU48(pc + 6, @intCast(@intFromPtr(global)));
    } else {
        try c.pushCode(.const_64, &.{dst, 0, 0, 0, 0}, node);
    }
    if (global.type == .extern_var) {
        try c.rt_relocations.append(c.alloc, .{ .kind = .global, .pc = pc + 2, .data = .{ .global = global_id } });
    } else {
        try c.relocations.append(c.alloc, .{ .kind = .global, .pc = pc + 2, .data = .{ .global = global_id } });
    }
}

pub fn push_addr(c: *Chunk, dst: Reg, reg: Reg, node: *ast.Node) !void {
    try c.pushCode(.addr, &.{ dst, reg }, node);
}

pub fn push_store(c: *cy.Chunk, dst_ptr: Reg, offset: u16, src: Reg, src_t: *cy.Type, node: *ast.Node) !void {
    const size = src_t.size();
    switch (size) {
        32 => {
            try c.pushCode(.store_4w, &.{ dst_ptr, offset, src }, node);
        },
        24 => {
            try c.pushCode(.store_3w, &.{ dst_ptr, offset, src }, node);
        },
        16 => {
            try c.pushCode(.store_2w, &.{ dst_ptr, offset, src }, node);
        },
        8 => {
            try c.pushCode(.store_64, &.{ dst_ptr, offset, src }, node);
        },
        4 => {
            try c.pushCode(.store_32, &.{ dst_ptr, offset, src }, node);
        },
        2 => {
            try c.pushCode(.store_16, &.{ dst_ptr, offset, src }, node);
        },
        1 => {
            try c.pushCode(.store_8, &.{ dst_ptr, offset, src }, node);
        },
        0 => {},
        else => {
            try c.pushCode(.store_n, &.{ dst_ptr, offset, src, @intCast(src_t.size()) }, node);
        },
    }
}

pub fn pushConstStrZPtr(c: *Chunk, str: []const u8, dst: Reg, node: *ast.Node) !void {
    const res = try c.buf.getOrPushConstString(str);
    try genConst64_(c, @intFromPtr(res.slice.ptr), dst, node);
}

/// `const_str` packs the pointer (48 bits) and the length (16 bits) into one u64 operand, so a literal is at most
/// 65535 bytes. A longer one used to have its length silently truncated (F-24).
pub const max_str_literal_len: usize = std.math.maxInt(u16);

pub fn pushConstString(c: *Chunk, str: []const u8, dst: Reg, node: *ast.Node) !void {
    if (str.len > max_str_literal_len) {
        return c.reportErrorFmt("String literal too long. A string literal can have at most {} bytes. Split it and join the parts at runtime.", &.{v(max_str_literal_len)}, node);
    }
    const res = try c.buf.getOrPushConstString(str);
    const ptr_len = (@as(u64, @intFromPtr(res.slice.ptr)) & 0xffffffffffff) | (@as(u64, res.slice.len) << 48);
    const pc = c.buf.ops.items.len;
    try c.pushCode(.const_str, &.{ dst, 0, 0, 0, 0, @intFromBool(res.ascii) }, node);
    c.buf.setOpArgU64(pc + 2, ptr_len);
}

/// A `#[bind]` function that returns an error set (`-> E`) or a result with one (`-> E!T`): the compiler trusts
/// the names of the set (`switch` without `else`), which the host code may not keep to. `chk_err_set` checks the
/// error after the call and panics for a name outside the set. A success only compares the tag.
pub fn push_chk_err_set(c: *Chunk, ret: Reg, func: *cy.Func, node: *ast.Node) !void {
    const ret_t = func.sig.ret;
    const is_result = ret_t.kind() == .result;
    const err_t = if (is_result) ret_t.cast(.result).err_t else ret_t;
    if (cy.types.errSetOf(err_t) == null) return;
    const start = c.buf.ops.items.len;
    try c.pushFCode(.chk_err_set, &.{ ret, @intFromBool(is_result), 0, 0, 0 }, node);
    c.buf.setOpArgU48(start + 3, @intCast(@intFromPtr(func)));
}

/// `push_chk_err_set` after a call through a function value, a function union or a trait (`f('x')` with
/// `f := host.check`): the callee is not known here, and it can be a `#[bind]` function. A script function keeps
/// to its set, so the check never fails. The operand is the return type (mode bit 2).
/// See `docs/decisions/project_error_sets.md` "함수 값으로 부른 `#[bind]`".
pub fn push_chk_err_set_dyn(c: *Chunk, inst: CallInst, ret_t: *cy.Type, node: *ast.Node) !void {
    if (inst.ret.type == .discard) return;
    return push_chk_err_set_dyn_reg(c, inst.ret.reg, ret_t, node);
}

/// `push_chk_err_set_dyn` for the result at `ret`.
pub fn push_chk_err_set_dyn_reg(c: *Chunk, ret: Reg, ret_t: *cy.Type, node: *ast.Node) !void {
    const is_result = ret_t.kind() == .result;
    const err_t = if (is_result) ret_t.cast(.result).err_t else ret_t;
    if (cy.types.errSetOf(err_t) == null) return;
    const start = c.buf.ops.items.len;
    try c.pushFCode(.chk_err_set, &.{ ret, @as(u16, @intFromBool(is_result)) | 2, 0, 0, 0 }, node);
    c.buf.setOpArgU48(start + 3, @intCast(@intFromPtr(ret_t)));
}

pub fn pushCmp(c: *Chunk, val_t: *cy.Type, dst: Reg, left: Reg, right: Reg, node: *ast.Node) !void {
    switch (val_t.id()) {
        bt.Void => {
            try c.pushCode(.true, &.{dst}, node);
        },
        bt.Bool,
        bt.R8,
        bt.I8 => {
            try c.pushCode(.cmp_8, &.{dst, left, right}, node);
        },
        bt.F32 => {
            try c.pushCode(.feq32, &.{dst, left, right}, node);
        },
        bt.F64 => {
            try c.pushCode(.feq, &.{dst, left, right}, node);
        },
        bt.R32,
        bt.I32 => {
            try push_zext(c, left, left, 32, node);
            try push_zext(c, right, right, 32, node);
            try c.pushCode(.cmp, &.{dst, left, right}, node);
        },
        bt.R16,
        bt.I16 => {
            try push_zext(c, left, left, 16, node);
            try push_zext(c, right, right, 16, node);
            try c.pushCode(.cmp, &.{dst, left, right}, node);
        },
        bt.R64,
        bt.Symbol,
        bt.Error,
        bt.I64 => {
            try c.pushCode(.cmp, &.{dst, left, right}, node);
        },
        else => {
            if (cy.types.errSetOf(val_t) != null) {
                // A value of an error set is an `error`.
                try c.pushCode(.cmp, &.{dst, left, right}, node);
                return;
            }
            switch (val_t.kind()) {
                .pointer,
                .func_ptr,
                .enum_t => {
                    if (val_t.size() < 8) {
                        // A 4-byte pointer on wasm32: the upper half of its register is not cleared (a host function
                        // writes 4 bytes, `const_32` 32 bits).
                        const bits: u8 = @intCast(val_t.size() * 8);
                        try push_zext(c, left, left, bits, node);
                        try push_zext(c, right, right, bits, node);
                    }
                    try c.pushCode(.cmp, &.{dst, left, right}, node);
                },
                else => {
                    return c.reportErrorFmt("Unsupported comparison: {}", &.{v(val_t.name())}, node);
                }
            }
        }
    }
}

/// The width of a signed integer type whose `+`, `-`, `*` and unary `-` panic on overflow, else null (`Raw` types,
/// pointers and floats wrap or do not overflow).
pub fn ovfBits(t: *cy.Type) ?u16 {
    if (t.kind() != .int) return null;
    return @intCast(t.cast(.int).bits);
}

/// Where an IR local lives while a proc is generated.
pub const LocalSlot = struct {
    reg: Reg,
    kind: enum(u8) {
        /// `reg` holds the local.
        reg,
        /// A pointer param of an inlined callee whose arg was `&local`: `reg` is that caller local.
        /// Field · deref accesses read its registers, and the pointer itself is materialized with `addr`
        /// only when the param is used as a value.
        addr_of,
    },
};

pub fn local_slot(c: *Chunk, ir_id: u8) LocalSlot {
    const idx = c.inline_local_base + ir_id;
    if (idx >= c.bc_local_map.items.len) {
        std.debug.panic("expected mapping to IR local `{}`.", .{ir_id});
    }
    return c.bc_local_map.items.ptr[idx];
}

pub fn toLocalReg(c: *Chunk, ir_id: u8) Reg {
    const slot = local_slot(c, ir_id);
    if (slot.kind != .reg) {
        std.debug.panic("IR local `{}` is bound to the address of a caller local.", .{ir_id});
    }
    return slot.reg;
}

pub fn push_load_32(c: *cy.Chunk, dst: Reg, src: Reg, src_off: u16, debugNode: *ast.Node) !void {
    try c.pushCode(.load_32, &.{ dst, src, src_off }, debugNode);
}

pub fn push_load_16(c: *cy.Chunk, dst: Reg, src: Reg, src_off: u16, debugNode: *ast.Node) !void {
    try c.pushCode(.load_16, &.{ dst, src, src_off }, debugNode);
}

pub fn push_load_8(c: *cy.Chunk, dst: Reg, src: Reg, src_off: u16, debugNode: *ast.Node) !void {
    try c.pushCode(.load_8, &.{ dst, src, src_off }, debugNode);
}

pub fn push_load_64(c: *cy.Chunk, dst: Reg, src: Reg, offset: u16, debugNode: *ast.Node) !void {
    try c.pushCode(.load_64, &.{ dst, src, offset }, debugNode);
}

pub fn push_load(c: *cy.Chunk, dst: Reg, src_ptr: Reg, src_off: u16, src_t: *cy.Type, node: *ast.Node) !void {
    const size = src_t.size();
    switch (size) {
        32 => {
            try c.pushCode(.load_4w, &.{ dst, src_ptr, src_off }, node);
        },
        24 => {
            try c.pushCode(.load_3w, &.{ dst, src_ptr, src_off }, node);
        },
        16 => {
            try c.pushCode(.load_2w, &.{ dst, src_ptr, src_off }, node);
        },
        8 => {
            try push_load_64(c, dst, src_ptr, src_off, node);
        },
        4 => {
            try push_load_32(c, dst, src_ptr, src_off, node);
        },
        2 => {
            try push_load_16(c, dst, src_ptr, src_off, node);
        },
        1 => {
            try push_load_8(c, dst, src_ptr, src_off, node);
        },
        0 => {},
        else => {
            try c.pushCode(.load_n, &.{ dst, src_ptr, src_off, @intCast(src_t.size()) }, node);
        },
    }
}

/// A closure names each captured register in 15 bits: the high bit marks a value it takes over
/// (`Heap.owned_capture_bit`). A capture in a higher register would be read as another register.
pub fn checkCaptureReg(c: *Chunk, reg: Reg, node: *ast.Node) !void {
    if (reg < cy.heap.owned_capture_bit) return;
    return c.reportErrorFmt("A lambda can capture only the locals in the first 32768 slots of a function frame. Keep large data in a slice (`[]T`).", &.{}, node);
}

pub fn gen_funcptr2(c: *Chunk, dst: Reg, func: *cy.Func, node: *ast.Node) !void {
    switch (func.type) {
        .extern_ => {
            const rt_id = c.compiler.genSymMap.get(func).?.extern_func.id;
            try c.pushCode(.extern_func, &.{ dst, @intCast(rt_id) }, node);
        },
        .hostFunc => {
            const start = c.buf.ops.items.len;
            try c.pushCode(.fn_host, &.{dst, 0, 0, 0}, node);
            c.buf.setOpArgU48(start + 2, @intCast(@intFromPtr(func.data.hostFunc.ptr)));
        },
        .userLambda,
        .userFunc => {
            const start = c.buf.ops.items.len;
            try c.pushCode(.fn_vm, &.{dst, 0, 0, 0}, node);
            try c.relocations.append(c.alloc, .{.kind = .func, .pc = start + 2, .data = .{.func = func}});
        },
        else => {
            @panic("unexpected");
        },
    }
}

/// Reserve params and captured vars.
/// Function frame layout:
/// [ret 1+] [ret_info 1] [ret_pc 1] [ret_fp 1] [callee 1] [params...] [locals...]
/// `callee` is reserved so that function values can call static functions with the same call convention.
/// Captured vars are accessed from the closure in the callee slot.
pub fn reserveFuncSlots(c: *Chunk, params: []align(1) const ir.FuncParam, ret_t: *cy.Type) !void {
    // Reserve return.
    log.tracev("reserve func ret reg size: {}", .{ret_t.reg_size()});
    c.cur_proc.reg_end += @intCast(ret_t.reg_size());
    c.cur_proc.ret_size = @intCast(ret_t.reg_size());

    // Reserve return info, return address, previous frame pointer, and optional callee.
    c.cur_proc.reg_end += 4;

    // Closure local is the callee local.
    c.cur_proc.closure_local = @intCast(c.cur_proc.reg_end - 1);

    c.buf.ptr_layout_builder.clearRetainingCapacity();
    try c.buf.ptr_layout_builder.resize(c.alloc, c.cur_proc.reg_end);
    @memset(c.buf.ptr_layout_builder.items, .{});

    c.bc_local_map.clearRetainingCapacity();

    // Reserve func params.
    for (params, 0..) |param, i| {
        log.tracev("reserve param {s} {}", .{param.name(), i});
        _ = try reserve_local(c, i, param.declType, c.cur_proc.debugNode);
    }

    c.cur_proc.max_regs = c.cur_proc.reg_end;
}

pub fn reserve_local(c: *Chunk, local_id_: usize, local_t: *cy.Type, node: *ast.Node) !Reg {
    const local_id = c.inline_local_base + local_id_;
    if (cy.Trace) {
        if (local_id != c.bc_local_map.items.len) {
            return c.reportErrorFmt("Expected next IR local to be {}, got {}.", &.{v(c.bc_local_map.items.len), v(local_id)}, node);
        }
    }
    std.debug.assert(local_id == c.bc_local_map.items.len);

    const reg = try reserve_reg_at(c, local_t, node);
    try c.bc_local_map.append(c.alloc, .{ .reg = reg, .kind = .reg });
    return reg;
}

/// The register slots of a function frame: returns, call info, parameters, locals and temporaries. A register is a
/// 16-bit operand (N-24).
pub const max_frame_regs: usize = std.math.maxInt(Reg);

pub fn reserve_reg(c: *Chunk, local_t: *cy.Type) !Reg {
    // A temporary is reported at the statement being generated. The statement of an inlined callee belongs to the
    // callee's source, so it is reported at the function instead.
    const node = if (c.inline_ctx == null) c.curNode orelse c.cur_proc.debugNode else c.cur_proc.debugNode;
    return reserve_reg_at(c, local_t, node);
}

pub fn reserve_reg_at(c: *Chunk, local_t: *cy.Type, node: *ast.Node) !Reg {
    const reg = c.cur_proc.reg_end;
    log.tracev("reserve reg: {} {s}", .{reg, local_t.name()});
    const reg_size = type_reg_size(local_t);
    if (@as(usize, reg) + reg_size > max_frame_regs) {
        return c.reportErrorFmt("The function's locals and temporaries are too large. A function frame can hold at most 65535 slots of 8 bytes. Keep large data in a slice (`[]T`).", &.{}, node);
    }
    try c.buf.ptr_layout_builder.resize(c.alloc, reg + reg_size);

    c.cur_proc.reg_end += @intCast(reg_size);
    if (c.cur_proc.reg_end > c.cur_proc.max_regs) {
        c.cur_proc.max_regs = c.cur_proc.reg_end;
    }

    @memset(c.buf.ptr_layout_builder.items[reg..reg + reg_size], .{});
    c.cur_proc.num_ptr_locals += mark_stack_ptr_regs(c, local_t, reg, .{});
    return reg;
}

/// The tag checks that lead to a register of a local (`bytecode.PtrSlot`), outermost first.
pub const PtrConds = struct {
    items: [2]Cond = undefined,
    len: u8 = 0,

    const Cond = struct {
        /// The register that holds the tag. `null`: the check could not be expressed and is left out.
        tag_reg: ?usize,
        tags: u16,
    };

    /// Adds the check that the tag at `tag_reg` is `tag`. A third check is left out.
    fn with(self: PtrConds, tag_reg: usize, tag: u64) PtrConds {
        if (self.len == self.items.len) return self;
        var res = self;
        res.items[res.len] = if (tag <= cy.bytecode.PtrSlot.max_tag)
            .{ .tag_reg = tag_reg, .tags = @as(u16, 1) << @intCast(tag) }
        else
            .{ .tag_reg = null, .tags = 0 };
        res.len += 1;
        return res;
    }

    fn slot(self: PtrConds, reg: usize, hi: bool) cy.bytecode.PtrSlot {
        var res = cy.bytecode.PtrSlot{ .ptr = !hi, .ptr_hi = hi };
        var n: usize = 0;
        for (self.items[0..self.len]) |cond| {
            const tag_reg = cond.tag_reg orelse continue;
            const back = reg - tag_reg;
            if (back == 0 or back > cy.bytecode.PtrSlot.max_back) continue;
            if (n == 0) {
                res.back0 = @intCast(back);
                res.tags0 = cond.tags;
            } else {
                res.back1 = @intCast(back);
                res.tags1 = cond.tags;
            }
            n += 1;
        }
        return res;
    }
};

/// The slot of a register that two cases of a choice mark: a pointer while either one's checks hold.
pub fn merge_ptr_slots(a: cy.bytecode.PtrSlot, b: cy.bytecode.PtrSlot) cy.bytecode.PtrSlot {
    // Two halves of a register on a 32-bit target, or two cases of a choice.
    var res = cy.bytecode.PtrSlot{ .ptr = a.ptr or b.ptr, .ptr_hi = a.ptr_hi or b.ptr_hi };
    if (a.split or b.split or a.ptr != b.ptr or a.ptr_hi != b.ptr_hi) {
        // They mark different halves (32-bit only).
        if (!a.split and !b.split and a.back0 == b.back0 and a.tags0 == b.tags0 and a.back1 == b.back1 and a.tags1 == b.tags1) {
            // Under the same checks: two fields of one struct.
            res.back0 = a.back0;
            res.tags0 = a.tags0;
            res.back1 = a.back1;
            res.tags1 = a.tags1;
            return res;
        }
        // Different cases: each half keeps the tags of the cases that mark it (`PtrSlot.split`). Otherwise an
        // `i32` of one case would be patched in the half that is a pointer in another case. A second check is
        // left out, and so are all checks when the two are not under the same tag.
        if (a.back0 == 0 or a.back0 != b.back0) return res;
        res.split = true;
        res.back0 = a.back0;
        for ([2]cy.bytecode.PtrSlot{ a, b }) |s| {
            if (s.ptr) res.tags0 |= s.tags0;
            if (s.ptr_hi) res.tags1 |= if (s.split) s.tags1 else s.tags0;
        }
        return res;
    }
    if (a.back0 == 0 or a.back0 != b.back0) return res;
    if (a.back1 == b.back1 and a.tags1 == b.tags1) {
        // Only the first check differs.
        res.back0 = a.back0;
        res.tags0 = a.tags0 | b.tags0;
        res.back1 = a.back1;
        res.tags1 = a.tags1;
        return res;
    }
    if (a.tags0 == b.tags0 and a.back1 != 0 and a.back1 == b.back1) {
        // Only the second check differs.
        res.back0 = a.back0;
        res.tags0 = a.tags0;
        res.back1 = a.back1;
        res.tags1 = a.tags1 | b.tags1;
        return res;
    }
    // Both differ: the first check of either one still has to hold.
    res.back0 = a.back0;
    res.tags0 = a.tags0 | b.tags0;
    return res;
}

/// Marks the registers of a local of type `type_` at `reg` that can hold a pointer into the stack, and returns
/// how many there are. Growing the stack can move it, and these registers are patched then (only when the
/// value is an address inside the stack, so a register that holds another address is left alone).
/// Besides `&T` and `Ptr[T]` that is an exclusive borrow (`&&T`, the receiver of a mutating method) and every
/// such pointer inside a struct, an option, a result, a choice or a vector: the `base` of a span over an array
/// literal's elements points into the frame that holds them.
/// A pointer inside a result, a choice or an option with a tag is a pointer only in its case. The slot records
/// the tag checks (`bytecode.PtrSlot`), so a register that holds an `int` of another case is not patched when
/// its value happens to be in the moved range.
pub fn mark_stack_ptr_regs(c: *Chunk, type_: *cy.Type, reg: usize, conds: PtrConds) usize {
    return mark_stack_ptr_bytes(c, type_, reg * 8, conds);
}

/// A pointer is as large as the VM's `usize`: the bytecode runs where it is compiled.
pub const ptr_bytes = @sizeOf(usize);

/// `mark_stack_ptr_regs` for a value at byte offset `byte` of the frame. On a 32-bit target a struct packs 4 byte
/// fields, so a pointer can be the upper half of a register (`PtrSlot.ptr_hi`).
pub fn mark_stack_ptr_bytes(c: *Chunk, type_: *cy.Type, byte: usize, conds: PtrConds) usize {
    const reg = byte / 8;
    if (type_.is_stack_ptr() or type_.kind() == .ex_borrow) {
        const new = conds.slot(reg, byte % 8 != 0);
        const cur = &c.buf.ptr_layout_builder.items[reg];
        if (cur.any()) {
            // The cases of a choice can mark the same register, and so can the two halves of one. Count it once:
            // `gen_pop_locals` counts registers.
            cur.* = merge_ptr_slots(cur.*, new);
            return 0;
        }
        cur.* = new;
        return 1;
    }
    var count: usize = 0;
    switch (type_.kind()) {
        .struct_t => {
            const struct_t = type_.cast(.struct_t);
            for (struct_t.fields()) |field| {
                // A pointer field is aligned to its size. Smaller fields hold no pointer.
                if ((byte + field.offset) % ptr_bytes != 0) continue;
                count += mark_stack_ptr_bytes(c, field.type, byte + field.offset, conds);
            }
        },
        // A tag is 8 bytes, so these start a register and the payload starts the next one.
        .option => {
            const option_t = type_.cast(.option);
            // A zero union is the payload itself. Otherwise the payload follows the tag, which is 1 for some.
            if (option_t.zero_union) {
                count += mark_stack_ptr_bytes(c, option_t.child_t, byte, conds);
            } else {
                count += mark_stack_ptr_bytes(c, option_t.child_t, byte + 8, conds.with(reg, 1));
            }
        },
        .result => {
            // The payload follows the tag, which is 1 for the value. The error case holds no pointer.
            count += mark_stack_ptr_bytes(c, type_.cast(.result).child_t, byte + 8, conds.with(reg, 1));
        },
        .choice => {
            // The payload follows the tag. A register that two cases mark is a pointer in either one.
            for (type_.cast(.choice).cases()) |case| {
                count += mark_stack_ptr_bytes(c, case.payload_t, byte + 8, conds.with(reg, case.val));
            }
        },
        // A C union has no tag: each case is at the start, and a register that any case marks is marked in all of
        // them. A value is changed only when it is in the moved range, as for every mark (N-89).
        .c_union => {
            for (type_.cast(.c_union).cases()) |case| {
                count += mark_stack_ptr_bytes(c, case.payload_t, byte, conds);
            }
        },
        // `&Dyn[T]`: the vtable, then the receiver, a borrow that can point into the stack (N-86).
        .borrow_trait => {
            const new = conds.slot(reg + 1, false);
            const cur = &c.buf.ptr_layout_builder.items[reg + 1];
            if (cur.any()) {
                cur.* = merge_ptr_slots(cur.*, new);
            } else {
                cur.* = new;
                count += 1;
            }
        },
        .vector => {
            const vector_t = type_.cast(.vector);
            const elem_size = vector_t.elem_t.size();
            // The count of the first element does not tell whether the elements hold a pointer: it is 0 too when
            // another case of a choice marked that register before. So the type is asked, once.
            if (elem_size > 0 and elem_size % ptr_bytes == 0 and may_hold_stack_ptr(vector_t.elem_t)) {
                for (0..vector_t.n) |i| {
                    count += mark_stack_ptr_bytes(c, vector_t.elem_t, byte + i * elem_size, conds);
                }
            }
        },
        // `[..N]T`: the length, then the elements from 8. Every element is marked: one past the length is not read.
        .partial_vector => {
            const vector_t = type_.cast(.partial_vector);
            const elem_size = vector_t.elem_t.size();
            if (elem_size > 0 and elem_size % ptr_bytes == 0 and may_hold_stack_ptr(vector_t.elem_t)) {
                for (0..vector_t.n) |i| {
                    count += mark_stack_ptr_bytes(c, vector_t.elem_t, byte + 8 + i * elem_size, conds);
                }
            }
        },
        else => {},
    }
    return count;
}

/// Whether `mark_stack_ptr_bytes` can mark a register for a value of `type_`. It does not look at the alignment of
/// a field, so it can say yes for a type that marks none.
pub fn may_hold_stack_ptr(type_: *cy.Type) bool {
    if (type_.is_stack_ptr() or type_.kind() == .ex_borrow or type_.kind() == .borrow_trait) return true;
    switch (type_.kind()) {
        .struct_t => {
            for (type_.cast(.struct_t).fields()) |field| {
                if (may_hold_stack_ptr(field.type)) return true;
            }
            return false;
        },
        .option => return may_hold_stack_ptr(type_.cast(.option).child_t),
        .result => return may_hold_stack_ptr(type_.cast(.result).child_t),
        .choice => {
            for (type_.cast(.choice).cases()) |case| {
                if (may_hold_stack_ptr(case.payload_t)) return true;
            }
            return false;
        },
        .c_union => {
            for (type_.cast(.c_union).cases()) |case| {
                if (may_hold_stack_ptr(case.payload_t)) return true;
            }
            return false;
        },
        .vector => {
            const vector_t = type_.cast(.vector);
            return vector_t.n > 0 and may_hold_stack_ptr(vector_t.elem_t);
        },
        .partial_vector => {
            const vector_t = type_.cast(.partial_vector);
            return vector_t.n > 0 and may_hold_stack_ptr(vector_t.elem_t);
        },
        else => return false,
    }
}

pub fn type_reg_size(type_: *cy.Type) usize {
    return (type_.size() + 7) >> 3;
}

pub fn push_ret(c: *Chunk, ret_size: u16, node: *ast.Node) !void {
    if (ret_size == 0) {
        try c.pushCode(.ret_0, &.{}, node);
    } else if (c.cur_proc.ret_size == 1) {
        try c.pushCode(.ret, &.{}, node);
    } else {
        try c.pushCode(.ret_n, &.{c.cur_proc.ret_size}, node);
    }
}

pub fn reserveMainRegs(c: *Chunk) !void {
    // Reserve the first slot for the BC main frame check.
    c.cur_proc.reg_end += 1;

    c.buf.ptr_layout_builder.clearRetainingCapacity();
    try c.buf.ptr_layout_builder.resize(c.alloc, c.cur_proc.reg_end);
    @memset(c.buf.ptr_layout_builder.items, .{});

    c.bc_local_map.clearRetainingCapacity();
}

pub const CallInst = struct {
    temp_start: Reg,

    // Reg for return info.
    base: Reg,

    ret: GenValue,
    has_final_dst: bool,
    final_dst: GenValue,
};

/// The type whose registers the return slot of a call takes. A generator function also writes the `?T` of its
/// `yield`s there (`pushFuncBlockCommon`), which can be wider than the `^Generator` it returns. Its frame starts above
/// the wider slot whether it is called directly or through a function value, so the slot follows the type.
pub fn callRetSlotType(c: *Chunk, ret_t: *cy.Type) !*cy.Type {
    if (ret_t.kind() != .pointer) return ret_t;
    const gen_t = ret_t.cast(.pointer).child_t;
    const inst = gen_t.instanceOf(c.sema.generator_tmpl) orelse return ret_t;
    const val_t = inst.params[0].asPtr(*cy.Type).cast(.func_ptr).sig.ret;
    const next_t = try cy.sema.getOptionType(c, val_t);
    return if (next_t.size() > ret_t.size()) next_t else ret_t;
}

/// Returns gen strategy and advances the temp local.
pub fn beginCall(c: *Chunk, cstr: Cstr, ret_t: *cy.Type, hasCalleeValue: bool, node: *ast.Node) !CallInst {
    _ = node;

    var ret: GenValue = undefined;
    var has_final_dst = false;
    var final_dst: GenValue = undefined;
    var allocTempRet = true;

    const ret_reg_size = type_reg_size(ret_t);

    // Optimization: Check to use dst cstr as ret.
    if (cstr.type == .tempReg or cstr.type == .localReg) {
        // A generator call reserves its `?T` resume slot, which can be wider than the frame below it.
        if (c.cur_proc.reg_end >= ret_reg_size and cstr.data.slot.dst == c.cur_proc.reg_end - ret_reg_size) {
            if (cstr.data.slot.dst != 0) {
                if (cstr.type == .tempReg) {
                    ret = GenValue.initTemp(cstr.data.slot.dst);
                } else {
                    ret = GenValue.initLocal(cstr.data.slot.dst);
                }
                allocTempRet = false;

            }
        }
        if (allocTempRet) {
            has_final_dst = true;
            final_dst = GenValue.initTemp(cstr.data.slot.dst);
        }
    } else if (cstr.type == .discard) {
        ret = GenValue.discard();
        allocTempRet = false;
    }

    var temp_start = c.cur_proc.reg_end;
    if (allocTempRet) {
        const temp = try reserve_reg(c, ret_t);
        ret = GenValue.initTemp(temp);
        if (cy.Trace) std.debug.assert(ret.reg != 0);
    }

    const base = c.cur_proc.reg_end;
    if (!has_final_dst) {
        temp_start = base;
    }
    // Reserve registers for return info.
    _ = try reserve_reg(c, c.sema.i64_t);
    _ = try reserve_reg(c, c.sema.i64_t);
    _ = try reserve_reg(c, c.sema.i64_t);

    if (!hasCalleeValue) {
        // Reserve callee reg.
        _ = try reserve_reg(c, c.sema.i64_t);
    }

    return .{
        .temp_start = temp_start,
        .base = base,
        .ret = ret,
        .has_final_dst = has_final_dst,
        .final_dst = final_dst,
    };
}

pub fn push_mov(c: *Chunk, dst: Reg, src: Reg, reg_size: u16, node: *ast.Node) !void {
    if (dst == src) {
        return;
    }
    switch (reg_size) {
        0 => {},
        1 => {
            try c.pushCode(.mov, &.{dst, src}, node);
        },
        2 => {
            try c.pushCode(.mov_2, &.{dst, src}, node);
        },
        3 => {
            try c.pushCode(.mov_3, &.{dst, src}, node);
        },
        4 => {
            try c.pushCode(.mov_4, &.{dst, src}, node);
        },
        else => {
            try c.pushCode(.mov_n, &.{dst, src, reg_size}, node);
        },
    }
}

pub fn endCall(c: *Chunk, inst: CallInst, ret_t: *cy.Type, node: *ast.Node) !GenValue {
    if (inst.has_final_dst) {
        try push_mov(c, inst.final_dst.reg, inst.ret.reg, @intCast(ret_t.reg_size()), node);
        try pop_regs(c, inst.temp_start, node);
        return inst.final_dst;
    }
    try pop_regs(c, inst.temp_start, node);
    return inst.ret;
}

pub const ProcType = enum(u8) {
    main,
    func,
};

pub const Sym = union {
    varSym: struct {
        id: u32,
    },
    func: struct {
        static_pc: [*]cy.Inst,

        id: u32,
        // Offset from chunk's buffer to be used afterwards for relocation.
        pc: u32,
        end_pc: u32,
    },
    hostFunc: struct {
        id: u32,
        ptr: vmc.HostFn,
    },
    extern_func: ExternFunc,
};

pub fn pushFuncBlockCommon(c: *Chunk, params: []align(1) const ir.FuncParam, func: *cy.Func, node: *ast.Node) !void {
    const src_chunk = func.decl.?.src();
    try pushProc(c, .func, src_chunk, func, func.name(), node);

    // `reserveFuncRegs` may emit copy and box insts.
    // A generator's return slot also holds the `?T` of its `yield`s. A caller sizes the slot by the return type
    // (`callRetSlotType`): it can not tell a generator from a function that returns one (N-97).
    try reserveFuncSlots(c, params, try callRetSlotType(c, func.sig.ret));
}

/// What `beginFunc` leaves for `endFunc`.
pub const FuncStart = struct {
    id: u32,
    chk_stk_pc: usize,
};

/// Starts the code of a function: the header that holds its id, its frame with the parameters, and the stack
/// check at its entry. The body follows, then `endFunc`.
pub fn beginFunc(c: *Chunk, func: *cy.Func, params: []align(1) const ir.FuncParam, node: *ast.Node) !FuncStart {
    // Reserve a nop32 inst to hold a function id to access debug info.
    const header_pc = c.buf.ops.items.len;
    try c.buf.pushOpSlice(.nop32, &.{0, 0});

    const pc = c.buf.ops.items.len;
    try c.buf.markers.put(c.alloc, @intCast(pc), func);

    var id: u32 = undefined;
    if (func.type == .extern_) {
        std.debug.assert(func.data.extern_.has_impl);
        const entry = try ensureExternFunc(c.compiler, func);
        id = entry.vm_id;
        c.compiler.genSymMap.getPtr(func).?.extern_func.vm_pc = @intCast(pc);
    } else {
        id = try ensureFunc(c.compiler, func);
        c.compiler.genSymMap.getPtr(func).?.func.pc = @intCast(pc);
    }
    c.buf.setOpArgU32(header_pc + 1, id);
    c.vm.log_tracev("gen {s} {}", .{func.name(), id});

    std.debug.assert(c.vm.funcSyms.items[id].type == .null);

    log.tracev("push func block: params={}, method={}, {}", .{func.sig.params_len, func.isMethod(), node});
    try pushFuncBlockCommon(c, params, func, node);

    const chk_stk_pc = c.buf.ops.items.len;
    try c.buf.func_table.append(c.alloc, chk_stk_pc);
    try c.pushFCode(.chk_stk, &.{ 0, 0 }, node);
    // The parameters. A fiber that did not start yet is found at its entry (`Thread.patchFiberPtrs`).
    try push_site_ptr_layout(c, chk_stk_pc);
    return .{ .id = id, .chk_stk_pc = chk_stk_pc };
}

/// Ends the code of a function that `beginFunc` started: the frame size is final now.
pub fn endFunc(c: *Chunk, func: *cy.Func, start: FuncStart) !void {
    c.buf.ops.items[start.chk_stk_pc + 1].val = c.cur_proc.ret_size;

    const stack_size = c.getMaxUsedRegisters();
    c.buf.ops.items[start.chk_stk_pc + 2].val = stack_size;

    // The generator's heap frame must cover every register the body uses, not just the params that were
    // reserved when `ret_gen` was emitted. Locals, loop state and temps live across `yield`.
    if (c.cur_proc.ret_gen_pc) |ret_gen_pc| {
        c.buf.ops.items[ret_gen_pc + 3].val = stack_size;
    }

    if (func.type != .extern_) {
        c.compiler.genSymMap.getPtr(func).?.func.end_pc = @intCast(c.buf.ops.items.len);
    }

    const rt_func = cy.vm.FuncSymbol.initFunc(undefined);
    completeFunc(c.compiler, start.id, func, rt_func);
    try popFuncBlockCommon(c, func);
}

pub fn popFuncBlockCommon(c: *Chunk, func: *cy.Func) !void {
    _ = func;

    try popProc(c);
}

pub fn pushProc(c: *Chunk, btype: ProcType, src_chunk: u32, func: ?*cy.Func, name: []const u8, debugNode: *ast.Node) !void {
    const id = c.funcs_debug.items.len;
    try c.funcs_debug.append(c.alloc, .{ .func = func, .name = name, .src_chunk = src_chunk });
    try c.proc_stack.append(c.alloc, Proc.init(btype, id, c.id));
    c.cur_proc = &c.proc_stack.items[c.proc_stack.items.len-1];
    c.cur_proc.debugNode = debugNode;

    try pushBlock(c, debugNode);
}

pub fn popProc(c: *Chunk) !void {
    log.tracev("pop gen block", .{});

    try popBlock(c);

    std.debug.assert(c.cur_proc.reg_end == 0);

    var last = c.proc_stack.pop().?;
    std.debug.assert(last.num_ptr_locals == 0);

    last.deinit(c.alloc);
    if (c.proc_stack.items.len > 0) {
        c.cur_proc = &c.proc_stack.items[c.proc_stack.items.len-1];
    }
}

pub fn pushBlock(c: *Chunk, node: *ast.Node) !void {
    log.tracev("push block {}", .{c.cur_proc.block_depth});
    c.cur_proc.block_depth += 1;

    try c.blocks.append(c.alloc, .{
        .node = node,
        .local_start = c.bc_local_map.items.len,
        .reg_start = c.cur_proc.reg_end,
        .num_ptr_locals = 0,
        .saved_num_ptr_locals = c.cur_proc.num_ptr_locals,
    });

    if (cy.Trace) {
        c.indent += 1;
    }
}

pub fn popBlock(c: *Chunk) !void {
    log.tracev("pop block {}", .{c.cur_proc.block_depth});

    const b = c.blocks.pop().?;
    if (c.cur_proc.num_ptr_locals > b.saved_num_ptr_locals) {
        @memset(c.buf.ptr_layout_builder.items[b.reg_start..c.cur_proc.reg_end], .{});
    }

    c.bc_local_map.items.len = b.local_start;
    c.cur_proc.reg_end = b.reg_start;
    c.cur_proc.num_ptr_locals = b.saved_num_ptr_locals;
    c.cur_proc.block_depth -= 1;

    if (cy.Trace) {
        c.indent -= 1;
    }
}

pub fn popLoopBlock(c: *Chunk) !void {
    try popBlock(c);
}

pub const Block = struct {
    node: *ast.Node,

    local_start: usize,
    reg_start: Reg,

    // Alive pointer locals.
    num_ptr_locals: usize,

    saved_num_ptr_locals: usize,

    last_ptr_layout: []const cy.bytecode.PtrSlot = &.{},
    last_ptr_layout_id: usize = 0,
};

pub const Proc = struct {
    type: ProcType,

    /// Index into `Chunk.funcs_debug`.
    id: u32,

    /// Chunk that the function belongs to.
    chunk_id: u32,

    /// If the function body belongs to a closure, the callee reg
    /// contains the closure's value which is then used to perform captured var lookup.
    closure_local: Reg,

    /// End of the current reg range.
    reg_end: Reg,

    ret_size: u16,

    /// Track the max number of registers used to know the stack size required by the block.
    max_regs: Reg,

    debugNode: *ast.Node,

    block_depth: u32,

    /// Nesting of loops being generated, including loops of inlined bodies. A call in a loop is a hot site.
    loop_depth: u32 = 0,

    // Alive pointer locals.
    num_ptr_locals: usize,

    /// Pc of the generator function's `ret_gen`. Its frame end operand is patched with the final frame size.
    ret_gen_pc: ?usize = null,

    /// LLVM

    fn init(btype: ProcType, id: usize, chunk_id: u32) Proc {
        return .{
            .id = @intCast(id),
            .chunk_id = chunk_id,
            .type = btype,
            .closure_local = cy.NullU8,
            .max_regs = 0,
            .reg_end = 0,
            .ret_size = 0,
            .debugNode = undefined,
            .block_depth = 0,
            .num_ptr_locals = 0,
        };
    }

    fn deinit(self: *Proc, alloc: std.mem.Allocator) void {
        _ = self;
        _ = alloc;
    }
};

pub fn genConst64_(c: *cy.Chunk, val: u64, dst: Reg, node: *ast.Node) !void {
    const pc = c.buf.len();
    try c.pushCode(.const_64, &.{ dst, 0, 0, 0, 0 }, node);
    c.buf.setOpArgU64(pc + 2, val);
}

pub const LocalId = u8;

pub const GenValueType = enum {
    discard,
    local,
    temp,
};

/// Returned from `genExpr`.
pub const GenValue = struct {
    type: GenValueType = undefined,

    /// Where the value was generated to.
    reg: Reg = undefined,

    pub fn discard() GenValue {
        return .{
            .type = .discard,
            .reg = 255,
        };
    }

    pub fn initLocal(reg: Reg) GenValue {
        return .{
            .type = .local,
            .reg = reg,
        };
    }

    pub fn initTemp(reg: Reg) GenValue {
        return .{
            .type = .temp,
            .reg = reg,
        };
    }
};

pub fn genConstInt(c: *Chunk, val: i64, dst: GenValue, node: *ast.Node) !void {
    // TODO: Can be constU8.
    if (val >= 0 and val <= std.math.maxInt(i16)) {
        try c.pushCode(.const_16s, &.{ dst.reg, @bitCast(@as(i16, @intCast(val))) }, node);
        return;
    }
    try genConst64_(c, @bitCast(val), dst.reg, node);
}

pub fn get_uniq_ptr_layout(c: *cy.Chunk, layout: []const cy.bytecode.PtrSlot) !usize {
    const b = c.genBlock();
    if (cy.bytecode.PtrLayoutContext.eql(.{}, b.last_ptr_layout, layout)) {
        return b.last_ptr_layout_id;
    }

    const res = try c.buf.ptr_layout_map.getOrPut(c.alloc, layout);
    if (!res.found_existing) {
        // The new entry's key still points at the caller's `layout`.
        errdefer c.buf.ptr_layout_map.removeByPtr(res.key_ptr);
        try c.buf.ptr_layouts.ensureUnusedCapacity(c.alloc, 1);
        const dupe = try c.alloc.dupe(cy.bytecode.PtrSlot, layout);
        const id = c.buf.ptr_layouts.items.len;
        c.buf.ptr_layouts.appendAssumeCapacity(dupe);
        res.key_ptr.* = dupe;
        res.value_ptr.* = id;
    }
    b.last_ptr_layout = res.key_ptr.*;
    b.last_ptr_layout_id = res.value_ptr.*;
    return res.value_ptr.*;
}

pub fn pushCall(c: *cy.Chunk, base: Reg, func: *cy.Func, node: *ast.Node) !void {
    const start = c.buf.ops.items.len;
    switch (func.type) {
        .userFunc => {
            try c.pushFCode(.call, &.{ base, 0, 0, 0 }, node);
            try c.relocations.append(c.alloc, .{.kind = .func, .pc = start + 2, .data = .{.func = func}});
        },
        .hostFunc => {
            try c.pushFCode(.call_host, &.{ base, 0, 0, 0 }, node);
            c.buf.setOpArgU48(start + 2, @intCast(@intFromPtr(func.data.hostFunc.ptr)));
        },
        .extern_ => {
            try c.pushFCode(.call_host, &.{ base, 0, 0, 0 }, node);
            try c.rt_relocations.append(c.alloc, .{.kind = .func, .pc = start + 2, .data = .{.func = func}});
        },
        .vm_extern_variant => {
            try c.pushFCode(.call_host, &.{ base, 0, 0, 0 }, node);
            try c.rt_relocations.append(c.alloc, .{.kind = .func, .pc = start + 2, .data = .{.func = func}});
        },
        else => {
            std.debug.panic("Unexpected: {}", .{func.type});
        },
    }

    try push_site_ptr_layout(c, start);
}

/// Records the current proc's live pointer locals at a site that can be suspended under a callee frame
/// (`call` · `call_host` · `call_ptr` · `call_union` · `call_trait`, `gen_next`, `gen_end`). Growing the stack
/// patches the frame's stack pointers from this layout (F-10: the indirect calls used to have no entry).
/// A frame of a suspended fiber is patched too when the stack it borrows from moves, so the sites that a fiber
/// stops at have one: `suspend` (the inst after it), `await` and the function entry.
pub fn push_site_ptr_layout(c: *cy.Chunk, pc: usize) !void {
    if (c.cur_proc.num_ptr_locals > 0) {
        const layout = try get_uniq_ptr_layout(c, c.buf.ptr_layout_builder.items);
        const table = c.buf.ptr_table.items;
        if (table.len > 0 and table[table.len - 1].pc == pc) {
            // The inst after a `suspend` is a site itself. Nothing was generated in between.
            table[table.len - 1].layout = @intCast(layout);
            return;
        }
        try c.buf.ptr_table.append(c.alloc, .{
            .pc = @intCast(pc),
            .layout = @intCast(layout),
        });
    }
}

pub fn pushInlineUnExpr(c: *cy.Chunk, code: cy.OpCode, dst: Reg, child: Reg, node: *ast.Node) !void {
    try c.pushFCode(code, &.{ dst, child }, node);
}

pub fn pushInlineBinExpr(c: *cy.Chunk, code: cy.OpCode, dst: GenValue, left: Reg, right: Reg, node: *ast.Node) !void {
    try c.pushFCode(code, &.{ dst.reg, left, right }, node);
}

pub fn mainEnd(c: *cy.Chunk, node: *ast.Node) !void {
    try c.pushCode(.end, &.{}, node);
}

pub fn getIntUnaryOpCode(op: cy.UnaryOp) cy.OpCode {
    return switch (op) {
        .bitwiseNot => .not,
        .minus => .neg,
        else => cy.fatal(),
    };
}

pub fn getFloatUnaryOpCode(op: cy.UnaryOp) cy.OpCode {
    return switch (op) {
        .minus => .fneg,
        else => cy.fatal(),
    };
}

pub fn getFloatOpCode(op: cy.BinaryExprOp) cy.OpCode {
    return switch (op) {
        .less => .flt,
        .greater => .fgt,
        .less_equal => .fle,
        .greater_equal => .fge,
        .minus => .fsub,
        .plus => .fadd,
        .slash => .fdiv,
        .percent => .fmod,
        .star => .fmul,
        else => cy.fatal(),
    };
}

pub fn getIntOpCode(op: cy.BinaryExprOp) cy.OpCode {
    return switch (op) {
        .less => .lt,
        .greater => .gt,
        .less_equal => .le,
        .greater_equal => .ge,
        .minus => .sub,
        .plus => .add,
        .slash => .div,
        .percent => .mod,
        .star => .mul,
        .pow => .pow,
        .bitwiseAnd => .and_,
        .bitwiseOr => .or_,
        .bitwiseXor => .xor,
        .bitwiseLeftShift => .lsl,
        .bitwiseRightShift => .lsr,
        else => cy.fatal(),
    };
}

pub fn push_new(c: *cy.Chunk, dst: Reg, type_: *cy.Type, val_size: u16, node: *ast.Node) !void {
    // Failable: the allocation panics with `OutOfMemory` when the heap can not grow.
    try c.pushFCode(.new, &.{ dst, @intCast(type_.id()), val_size }, node);
}

/// Zeroes the bytes of a `size`-byte value that no field covers (padding, the rest of a word after a
/// narrow field, the rest of a union after a smaller case) so the whole value has a defined content
/// when it is read through a raw pointer or handed to C. One `memsetz` spans the first to the last gap.
pub fn push_zero_gaps(c: *cy.Chunk, dst_ptr: Reg, size: usize, fields: []const cy.types.Field, node: *ast.Node) !void {
    var lo: usize = size;
    var hi: usize = 0;
    var end: usize = 0;
    for (fields) |field| {
        if (field.offset < end) {
            // Not in ascending order: zero everything.
            lo = 0;
            hi = size;
            break;
        }
        if (field.offset > end) {
            lo = @min(lo, end);
            hi = field.offset;
        }
        end = field.offset + field.type.size();
    }
    if (end < size) {
        lo = @min(lo, end);
        hi = size;
    }
    try push_zero_range(c, dst_ptr, lo, hi, node);
}

pub fn push_zero_range(c: *cy.Chunk, dst_ptr: Reg, lo: usize, hi: usize, node: *ast.Node) !void {
    var off = lo;
    while (off < hi) {
        std.debug.assert(off <= std.math.maxInt(u16));
        const n = @min(hi - off, std.math.maxInt(u16));
        try c.pushCode(.memsetz, &.{ dst_ptr, @intCast(off), @intCast(n) }, node);
        off += n;
    }
}

pub fn push_struct_init_to(c: *cy.Chunk, dst_ptr: Reg, size: usize, fields: []const cy.types.Field, args: []const Reg, node: *ast.Node) !void {
    try push_zero_gaps(c, dst_ptr, size, fields, node);
    for (fields, 0..) |field, i| {
        try push_store(c, dst_ptr, @intCast(field.offset), args[i], field.type, node);
    }
}

pub fn selectReg(c: *Chunk, val_t: *cy.Type, cstr: Cstr, node: *ast.Node) !GenValue {
    _ = node;
    switch (cstr.type) {
        .localReg => {
            return GenValue.initLocal(cstr.data.slot.dst);
        },
        .tempReg => {
            return GenValue.initTemp(cstr.data.slot.dst);
        },
        .simple => {
            const reg = try reserve_reg(c, val_t);
            return GenValue.initTemp(reg);
        },
        .discard => {
            return GenValue.discard();
        },
        else => {
            return error.Unsupported;
        },
    }
}

pub const CstrType = enum(u8) {
    /// 1. Prefers local register first.
    /// 2. Allocates the next temp.
    simple,

    /// To a temp register.
    tempReg,

    /// To a local register.
    localReg,

    /// Captured.
    captured,

    discard,
};

/// Constraints on where a value should go to.
///
/// Some constraints have a `retain` flag.
/// If `retain` is true, the caller expects the value to have increased it's RC by 1.
///     * If the value already has a +1 retain (e.g. a lifted rvalue), the requirement is satisfied.
///     * If the value comes from a local, then a retain copy is generated.
///     * If the value does not have a RC, the requirement is satisfied.
/// If `retain` is false, the value can still be retained by +1 to keep it alive.
pub const Cstr = struct {
    type: CstrType,

    data: union {
        simple: struct {
        },
        slot: struct {
            dst: Reg,
            /// A local being declared: nothing in the init expression can name it, so an `init` writes
            /// its fields straight into it like a temp.
            fresh: bool = false,
        },
        varSym: struct {
            // Runtime id.
            id: u32,
        },
        captured: struct {
            is_stack_ptr: bool,
            idx: u8,
        },
        uninit: void,
    } = .{ .uninit = {} },

    /// TODO: provide hint whether the allocated reill be used or not.
    /// e.g. For expr statements, the top level expr reg isn't used.
    /// If it's not used and the current expr does not produce side-effects, it can omit generating its code.

    pub fn localOrTemp() Cstr {
        return .{
            .type = .simple,
            .data = .{ .simple = .{}},
        };
    }

    pub const ret = Cstr{ .type = .localReg, .data = .{ .slot = .{
        .dst = 0,
    }}};

    pub fn discard() Cstr {
        return .{ .type = .discard, .data = undefined };
    }

    pub fn toCaptured(idx: u8, is_stack_ptr: bool) Cstr {
        return .{ .type = .captured, .data = .{ .captured = .{
            .is_stack_ptr = is_stack_ptr,
            .idx = idx,
        }}};
    }

    pub fn toTemp(reg: Reg) Cstr {
        return .{ .type = .tempReg, .data = .{ .slot = .{
            .dst = reg,
        }}};
    }

    pub fn toFreshLocal(reg: Reg) Cstr {
        return .{ .type = .localReg, .data = .{ .slot = .{
            .dst = reg,
            .fresh = true,
        }}};
    }

    pub fn toLocal(reg: Reg) Cstr {
        return .{ .type = .localReg, .data = .{ .slot = .{
            .dst = reg,
        }}};
    }
};

pub fn pop_temp_value(c: *Chunk, val: GenValue, node: *ast.Node) !void {
    if (val.type == .temp) {
        try pop_regs(c, val.reg, node);
    }
}

pub fn pop_regs(c: *Chunk, end: Reg, node: *ast.Node) !void {
    log.tracev("trunc regs to: {}, cur={}", .{end, c.cur_proc.reg_end});
    if (end > c.cur_proc.reg_end) {
        return c.reportErrorFmt("Expected to trunc regs to {}, but found {}.", &.{v(end), v(c.cur_proc.reg_end)}, node);
    }
    if (end + 1 == c.cur_proc.reg_end) {
        if (c.buf.ptr_layout_builder.items[end].any()) {
            c.cur_proc.num_ptr_locals -= 1;
        }
        c.buf.ptr_layout_builder.items.len -= 1;
    } else {
        var num_stack_ptrs: usize = 0;
        for (c.buf.ptr_layout_builder.items[end..c.cur_proc.reg_end]) |slot| {
            if (slot.any()) {
                num_stack_ptrs += 1;
            }
        }
        if (num_stack_ptrs > 0) {
            c.cur_proc.num_ptr_locals -= num_stack_ptrs;
        }
        c.buf.ptr_layout_builder.items.len -= c.cur_proc.reg_end - end;
    }
    c.cur_proc.reg_end = end;
}

pub const RelocationKind = enum(u8) {
    func,
    extern_func_ptr,
    global,
};

pub const Relocation = struct {
    kind: RelocationKind,
    // relative pos to a *align(2) u48
    pc: usize,
    data: union {
        extern_func_ptr: *cy.types.FuncPtr,
        func: *cy.Func,
        global: usize,
    },
}; 

/// `dst = src == 0` for a value of `t`. A value narrower than a register is extended first: the upper bits of its
/// register are not cleared (a 4-byte pointer of a `?^T` on wasm32, which a host function returns in 4 bytes).
pub fn push_is_zero(c: *cy.Chunk, dst: Reg, src: Reg, t: *cy.Type, node: *ast.Node) !void {
    const size = t.size();
    if (size > 0 and size < 8) {
        try push_zext(c, dst, src, @intCast(size * 8), node);
        try c.pushCode(.is_zero, &.{ dst, dst }, node);
        return;
    }
    try c.pushCode(.is_zero, &.{ dst, src }, node);
}

pub fn push_zext(c: *cy.Chunk, dst: Reg, src: Reg, bits: u8, node: *ast.Node) !void {
    try c.pushCode(.zext, &.{ dst, src, bits }, node);
}

pub fn push_sext(c: *cy.Chunk, dst: Reg, src: Reg, bits: u8, node: *ast.Node) !void {
    try c.pushCode(.sext, &.{ dst, src, bits }, node);
}
