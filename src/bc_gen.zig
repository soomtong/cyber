const std = @import("std");
const builtin = @import("builtin");
const cy = @import("cyber.zig");
const log = cy.log.scoped(.bc_gen);
const ir = cy.ir;
const sema = cy.sema;
const sema_resolve = cy.sema_resolve;
const cc = @import("capi.zig");
const types = cy.types;
const bt = types.BuiltinTypes;
const v = cy.fmt.v;
const ast = cy.ast;

const emit = @import("bc_emit.zig");
const Reg = emit.Reg;
const Proc = emit.Proc;
const LocalSlot = emit.LocalSlot;
const GenValue = emit.GenValue;
const Cstr = emit.Cstr;
const Intrinsic = emit.Intrinsic;
const VtableKey = emit.VtableKey;

const Chunk = cy.chunk.Chunk;

const emit_nop = true;

pub fn genAll(c: *cy.Compiler) !void {
    try emit.prepareAll(c);

    for (c.newChunks()) |chunk| {
        log.tracev("Perform codegen for chunk{}: {s}", .{chunk.id, chunk.srcUri});

        try sema_resolve.pushChunkResolveContext(chunk, null);
        defer sema_resolve.popResolveContext(chunk);

        try genChunk(chunk);
        log.tracev("Done. performChunkCodegen {s}", .{chunk.srcUri});
    }

    try emit.finishAll(c);
}

fn genChunk(c: *Chunk) !void {
    genChunkInner(c) catch |err| {
        if (err != error.CompileError) {
            // Wrap all other errors as a CompileError.
            return c.reportErrorFmt("error.{}", &.{v(err)}, c.curNode);
        } else return err;
    };
}

fn genStmts(c: *Chunk, head: ?*ir.Stmt) !void {
    const cold = stmts_end_in_never(head);
    if (cold) c.cold_depth += 1;
    defer if (cold) {
        c.cold_depth -= 1;
    };
    var stmt_opt = head;
    while (stmt_opt) |stmt| {
        try genStmt(c, stmt);
        stmt_opt = stmt.next;
    }
}

/// Whether a statement list ends with a call that does not return (`never`), like `panic`. Such a block is an
/// error path that runs at most once, so calls in it are not worth inlining. A loop in the list keeps it hot.
fn stmts_end_in_never(head: ?*ir.Stmt) bool {
    var cold = false;
    var stmt_opt = head;
    while (stmt_opt) |stmt| : (stmt_opt = stmt.next) {
        switch (stmt.code) {
            .discard => cold = stmt.cast(.discard).expr.type.id() == bt.Never,
            .pop_locals, .trap, .nop_label, .release => {},
            .loop_block, .forRangeStmt => return false,
            else => cold = false,
        }
    }
    return cold;
}

fn genStmt(c: *Chunk, stmt: *ir.Stmt) anyerror!void {
    const node = stmt.node;
    c.curNode = node;
    if (cy.Trace) {
        // An inlined callee node belongs to another chunk's source.
        const contextStr = if (c.inline_ctx == null) c.encoder.formatTrunc(node) else "<inlined>";
        if (cc.verbose()) {
            log.log("{f}| {s}: `{s}` reg_end={}", .{
                cy.fmt.Repeat{.s=" ", .count=c.indent * 4}, @tagName(stmt.code), contextStr,
                c.cur_proc.reg_end,
            });
        }
    }

    switch (stmt.code) {
        .await_             => try gen_await(c, stmt.cast(.await_), node),
        .block              => try gen_block(c, stmt.cast(.block), node),
        .break_             => try gen_break(c, stmt.cast(.break_), node),
        .breakpoint         => try gen_breakpoint(c, node),
        .suspend_           => {
            try c.pushFCode(.suspend_op, &.{}, node);
            // `Fiber.pc` is the inst after `SUSPEND`.
            try emit.push_site_ptr_layout(c, c.buf.ops.items.len);
            try push_cancel_site(c, @intFromPtr(stmt), c.buf.ops.items.len);
        },
        .continue_          => try gen_continue(c, stmt.cast(.continue_), node),
        .declare_local      => try gen_declare_local(c, stmt.cast(.declare_local), node),
        .discard            => try gen_discard(c, stmt.cast(.discard), node),
        .forRangeStmt       => try gen_for_range_stmt(c, stmt.cast(.forRangeStmt), node),
        .funcBlock          => return error.Unexpected,
        .if_block           => try gen_if_block(c, stmt.cast(.if_block), node),
        .loop_block         => try gen_loop_block(c, stmt.cast(.loop_block), node),
        .mainBlock          => return error.Unexpected,
        .nop_label          => try gen_nop_label(c, stmt.cast(.nop_label), node),
        .pop_locals         => try gen_pop_locals(c, stmt.cast(.pop_locals), node),
        .release            => try gen_release(c, stmt, node),
        .ret_gen            => try gen_ret_gen(c, stmt.cast(.ret_gen), node),
        .ret                => try gen_ret(c, stmt.cast(.ret), node),
        .setCaptured        => try gen_set_captured(c, stmt.cast(.setCaptured), node),
        .set_deref          => try gen_set_deref(c, stmt.cast(.set_deref), node),
        .set_field          => try gen_set_field(c, stmt.cast(.set_field), node),
        .set_global         => try gen_set_global(c, stmt.cast(.set_global), node),
        .set_local          => try gen_set_local(c, stmt.cast(.set_local), node),
        .set_ret            => try gen_set_ret(c, stmt.cast(.set_ret), node),
        .switch_stmt        => try gen_switch_stmt(c, stmt.cast(.switch_stmt), node),
        .trap               => try gen_trap(c, node),
        .yield              => try gen_yield_stmt(c, stmt.cast(.yield), node),
    }

    log.tracev("{f}| end {s} reg_end={}", .{
        cy.fmt.Repeat{.s=" ", .count=c.indent * 4}, @tagName(stmt.code),
        c.cur_proc.reg_end,
    });
}

fn genChunkInner(c: *Chunk) !void {
    c.listDataStack.clearRetainingCapacity();

    c.indent = 0;

    for (c.ir.func_blocks.items) |block| {
        if (block.code == .funcBlock) {
            try genFuncBlock(c, block.cast(.funcBlock), block.node);
        } else {
            try mainBlock(c, block.cast(.mainBlock), block.node);
        }
    }

    try emit.finishChunk(c, FuncBlockIter{ .blocks = c.ir.func_blocks.items });
}

/// The functions of a chunk's tree IR, for `emit.finishChunk`.
const FuncBlockIter = struct {
    blocks: []const *ir.Stmt,
    i: usize = 0,

    pub fn next(self: *FuncBlockIter) ?*cy.Func {
        while (self.i < self.blocks.len) {
            const block = self.blocks[self.i];
            self.i += 1;
            if (block.code == .funcBlock) return block.cast(.funcBlock).func;
        }
        return null;
    }
};

fn genExpr(c: *Chunk, expr: *ir.Expr, cstr: Cstr) anyerror!GenValue {
    const node = expr.node;
    if (cy.Trace) {
        c.indent += 1;
        // An inlined callee node belongs to another chunk's source.
        const contextStr = if (c.inline_ctx == null) c.encoder.formatTrunc(node) else "<inlined>";
        if (cc.verbose()) {
            log.log("{f}( {s}: `{s}` {s} reg_end={}", .{
                cy.fmt.Repeat{.s=" ", .count=c.indent * 4}, @tagName(expr.code), contextStr, @tagName(cstr.type),
                c.cur_proc.reg_end,
            });
        }
    }

    const res = try switch (expr.code) {
        .add                => gen_add(c, expr.cast(.add), cstr, node),
        .address_of         => gen_addr_of(c, expr.cast(.address_of), cstr, node),
        .asr                => gen_asr(c, expr.cast(.asr), cstr, node),
        .and_op             => gen_and(c, expr.cast(.and_op), cstr, node),
        .binary_op          => genBinOp(c, expr.cast(.binary_op), cstr, node),
        .bitcast            => gen_bitcast(c, expr.cast(.bitcast), cstr, node),
        .call               => gen_call(c, expr.cast(.call), cstr, node),
        .call_ptr           => gen_call_ptr(c, expr.cast(.call_ptr), cstr, node),
        .call_union         => gen_call_union(c, expr.cast(.call_union), cstr, node),
        .call_trait         => gen_call_trait(c, expr.cast(.call_trait), cstr, node),
        .captured           => gen_captured(c, expr.cast(.captured), cstr, node),
        .case               => gen_case(c, expr.cast(.case), cstr, node),
        .cast               => gen_cast(c, expr.cast(.cast), cstr, node),
        .cmp                => genCompare(c, expr.cast(.cmp), cstr, node),
        .const8             => gen_const8(c, expr.cast(.const8), cstr, node),
        .const16            => gen_const16(c, expr.cast(.const16), cstr, node),
        .const32            => gen_const32(c, expr.cast(.const32), cstr, node),
        .const64            => gen_const64(c, expr.cast(.const64), cstr, node),
        .deref              => gen_deref(c, expr.cast(.deref), cstr, node),
        .div                => gen_width_binop(c, expr.cast(.div), .div, false, cstr, node),
        .f2i                => gen_f2i(c, expr.cast(.f2i), cstr, node),
        .fabs               => gen_fabs(c, expr.cast(.fabs), cstr, node),
        .fadd               => gen_fadd(c, expr.cast(.fadd), cstr, node),
        .falsev             => gen_false(c, cstr, node),
        .fdiv               => gen_fdiv(c, expr.cast(.fdiv), cstr, node),
        .field              => gen_field(c, expr.cast(.field), cstr, node),
        .fmod               => gen_fmod(c, expr.cast(.fmod), cstr, node),
        .fmul               => gen_fmul(c, expr.cast(.fmul), cstr, node),
        .fneg               => gen_fneg(c, expr.cast(.fneg), cstr, node),
        .fsub               => gen_fsub(c, expr.cast(.fsub), cstr, node),
        .func_ptr           => gen_funcptr(c, expr.cast(.func_ptr), cstr, node),
        .func               => genFuncUnion(c, expr.cast(.func), cstr, node),
        .gen_end            => gen_gen_end(c, expr.cast(.gen_end), cstr, node),
        .gen_next           => gen_gen_next(c, expr.cast(.gen_next), cstr, node),
        .fiber_resume       => gen_fiber_resume(c, expr.cast(.fiber_resume), cstr, node),
        .global             => gen_global(c, expr.cast(.global), cstr, node),
        .i2f                => gen_i2f(c, expr.cast(.i2f), cstr, node),
        .idiv               => gen_idiv(c, expr.cast(.idiv), cstr, node),
        .imod               => gen_width_binop(c, expr.cast(.imod), .imod, true, cstr, node),
        .imul               => gen_int_ovf(c, expr.cast(.imul), .imul, .mul_ovf, cstr, node),
        .init               => gen_init(c, expr.cast(.init), cstr, node),
        .init_case          => gen_init_case(c, expr.cast(.init_case), cstr, node),
        .init_zero          => gen_init_zero(c, expr.cast(.init_zero), cstr, node),
        .is_zero            => genIsZero(c, expr.cast(.is_zero), cstr, node),
        .lambda             => gen_lambda(c, expr.cast(.lambda), cstr, node),
        .lift               => gen_lift(c, expr.cast(.lift), cstr, node),
        .local              => gen_local(c, expr.cast(.local), cstr, node),
        .lsl                => gen_width_binop(c, expr.cast(.lsl), .lsl, false, cstr, node),
        .lsr                => gen_width_binop(c, expr.cast(.lsr), .lsr, false, cstr, node),
        .mod                => gen_width_binop(c, expr.cast(.mod), .mod, false, cstr, node),
        .mul                => genBinOp2(c, expr.cast(.mul), .mul, cstr, node),
        .neg                => gen_neg(c, expr.cast(.neg), cstr, node),
        .not                => genUnOp2(c, expr.cast(.not), .not, cstr, node),
        .or_op              => genBinOp2(c, expr.cast(.or_op), .or_, cstr, node),
        .retain             => gen_retain(c, expr.cast(.retain), cstr, node),
        .sext               => gen_sext(c, expr.cast(.sext), cstr, node),
        .string             => gen_string(c, expr.cast(.string), cstr, node),
        .sub                => gen_int_ovf(c, expr.cast(.sub), .sub, .sub_ovf, cstr, node),
        .trait              => gen_trait(c, expr.cast(.trait), cstr, node),
        .truev              => gen_true(c, cstr, node),
        .trunc              => gen_trunc(c, expr.cast(.trunc), cstr, node),
        .unary_op           => genUnOp(c, expr.cast(.unary_op), cstr, node),
        .undef              => gen_undef(c, expr.cast(.undef), cstr, node),
        .unwrap_addr        => genUnwrapAddr(c, expr.cast(.unwrap_addr), cstr, node),
        .unwrap_nz          => genUnwrapNZ(c, expr.cast(.unwrap_nz), cstr, node),
        .voidv              => gen_void(c, cstr, node),
        .xor                => genBinOp2(c, expr.cast(.xor), .xor, cstr, node),
        .zext               => gen_zext(c, expr.cast(.zext), cstr, node),
        else => {
            log.log("{}", .{expr.code});
            return error.TODO;
        }
    };
    if (cy.Trace) {
        if (cc.verbose()) {
            log.log("{f}) end {s} reg_end={}", .{
                cy.fmt.Repeat{.s=" ", .count=c.indent * 4}, @tagName(expr.code),
                c.cur_proc.reg_end,
            });
        }
        c.indent -= 1;
    }
    return res;
}

fn gen_release(c: *Chunk, stmt_: *ir.Stmt, node: *ast.Node) !void {
    const stmt = stmt_.cast(.release);
    const reg = emit.toLocalReg(c, @intCast(stmt.reg));
    try pushRelease(c, reg, stmt.optional, stmt.deinit_obj, @intFromPtr(stmt_), node);
}

fn gen_trap(c: *Chunk, node: *ast.Node) !void {
    if (c.inline_ctx != null) {
        // Unreachable end marker of an inlined body. Returns already jump past it.
        return;
    }
    try c.pushFCode(.trap, &.{}, node);
}

fn gen_nop_label(c: *Chunk, stmt: *ir.NopLabel, node: *ast.Node) !void {
    if (!emit_nop or c.inline_ctx != null or c.cancel_replay) {
        // An inlined callee's label lives in another chunk's IR buffer. So does the label in the pad of a
        // site inside it (`find_cancel_pad`).
        return;
    }
    const label = c.ir.buf.items[stmt.label_idx..stmt.label_idx + stmt.label_len];
    log.tracev("nop: {s}", .{label});
    try genNopLabel2(c, label, node);
}

fn genNopLabel2(c: *Chunk, label: []const u8, node: *ast.Node) !void {
    const res = try c.buf.getOrPushConstString(label);
    const ptr_len = (@as(u64, @intFromPtr(res.slice.ptr)) & 0xffffffffffff) | (@as(u64, res.slice.len) << 48);
    const pc = c.buf.ops.items.len;
    try c.pushCode(.nops, &.{ 0, 0, 0, 0 }, node);
    c.buf.setOpArgU64(pc + 1, ptr_len);
}

fn mainBlock(c: *Chunk, stmt: *ir.MainBlock, node: *ast.Node) !void {
    log.tracev("main block:", .{});

    try emit.pushProc(c, .main, c.id, null, "main", node);

    try emit.reserveMainRegs(c);

    const main_pc = c.buf.ops.items.len;

    var child_opt = stmt.bodyHead;
    while (child_opt) |child| {
        try genStmt(c, child);
        child_opt = child.next;
    }

    try emit.mainEnd(c, node);
    // Read before `popProc`. Afterwards `cur_proc` still points at the popped slot, which safe builds
    // overwrite with undefined bytes (a 0xAAAA = 43690-slot main stack).
    c.buf.mainStackSize = c.getMaxUsedRegisters();
    try emit.popProc(c);

    c.buf.main_pc = @intCast(main_pc);
}

pub fn genFuncBlock(c: *Chunk, stmt: *ir.FuncBlock, node: *ast.Node) !void {
    const func = stmt.func;

    // Skip if marked as skip (usually for one-off compile-time functions)
    if (stmt.skip) {
        return;
    }

    // Reserve a nop32 inst to hold a function id to access debug info.
    const header_pc = c.buf.ops.items.len;
    try c.buf.pushOpSlice(.nop32, &.{0, 0});

    const pc = c.buf.ops.items.len;
    try c.buf.markers.put(c.alloc, @intCast(pc), func);

    var id: u32 = undefined;
    if (func.type == .extern_) {
        std.debug.assert(func.data.extern_.has_impl);
        const entry = try emit.ensureExternFunc(c.compiler, func);
        id = entry.vm_id;
        c.compiler.genSymMap.getPtr(func).?.extern_func.vm_pc = @intCast(pc);
    } else {
        id = try emit.ensureFunc(c.compiler, func);
        c.compiler.genSymMap.getPtr(func).?.func.pc = @intCast(pc);
    }
    c.buf.setOpArgU32(header_pc + 1, id);
    c.vm.log_tracev("gen {s} {}", .{stmt.func.name(), id});
    
    std.debug.assert(c.vm.funcSyms.items[id].type == .null);

    const params = stmt.params[0..func.sig.params_len];

    try pushFuncBlock(c, stmt, params, node);

    const chk_stk_pc = c.buf.ops.items.len;
    try c.buf.func_table.append(c.alloc, chk_stk_pc);
    try c.pushFCode(.chk_stk, &.{ 0, 0 }, node);
    // The parameters. A fiber that did not start yet is found at its entry (`Thread.patchFiberPtrs`).
    try emit.push_site_ptr_layout(c, chk_stk_pc);

    try genStmts(c, stmt.bodyHead);
    try gen_cancel_pads(c);

    c.buf.ops.items[chk_stk_pc + 1].val = c.cur_proc.ret_size;

    const stack_size = c.getMaxUsedRegisters();
    c.buf.ops.items[chk_stk_pc + 2].val = stack_size;

    // The generator's heap frame must cover every register the body uses, not just the params that were
    // reserved when `ret_gen` was emitted. Locals, loop state and temps live across `yield`.
    if (c.cur_proc.ret_gen_pc) |ret_gen_pc| {
        c.buf.ops.items[ret_gen_pc + 3].val = stack_size;
    }

    if (func.type != .extern_) {
        c.compiler.genSymMap.getPtr(func).?.func.end_pc = @intCast(c.buf.ops.items.len);
    }

    const rt_func = cy.vm.FuncSymbol.initFunc(undefined);
    emit.completeFunc(c.compiler, id, func, rt_func);
    try emit.popFuncBlockCommon(c, func);
}

fn gen_breakpoint(c: *Chunk, node: *ast.Node) !void {
    try c.pushFCode(.trap_debug, &.{}, node);
}

fn gen_await(c: *Chunk, stmt: *ir.Await, node: *ast.Node) !void {
    const childv = try genExpr(c, stmt.expr, Cstr.localOrTemp());
    // `Fiber.pc` is the `AWAIT` inst itself: it runs again at a resume.
    const pc = c.buf.ops.items.len;
    try c.pushFCode(.await_op, &.{childv.reg}, node);
    try emit.push_site_ptr_layout(c, pc);
    try push_cancel_site(c, @intFromPtr(stmt), pc);
    try emit.pop_temp_value(c, childv, node);
}

fn gen_yield_stmt(c: *Chunk, stmt: *ir.Yield, node: *ast.Node) !void {
    const pc = c.buf.ops.items.len;
    try c.pushCode(.ret_y, &.{@intCast(stmt.ret_opt_t.reg_size()), 0, @intFromBool(stmt.end)}, node);
    try genStmts(c, stmt.deinit_head);
    c.buf.ops.items[pc + 2].val = @intCast(c.buf.ops.items.len - pc);
}

fn gen_gen_next(c: *Chunk, expr: *ir.GenNext, cstr: Cstr, node: *ast.Node) !GenValue {
    // Assumes expr.base.type is the option next type.
    const inst = try emit.beginCall(c, cstr, expr.base.type, false, node);
    const gen = try genExpr(c, expr.gen, Cstr.localOrTemp());
    const pc = c.buf.ops.items.len;
    try c.pushFCode(.gen_next, &.{inst.ret.reg, inst.base, gen.reg}, node);
    try emit.push_site_ptr_layout(c, pc);
    // The generator frame returns to this inst's pad when the fiber is cancelled (`Thread.unwindFiber`).
    try push_cancel_site(c, @intFromPtr(expr), pc);
    try emit.pop_temp_value(c, gen, node);
    return emit.endCall(c, inst, expr.base.type, node);
}

/// `dst = resume(fiber)`. The fiber runs on its own stack, so this frame is not under a callee frame and
/// needs no pointer layout: its stack can not grow until the fiber gives control back.
fn gen_fiber_resume(c: *Chunk, expr: *ir.UnOp2, cstr: Cstr, node: *ast.Node) !GenValue {
    const dst = try emit.selectReg(c, expr.base.type, cstr, node);
    const fiber = try genExpr(c, expr.expr, Cstr.localOrTemp());
    try c.pushFCode(.fiber_resume, &.{dst.reg, fiber.reg}, node);
    try emit.pop_temp_value(c, fiber, node);
    return dst;
}

fn gen_gen_end(c: *Chunk, expr: *ir.GenEnd, cstr: Cstr, node: *ast.Node) !GenValue {
    _ = cstr;
    const gen_t = expr.gen.type.cast(.pointer).child_t;
    const ret_t = gen_t.sym().instance.?.params[0].asPtr(*cy.Type).cast(.func_ptr).sig.ret;
    const next_t = try cy.sema.getOptionType(c, ret_t);

    const gen = try genExpr(c, expr.gen, Cstr.localOrTemp());
    const ret = c.cur_proc.reg_end;
    const pc = c.buf.ops.items.len;
    try c.pushFCode(.gen_end, &.{ret, @intCast(ret + next_t.reg_size()), gen.reg}, node);
    try emit.push_site_ptr_layout(c, pc);
    // The generator frame returns to this inst's pad when the fiber is cancelled in its deinit block.
    try push_cancel_site(c, @intFromPtr(expr), pc);
    try emit.pop_temp_value(c, gen, node);
    return GenValue.discard();
}

fn gen_cast(c: *Chunk, expr: *ir.Cast, cstr: Cstr, node: *ast.Node) !GenValue {
    if (!expr.isRtCast) {
        return genExpr(c, expr.expr, cstr);
    }

    const dst = try emit.selectReg(c, expr.base.type, cstr, node);

    // TODO: If inst.dst is a temp, this should have a cstr of localOrExact.
    const childv = try genExpr(c, expr.expr, Cstr.localOrTemp());

    if (types.toRtConcreteType(expr.type)) |type_| {
        const shape_t = type_.pointeeOrSelf();
        try c.pushFCode(.cast, &.{ dst.reg, childv.reg, @intCast(shape_t.id()), @intFromBool(expr.type.isRefPointer()) }, node);
    } else {
        // Cast to abstract type.
        try c.pushFCode(.castAbstract, &.{ dst.reg, childv.reg, @intCast(expr.type.id()) }, node);
    }

    try emit.pop_temp_value(c, childv, node);
    return dst;
} 

fn gen_addr_of(c: *Chunk, expr: *ir.AddressOf, cstr: Cstr, node: *ast.Node) !GenValue {
    return genAddressOf2(c, expr.expr, cstr, node);
}

fn gen_addr_global(c: *Chunk, global: *cy.Sym, cstr: Cstr, node: *ast.Node) !GenValue {
    const global_id = c.compiler.genSymMap.get(global).?.varSym.id;

    const dst = try emit.selectReg(c, c.sema.ptr_void_t, cstr, node);
    if (cy.Trace) {
        var buf: [128]u8 = undefined;
        const label = try std.mem.print(&buf, "&global {s}", .{global.name()});
        try genNopLabel2(c, label, node);
    }
    const pc = c.buf.len();
    if (global.type != .extern_var and global.getValueType().?.isManaged()) {
        // A global that holds heap values belongs to the main thread: `global_addr` panics in a spawned thread.
        // See `docs/decisions/project_spawn_globals.md`.
        try c.pushFCode(.global_addr, &.{dst.reg, 0, 0, 0, 0, 0, 0, 0}, node);
        c.buf.setOpArgU48(pc + 6, @intCast(@intFromPtr(global)));
    } else {
        try c.pushCode(.const_64, &.{dst.reg, 0, 0, 0, 0}, node);
    }
    if (global.type == .extern_var) {
        try c.rt_relocations.append(c.alloc, .{ .kind = .global, .pc = pc + 2, .data = .{ .global = global_id } });
    } else {
        try c.relocations.append(c.alloc, .{ .kind = .global, .pc = pc + 2, .data = .{ .global = global_id } });
    }
    return dst;
}

fn genAddressOf2(c: *Chunk, expr: *ir.Expr, cstr: Cstr, node: *ast.Node) !GenValue {
    switch (expr.code) {
        .global => {
            const data = expr.cast(.global);
            return gen_addr_global(c, data.sym, cstr, node);
        },
        .local => {
            const data = expr.cast(.local);
            const reg = emit.toLocalReg(c, data.id);

            const dst = try emit.selectReg(c, c.sema.ptr_void_t, cstr, node);
            try emit.push_addr(c, dst.reg, reg, node);
            return dst;
        },
        .case => {
            const data = expr.cast(.case);
            return genAddressOfField(c, data.child.cast(.field), cstr, node);
        },
        .field => {
            const data = expr.cast(.field);
            return genAddressOfField(c, data, cstr, node);
        },
        .deref => {
            const deref = expr.cast(.deref);
            return genExpr(c, deref.expr, cstr);
        },
        .call => {
            if (expr.type.isPointer()) {
                return gen_call(c, expr.cast(.call), cstr, node);
            }
            return c.reportError("TODO", node);
        },
        .bitcast => {
            return genAddressOf2(c, expr.cast(.bitcast).expr, cstr, node);
        },
        .unwrap_nz => {
            // `&n.next.?` of a zero union option (`?^N`): the payload is the option itself, after the check that it
            // is not `none` (N-13).
            const option = expr.cast(.unwrap_nz).option;
            const dst = try emit.selectReg(c, c.sema.ptr_void_t, cstr, node);
            const addr = try genAddressOf2(c, option, Cstr.localOrTemp(), node);
            const val = try emit.selectReg(c, option.type, Cstr.localOrTemp(), node);
            try emit.push_load(c, val.reg, addr.reg, 0, option.type, node);
            try c.pushFCode(.unwrap_nz, &.{ val.reg, val.reg }, node);
            try emit.pop_temp_value(c, val, node);
            if (dst.type != .discard) try emit.push_mov(c, dst.reg, addr.reg, 1, node);
            try emit.pop_temp_value(c, addr, node);
            return dst;
        },
        else => {
            return c.reportErrorFmt("TODO: {}", &.{v(expr.code)}, node);
        },
    }
}

fn genAddressOfField(c: *cy.Chunk, data: *ir.Field, cstr: Cstr, node: *ast.Node) !GenValue {
    const offset = data.rec.type.pointeeOrSelf().fields().?[data.idx].offset;
    const rec = fold_rec_offset(data.rec);

    const dst = try emit.selectReg(c, c.sema.ptr_void_t, cstr, node);

    // A register-aligned field of a local record starts at one of the local's registers.
    if (local_field_base(c, rec.rec, rec.off + offset)) |reg| {
        try emit.push_addr(c, dst.reg, reg, node);
        return dst;
    }

    const rec_t = rec.rec.type;

    // A pointer or borrow (`&T`, `&&T`) record is already an address. A value record needs its address taken.
    var recv: GenValue = undefined;
    if (rec_t.isRefLike()) {
        recv = try genExpr(c, rec.rec, Cstr.localOrTemp());
    } else {
        recv = try genAddressOf2(c, rec.rec, Cstr.localOrTemp(), node);
    }

    const field_off = rec.off + offset;
    if (field_off <= std.math.maxInt(i16)) {
        try c.pushCode(.add_i16, &.{ dst.reg, recv.reg, @intCast(field_off)}, node);
    } else {
        // `add_i16` sign-extends its immediate: an offset from 32768 up would point before the record (N-24).
        const offv = GenValue.initTemp(try emit.reserve_reg_at(c, c.sema.i64_t, node));
        try emit.genConst64_(c, field_off, offv.reg, node);
        try emit.pushInlineBinExpr(c, .add, dst, recv.reg, offv.reg, node);
        try emit.pop_temp_value(c, offv, node);
    }

    try emit.pop_temp_value(c, recv, node);
    return dst;
}

fn gen_deref(c: *Chunk, expr: *ir.Deref, cstr: Cstr, node: *ast.Node) !GenValue {
    // `(&x).*` of a value local is `x`.
    if (expr.expr.code == .address_of) {
        const inner = expr.expr.cast(.address_of).expr;
        if (inner.code == .local and !inner.type.isRefLike() and inner.type == expr.base.type) {
            return gen_local(c, inner.cast(.local), cstr, node);
        }
    }
    // `p.*` of a pointer param bound to a caller local is that local.
    if (addr_of_local_value(c, expr.expr, expr.base.type)) |src| {
        if (cstr.type == .simple) {
            return GenValue.initLocal(src);
        }
        const dst = try emit.selectReg(c, expr.base.type, cstr, node);
        if (dst.type != .discard) {
            try emit.push_mov(c, dst.reg, src, @intCast(expr.base.type.reg_size()), node);
        }
        return dst;
    }
    const dst = try emit.selectReg(c, expr.base.type, cstr, node);
    const srcv = try genExpr(c, expr.expr, Cstr.localOrTemp());
    try emit.push_load(c, dst.reg, srcv.reg, 0, expr.base.type, node);
    try emit.pop_temp_value(c, srcv, node);
    return dst;
}

fn gen_case(c: *Chunk, expr: *ir.Case, cstr: Cstr, node: *ast.Node) !GenValue {
    _ = node;
    return genExpr(c, expr.child, cstr);
}

const RecOffset = struct {
    rec: *ir.Expr,
    off: usize,
};

fn fold_rec_offset(init_rec: *ir.Expr) RecOffset {
    var rec = init_rec;
    var offset: usize = 0;

    // Check to fold with previous field access.
    while (true) {
        // Stop at a pointer or borrow (`&T`, `&&T`): the fields behind it live elsewhere.
        if (rec.type.isRefLike()) {
            break;
        }
        if (rec.code == .field) {
            const field = rec.cast(.field);
            rec = field.rec;
            offset += rec.type.pointeeOrSelf().fields().?[field.idx].offset;
        } else if (rec.code == .case) {
            rec = rec.cast(.case).child;
        } else if (rec.code == .deref) {
            rec = rec.cast(.deref).expr;
        } else {
            break;
        }
    }
    return .{ .rec = rec, .off = offset };
}

fn gen_field(c: *Chunk, expr: *ir.Field, cstr: Cstr, node: *ast.Node) !GenValue {
    const ret_t = expr.base.type;

    const offset = expr.rec.type.pointeeOrSelf().fields().?[expr.idx].offset;
    const rec = fold_rec_offset(expr.rec);

    // A field of a local record is already in the local's registers.
    if (local_field_reg(c, rec.rec, rec.off + offset, ret_t)) |src| {
        if (cstr.type == .simple) {
            return GenValue.initLocal(src);
        }
        const dst = try emit.selectReg(c, ret_t, cstr, node);
        if (dst.type != .discard) {
            try emit.push_mov(c, dst.reg, src, @intCast(ret_t.reg_size()), node);
        }
        return dst;
    }

    const dst = try emit.selectReg(c, expr.base.type, cstr, node);

    const temp_start = c.cur_proc.reg_end;
    const recv = try genExpr(c, rec.rec, Cstr.localOrTemp());
    var src_ptr = recv.reg;
    if (!rec.rec.type.isRefLike()) {
        src_ptr = try emit.reserve_reg(c, c.sema.ptr_void_t);
        try emit.push_addr(c, src_ptr, recv.reg, node);
    }
    try emit.push_load(c, dst.reg, src_ptr, @intCast(rec.off + offset), ret_t, node);
    try emit.pop_regs(c, temp_start, node);
    return dst;
}

/// A value-typed local keeps its record in registers with the record's memory layout, so a field
/// that covers whole registers (8-byte aligned, a multiple of 8 bytes) is the register at
/// `base + offset / 8`. Reading or writing that register is the same as going through `addr`.
fn local_field_reg(c: *Chunk, rec: *ir.Expr, offset: usize, field_t: *cy.Type) ?Reg {
    const size = field_t.size();
    if (size == 0 or size % 8 != 0) return null;
    return local_field_base(c, rec, offset);
}

/// The register at byte `offset` of a record that lives in registers, when `offset` is register-aligned:
/// a value-typed local, or a pointer param bound to the address of a caller local (`LocalSlot.addr_of`).
fn local_field_base(c: *Chunk, rec: *ir.Expr, offset: usize) ?Reg {
    if (rec.code != .local or offset % 8 != 0) return null;
    const slot = emit.local_slot(c, rec.cast(.local).id);
    if (slot.kind == .reg and rec.type.isRefLike()) return null;
    return slot.reg + @as(Reg, @intCast(offset / 8));
}

/// The caller local a pointer local is bound to, when the whole local can stand in for `*ptr` of `val_t`.
fn addr_of_local_value(c: *Chunk, ptr: *ir.Expr, val_t: *cy.Type) ?Reg {
    if (ptr.code != .local) return null;
    const slot = emit.local_slot(c, ptr.cast(.local).id);
    if (slot.kind != .addr_of) return null;
    const size = val_t.size();
    if (size == 0 or size % 8 != 0) return null;
    return slot.reg;
}

fn gen_lift(c: *Chunk, expr: *ir.Lift, cstr: Cstr, node: *ast.Node) !GenValue {
    const dst = try emit.selectReg(c, expr.base.type, cstr, node);
    if (expr.child.code == .init) {
        const child_t = expr.child.type;
        try emit.push_new(c, dst.reg, child_t, @intCast(child_t.size()), node);
        try gen_init_to(c, dst.reg, expr.child.cast(.init), 0, 0, node);
        return dst;
    } else {
        const src = try genExpr(c, expr.child, Cstr.localOrTemp());
        const child_t = expr.child.type;

        try emit.push_new(c, dst.reg, child_t, @intCast(child_t.size()), node);
        try emit.push_store(c, dst.reg, 0, src.reg, child_t, node);
        try emit.pop_temp_value(c, src, node);
        return dst;
    }
}

fn gen_init_case(c: *Chunk, expr: *ir.InitCase, cstr: Cstr, node: *ast.Node) !GenValue {
    _ = node;
    return genExpr(c, expr.child, cstr);
}

/// Stores the fields through `dst_ptr`. `avoid_start..avoid_end` are the destination registers when the
/// destination is a local; a field value living there is copied out before any field is written.
fn gen_init_to(c: *Chunk, dst_ptr: Reg, expr: *ir.Init, avoid_start: u16, avoid_end: u16, node: *ast.Node) !void {
    const temp_start = c.cur_proc.reg_end;
    const arg_start = c.u16_stack.items.len;
    defer c.u16_stack.items.len = arg_start;
    const args = expr.args[0..expr.nargs];
    for (args) |arg_expr| {
        const arg = try gen_init_arg(c, arg_expr, avoid_start, avoid_end, node);
        try c.u16_stack.append(c.alloc, arg);
    }
    const regs = c.u16_stack.items[arg_start..];

    switch (expr.base.type.kind()) {
        .option => {
            const option_t = expr.base.type.cast(.option);
            const fields = &[_]cy.types.Field{
                option_t.fields()[0],
                .{ .sym = undefined, .type = args[1].type, .offset = 8 },
            };
            try emit.push_struct_init_to(c, dst_ptr, expr.base.type.size(), fields, regs, node);
        },
        .choice => {
            const choice_t = expr.base.type.cast(.choice);
            std.debug.assert(args[1].code == .init_case);
            const fields = &[_]cy.types.Field{
                choice_t.fields()[0],
                .{ .sym = undefined, .type = args[1].cast(.init_case).child.type, .offset = 8 },
            };
            try emit.push_struct_init_to(c, dst_ptr, expr.base.type.size(), fields, regs, node);
        },
        .c_union => {
            std.debug.assert(args[0].code == .init_case);
            const fields = &[_]cy.types.Field{
                .{ .sym = undefined, .type = args[0].cast(.init_case).child.type, .offset = 0 },
            };
            try emit.push_struct_init_to(c, dst_ptr, expr.base.type.size(), fields, regs, node);
        },
        .result => {
            const res_t = expr.base.type.cast(.result);
            std.debug.assert(args[1].code == .init_case);
            const fields = &[_]cy.types.Field{
                res_t.fields()[0],
                .{ .sym = undefined, .type = args[1].cast(.init_case).child.type, .offset = 8 },
            };
            try emit.push_struct_init_to(c, dst_ptr, expr.base.type.size(), fields, regs, node);
        },
        .struct_t => {
            const struct_t = expr.base.type.cast(.struct_t);
            try emit.push_struct_init_to(c, dst_ptr, expr.base.type.size(), struct_t.fields(), regs, node);
        },
        .partial_vector => {
            const vector_t = expr.base.type.cast(.partial_vector);
            try emit.push_zero_range(c, dst_ptr, 8 + vector_t.elem_t.size() * (args.len-1), expr.base.type.size(), node);
            try emit.push_store(c, dst_ptr, 0, regs[0], c.sema.i64_t, node);
            for (0..args.len-1) |i| {
                const offset = 8 + vector_t.elem_t.size() * i;
                try emit.push_store(c, dst_ptr, @intCast(offset), regs[i+1], vector_t.elem_t, node);
            }
        },
        .vector => {
            const vector_t = expr.base.type.cast(.vector);
            try emit.push_zero_range(c, dst_ptr, vector_t.elem_t.size() * args.len, expr.base.type.size(), node);
            for (0..args.len) |i| {
                const offset = vector_t.elem_t.size() * i;
                try emit.push_store(c, dst_ptr, @intCast(offset), regs[i], vector_t.elem_t, node);
            }
        },
        else => {
            return c.reportErrorFmt("Unsupported: {}", &.{v(expr.base.type.kind())}, node);
        },
    }
    try emit.pop_regs(c, temp_start, node);
}

fn gen_init(c: *Chunk, expr: *ir.Init, cstr: Cstr, node: *ast.Node) !GenValue {
    const dst = try emit.selectReg(c, expr.base.type, cstr, node);

    const temp_start = c.cur_proc.reg_end;

    if (dst.type != .discard and try gen_init_regs(c, dst, cstr_is_fresh(cstr), expr, node)) {
        try emit.pop_regs(c, temp_start, node);
        return dst;
    }

    // Reserve reg for dst addr.
    const dst_ptr = try emit.reserve_reg(c, c.sema.ptr_void_t);
    try emit.push_addr(c, dst_ptr, dst.reg, node);

    const dst_end: u16 = @as(u16, dst.reg) + @as(u16, @intCast(expr.base.type.reg_size()));
    try gen_init_to(c, dst_ptr, expr, dst.reg, dst_end, node);

    try emit.pop_regs(c, temp_start, node);
    return dst;
}

/// Writes an `init` whose fields all cover whole registers straight into the destination registers
/// instead of through its address. Returns false when a field is packed or the type is not handled.
fn gen_init_regs(c: *Chunk, dst: GenValue, fresh: bool, expr: *ir.Init, node: *ast.Node) !bool {
    var field_buf: [2]cy.types.Field = undefined;
    const fields = init_fields(expr, &field_buf) orelse return false;
    const args = expr.args[0..expr.nargs];
    if (fields.len != args.len) return false;
    var covered: usize = 0;
    for (fields) |field| {
        const size = field.type.size();
        if (size == 0 or size % 8 != 0 or field.offset % 8 != 0) return false;
        covered += size;
    }
    // A choice · result · `cunion` whose case is smaller than the type leaves bytes the case does not
    // cover; those are zeroed through the address (`push_zero_gaps`).
    if (covered != expr.base.type.size()) return false;

    // A temp or a local being declared can not be named by the field expressions. Another local can
    // (`p = {x=p.y, y=p.x}`), so its fields are evaluated first unless every one is a constant or a
    // local outside the destination.
    const dst_end: u16 = @as(u16, dst.reg) + @as(u16, @intCast(expr.base.type.reg_size()));
    var direct = dst.type == .temp or fresh;
    if (!direct) {
        direct = true;
        for (args) |arg| {
            if (!init_arg_is_simple(c, arg, dst.reg, dst_end)) {
                direct = false;
                break;
            }
        }
    }
    if (direct) {
        for (fields, args) |field, arg| {
            const reg = dst.reg + @as(Reg, @intCast(field.offset / 8));
            _ = try genExpr(c, arg, Cstr.toTemp(reg));
        }
        return true;
    }

    const arg_start = c.u16_stack.items.len;
    defer c.u16_stack.items.len = arg_start;
    for (args) |arg| {
        const reg = try gen_init_arg(c, arg, dst.reg, dst_end, node);
        try c.u16_stack.append(c.alloc, reg);
    }
    const regs = c.u16_stack.items[arg_start..];
    for (fields, regs) |field, src| {
        const reg = dst.reg + @as(Reg, @intCast(field.offset / 8));
        try emit.push_mov(c, reg, @intCast(src), @intCast(field.type.reg_size()), node);
    }
    return true;
}

/// The fields an `init` writes, in the order of its args. The payload of an option · choice · result
/// is a field at offset 8.
fn init_fields(expr: *ir.Init, buf: *[2]cy.types.Field) ?[]const cy.types.Field {
    const args = expr.args[0..expr.nargs];
    switch (expr.base.type.kind()) {
        .option => {
            const option_t = expr.base.type.cast(.option);
            buf.* = .{
                option_t.fields()[0],
                .{ .sym = undefined, .type = args[1].type, .offset = 8 },
            };
            return buf;
        },
        .choice => {
            const choice_t = expr.base.type.cast(.choice);
            std.debug.assert(args[1].code == .init_case);
            buf.* = .{
                choice_t.fields()[0],
                .{ .sym = undefined, .type = args[1].cast(.init_case).child.type, .offset = 8 },
            };
            return buf;
        },
        .result => {
            const res_t = expr.base.type.cast(.result);
            std.debug.assert(args[1].code == .init_case);
            buf.* = .{
                res_t.fields()[0],
                .{ .sym = undefined, .type = args[1].cast(.init_case).child.type, .offset = 8 },
            };
            return buf;
        },
        .c_union => {
            std.debug.assert(args[0].code == .init_case);
            buf[0] = .{ .sym = undefined, .type = args[0].cast(.init_case).child.type, .offset = 0 };
            return buf[0..1];
        },
        .struct_t => {
            return expr.base.type.cast(.struct_t).fields();
        },
        else => return null,
    }
}

/// A destination the expression being generated can not name: a temp, or a local being declared.
fn cstr_is_fresh(cstr: Cstr) bool {
    return cstr.type == .tempReg or (cstr.type == .localReg and cstr.data.slot.fresh);
}

/// A constant or a local outside `dst..dst_end`: evaluating it can not observe an earlier field write.
fn init_arg_is_simple(c: *Chunk, arg: *ir.Expr, dst: Reg, dst_end: u16) bool {
    switch (arg.code) {
        .const8, .const16, .const32, .const64, .truev, .falsev, .voidv => return true,
        .init_case => return init_arg_is_simple(c, arg.cast(.init_case).child, dst, dst_end),
        .local => {
            const slot = emit.local_slot(c, arg.cast(.local).id);
            // A pointer param bound to a caller local materializes as `addr`, which reads no register.
            if (slot.kind == .addr_of) return true;
            const end: u16 = @as(u16, slot.reg) + @as(u16, @intCast(arg.type.reg_size()));
            return end <= dst or slot.reg >= dst_end;
        },
        else => return false,
    }
}

/// Evaluates an `init` field. A local inside the destination registers is copied first so that a
/// field written before it can not change it.
fn gen_init_arg(c: *Chunk, arg: *ir.Expr, avoid_start: u16, avoid_end: u16, node: *ast.Node) !Reg {
    const argv = try genExpr(c, arg, Cstr.localOrTemp());
    if (argv.type == .local) {
        const end: u16 = @as(u16, argv.reg) + @as(u16, @intCast(arg.type.reg_size()));
        if (argv.reg < avoid_end and end > avoid_start) {
            const temp = try emit.reserve_reg(c, arg.type);
            try emit.push_mov(c, temp, argv.reg, @intCast(arg.type.reg_size()), node);
            return temp;
        }
    }
    return argv.reg;
}

fn gen_init_zero(c: *Chunk, expr: *ir.InitZero, cstr: Cstr, node: *ast.Node) !GenValue {
    const dst = try emit.selectReg(c, expr.base.type, cstr, node);

    const dst_ptr = try emit.reserve_reg(c, c.sema.ptr_void_t);
    try emit.push_addr(c, dst_ptr, dst.reg, node);

    try c.pushCode(.memsetz, &.{ dst_ptr, 0, @intCast(expr.size) }, node);

    try emit.pop_regs(c, dst_ptr, node);
    return dst;
}

fn gen_break(c: *Chunk, stmt: *ir.Break, node: *ast.Node) !void {
    const pc = try c.pushEmptyJump(node);
    const offset = stmt.block_offset + inline_block_base(c);
    try c.blockJumpStack.append(c.alloc, .{ .jumpT = .brk, .pc = pc, .block_offset = offset });
}

fn gen_continue(c: *Chunk, stmt: *ir.Continue, node: *ast.Node) !void {
    const pc = try c.pushEmptyJump(node);
    const offset = stmt.block_offset + inline_block_base(c);
    try c.blockJumpStack.append(c.alloc, .{ .jumpT = .cont, .pc = pc, .block_offset = offset });
}

/// IR block offsets count from the callee's function block. An inlined body starts deeper in the caller.
fn inline_block_base(c: *Chunk) u32 {
    return if (c.inline_ctx) |ctx| ctx.block_base else 0;
}

fn gen_set_deref(c: *Chunk, stmt: *ir.SetDeref, node: *ast.Node) !void {
    // `p.* = v` of a pointer param bound to a caller local assigns that local.
    if (addr_of_local_value(c, stmt.ptr, stmt.right.type)) |dst| {
        _ = try genExpr(c, stmt.right, Cstr.toLocal(dst));
        return;
    }
    const ptrv = try genExpr(c, stmt.ptr, Cstr.localOrTemp());
    const rightv = try genExpr(c, stmt.right, Cstr.localOrTemp());
    const right_t = stmt.right.type;

    try emit.push_store(c, ptrv.reg, 0, rightv.reg, right_t, node);
    try emit.pop_temp_value(c, rightv, node);
    try emit.pop_temp_value(c, ptrv, node);
}

fn gen_set_field(c: *Chunk, stmt: *ir.SetField, node: *ast.Node) !void {
    const fieldData = stmt.field.cast(.field);

    // const rec_is_pointer = c.sema.isPointerType(type_id);

    const val_t = stmt.field.type;

    const offset = fieldData.rec.type.pointeeOrSelf().fields().?[fieldData.idx].offset;
    const rec = fold_rec_offset(fieldData.rec);

    // A field of a local record is one of the local's registers, assigned like a local.
    if (local_field_reg(c, rec.rec, rec.off + offset, val_t)) |dst| {
        _ = try genExpr(c, stmt.right, Cstr.toLocal(dst));
        return;
    }

    const temp_start = c.cur_proc.reg_end;
    var dst_ptr: GenValue = undefined;

    if (!rec.rec.type.isRefLike()) {
        dst_ptr = try genAddressOf2(c, rec.rec, Cstr.localOrTemp(), node);
    } else {
        dst_ptr = try genExpr(c, rec.rec, Cstr.localOrTemp());
    }

    const rightv = try genExpr(c, stmt.right, Cstr.localOrTemp());
    try emit.push_store(c, dst_ptr.reg, @intCast(rec.off + offset), rightv.reg, val_t, node);
    try emit.pop_regs(c, temp_start, node);
}

fn gen_bitcast(c: *Chunk, expr: *ir.Bitcast, cstr: Cstr, node: *ast.Node) !GenValue {
    _ = node;
    return genExpr(c, expr.expr, cstr);
}

fn genUnwrapAddr(c: *Chunk, expr: *ir.UnwrapAddr, cstr: Cstr, node: *ast.Node) !GenValue {
    const dst = try emit.selectReg(c, expr.base.type, cstr, node);
    const choice = try genExpr(c, expr.choice, Cstr.localOrTemp());

    try c.pushFCode(.unwrap_addr, &.{ dst.reg, choice.reg, expr.tag, 8 }, node);
    try emit.pop_temp_value(c, choice, node);
    return dst;
}

fn genUnwrapNZ(c: *Chunk, expr: *ir.UnwrapNZ, cstr: Cstr, node: *ast.Node) !GenValue {
    const dst = try emit.selectReg(c, expr.base.type, cstr, node);
    const option = try genExpr(c, expr.option, Cstr.localOrTemp());
    try c.pushFCode(.unwrap_nz, &.{ dst.reg, option.reg}, node);
    try emit.pop_temp_value(c, option, node);
    return dst;
}

fn gen_i2f(c: *Chunk, expr: *ir.UnOp2, cstr: Cstr, node: *ast.Node) !GenValue {
    const dst = try emit.selectReg(c, expr.base.type, cstr, node);
    const src = try genExpr(c, expr.expr, Cstr.localOrTemp());
    // The upper bits of a narrow int register are undefined. Extend from the int's width first.
    const src_t = expr.expr.type;
    switch (src_t.kind()) {
        .int => {
            const bits = src_t.cast(.int).bits;
            if (bits < 64) try emit.push_sext(c, src.reg, src.reg, @intCast(bits), node);
        },
        .raw => {
            const bits = src_t.cast(.raw).bits;
            if (bits < 64) try emit.push_zext(c, src.reg, src.reg, @intCast(bits), node);
        },
        else => {},
    }
    // A raw value is unsigned. Below 64 bits the zero extended value is a positive `i64`.
    const unsigned = src_t.kind() == .raw and src_t.cast(.raw).bits == 64;
    const to_f64 = expr.base.type.id() == bt.F64;
    const op: cy.OpCode = if (unsigned) (if (to_f64) .u2f else .u2f32) else (if (to_f64) .i2f else .i2f32);
    try c.pushCode(op, &.{ dst.reg, src.reg}, node);
    try emit.pop_temp_value(c, src, node);
    return dst;
}

fn gen_trunc(c: *Chunk, expr: *ir.Trunc, cstr: Cstr, node: *ast.Node) !GenValue {
    _ = node;
    // Trunc just leaves the significant bits undefined.
    return genExpr(c, expr.expr, cstr);
}

fn gen_fabs(c: *Chunk, expr: *ir.UnOp2, cstr: Cstr, node: *ast.Node) !GenValue {
    const dst = try emit.selectReg(c, expr.base.type, cstr, node);
    const src = try genExpr(c, expr.expr, Cstr.localOrTemp());
    if (expr.base.type.id() == bt.F64) {
        try c.pushCode(.fabs, &.{dst.reg, src.reg}, node);
    } else {
        try c.pushCode(.f32abs, &.{ dst.reg, src.reg}, node);
    }
    try emit.pop_temp_value(c, src, node);
    return dst;
}

fn gen_f2i(c: *Chunk, expr: *ir.UnOp2, cstr: Cstr, node: *ast.Node) !GenValue {
    const dst = try emit.selectReg(c, expr.base.type, cstr, node);
    const src = try genExpr(c, expr.expr, Cstr.localOrTemp());
    if (expr.expr.type.id() == bt.F64) {
        try c.pushFCode(.f2i, &.{ dst.reg, src.reg}, node);
    } else {
        try c.pushFCode(.f32_2i, &.{ dst.reg, src.reg}, node);
    }
    try emit.pop_temp_value(c, src, node);
    return dst;
}

fn gen_sext(c: *Chunk, expr: *ir.Widen, cstr: Cstr, node: *ast.Node) !GenValue {
    const dst = try emit.selectReg(c, expr.base.type, cstr, node);
    const src = try genExpr(c, expr.expr, Cstr.localOrTemp());
    try emit.push_sext(c, dst.reg, src.reg, @intCast(expr.src_bits), node);
    try emit.pop_temp_value(c, src, node);
    return dst;
}

fn gen_zext(c: *Chunk, expr: *ir.Widen, cstr: Cstr, node: *ast.Node) !GenValue {
    const dst = try emit.selectReg(c, expr.base.type, cstr, node);
    const src = try genExpr(c, expr.expr, Cstr.localOrTemp());
    try emit.push_zext(c, dst.reg, src.reg, @intCast(expr.src_bits), node);
    try emit.pop_temp_value(c, src, node);
    return dst;
}

fn gen_void(c: *Chunk, cstr: Cstr, node: *ast.Node) !GenValue {
    if (cstr.type == .discard) {
        return GenValue.discard();
    }
    const dst = try emit.selectReg(c, c.sema.void_t, cstr, node);
    // Does not generate inst.
    return dst;
}

fn gen_undef(c: *Chunk, expr: *ir.SimpleExpr, cstr: Cstr, node: *ast.Node) !GenValue {
    const dst = try emit.selectReg(c, expr.base.type, cstr, node);
    // Nop.
    return dst;
}

fn gen_true(c: *Chunk, cstr: Cstr, node: *ast.Node) !GenValue {
    const dst = try emit.selectReg(c, c.sema.bool_t, cstr, node);
    try c.pushCode(.true, &.{dst.reg}, node);
    return dst;
}

fn gen_false(c: *Chunk, cstr: Cstr, node: *ast.Node) !GenValue {
    const dst = try emit.selectReg(c, c.sema.bool_t, cstr, node);
    try c.pushCode(.false, &.{dst.reg}, node);
    return dst;
}

fn gen_const8(c: *Chunk, expr: *ir.Const8, cstr: Cstr, node: *ast.Node) !GenValue {
    const dst = try emit.selectReg(c, expr.base.type, cstr, node);
    try c.pushCode(.const_16, &.{ dst.reg, expr.val }, node);
    return dst;
}

fn gen_const16(c: *Chunk, expr: *ir.Const16, cstr: Cstr, node: *ast.Node) !GenValue {
    const dst = try emit.selectReg(c, expr.base.type, cstr, node);
    try c.pushCode(.const_16, &.{ dst.reg, expr.val }, node);
    return dst;
}

fn gen_const32(c: *Chunk, expr: *ir.Const32, cstr: Cstr, node: *ast.Node) !GenValue {
    const dst = try emit.selectReg(c, expr.base.type, cstr, node);
    const pc = c.buf.ops.items.len;
    try c.pushCode(.const_32, &.{ dst.reg, 0, 0 }, node);
    c.buf.setOpArgU32(pc + 2, expr.val);
    return dst;
}

fn genIsZero(c: *Chunk, expr: *ir.IsZero, cstr: Cstr, node: *ast.Node) !GenValue {
    const dst = try emit.selectReg(c, expr.base.type, cstr, node);

    const childv = try genExpr(c, expr.child, Cstr.localOrTemp());

    try c.pushCode(.is_zero, &.{dst.reg, childv.reg}, node);
    try emit.pop_temp_value(c, childv, node);
    return dst;
}

fn gen_retain(c: *Chunk, expr: *ir.Retain, cstr: Cstr, node: *ast.Node) !GenValue {
    const child = try genExpr(c, expr.expr, cstr);

    try c.pushCode(.retain, &.{ child.reg }, node);
    return child;
}

fn gen_string(c: *Chunk, expr: *ir.String, cstr: Cstr, node: *ast.Node) !GenValue {
    const dst = try emit.selectReg(c, expr.base.type, cstr, node);
    if (expr.base.type.id() == bt.Str) {
        try emit.pushConstString(c, expr.raw(), dst.reg, node);
    } else if (expr.base.type.isPointer()) {
        try emit.pushConstStrZPtr(c, expr.raw(), dst.reg, node);
    } else {
        return error.Unexpected;
    }
    return dst;
}

fn genUnOp2(c: *Chunk, expr: *ir.UnOp2, op: cy.OpCode, cstr: Cstr, node: *ast.Node) !GenValue {
    const dst = try emit.selectReg(c, expr.base.type, cstr, node);
    const childv = try genExpr(c, expr.expr, Cstr.localOrTemp());
    try emit.pushInlineUnExpr(c, op, dst.reg, childv.reg, node);
    try emit.pop_temp_value(c, childv, node);
    return dst;
}

fn genUnOp(c: *Chunk, expr: *ir.UnOp, cstr: Cstr, node: *ast.Node) !GenValue {
    const dst = try emit.selectReg(c, expr.base.type, cstr, node);

    const childv = try genExpr(c, expr.expr, Cstr.localOrTemp());

    switch (expr.op) {
        .lnot => {
            try c.pushCode(.lnot, &.{dst.reg, childv.reg}, node);
        },
        .minus,
        .bitwiseNot => {
            if (expr.childT == c.sema.i64_t and expr.op == .minus) {
                try c.pushFCode(.neg_ovf, &.{ dst.reg, childv.reg, 64 }, node);
            } else if (expr.childT == c.sema.i64_t) {
                try emit.pushInlineUnExpr(c, emit.getIntUnaryOpCode(expr.op), dst.reg, childv.reg, node);
            } else if (expr.childT == c.sema.f64_t) {
                try emit.pushInlineUnExpr(c, emit.getFloatUnaryOpCode(expr.op), dst.reg, childv.reg, node);
            } else return error.Unexpected;
            // Builtin unary expr do not have retained child.
        },
        else => {
            return c.reportErrorFmt("Unsupported op: {}", &.{v(expr.op)}, node);
        }
    }

    try emit.pop_temp_value(c, childv, node);
    return dst;
}

fn gen_call_trait(c: *Chunk, expr: *ir.CallTrait, cstr: Cstr, node: *ast.Node) !GenValue {
    const ret_t = expr.base.type;
    const inst = try emit.beginCall(c, cstr, ret_t, true, node);

    // Trait struct is reserved over the callee and the first argument (the receiver).
    var temp = try emit.reserve_reg(c, expr.trait.type);
    _ = try genExpr(c, expr.trait, Cstr.toTemp(temp));

    // Args. Skip impl receiver.
    const args = expr.args[1..expr.nargs];
    for (args) |arg| {
        temp = try emit.reserve_reg(c, arg.type);
        _ = try genExpr(c, arg, Cstr.toTemp(temp));
    }

    const pc = c.buf.ops.items.len;
    try c.pushFCode(.call_trait, &.{inst.base, @intCast(expr.vtable_idx) }, node);
    try emit.push_site_ptr_layout(c, pc);
    try push_cancel_site(c, @intFromPtr(expr), pc);
    try emit.push_chk_err_set_dyn(c, inst, ret_t, node);

    return emit.endCall(c, inst, ret_t, node);
}

fn genCallIntrinsic(c: *Chunk, call: *ir.Call, cstr: Cstr, intrinsic: Intrinsic, node: *ast.Node) !GenValue {
    switch (intrinsic) {
        .null => {
            return error.Unexpected;
        },
        .dtor_str => {
            const borrow = try genExpr(c, call.args[0], Cstr.localOrTemp());
            try c.pushCode(.dtor_str, &.{borrow.reg}, node);
            try emit.pop_temp_value(c, borrow, node);
            return GenValue.discard();
        },
        .cmp_str => {
            const dst = try emit.selectReg(c, call.base.type, cstr, node);
            const borrow_a = try genExpr(c, call.args[0], Cstr.localOrTemp());
            const borrow_b = try genExpr(c, call.args[1], Cstr.localOrTemp());
            try c.pushCode(.cmp_str, &.{dst.reg, borrow_a.reg, borrow_b.reg }, node);
            try emit.pop_temp_value(c, borrow_b, node);
            try emit.pop_temp_value(c, borrow_a, node);
            return dst;
        },
        .copy_str => {
            // `@copy[str](src Ptr[str])`: Load the 3 words and retain the buffer.
            if (cstr.type == .discard) {
                return GenValue.discard();
            }
            const dst = try emit.selectReg(c, call.base.type, cstr, node);
            const src_ptr = try genExpr(c, call.args[0], Cstr.localOrTemp());
            try c.pushCode(.copy_str, &.{dst.reg, src_ptr.reg}, node);
            try emit.pop_temp_value(c, src_ptr, node);
            return dst;
        },
    }
}

fn genCallExternPtr(c: *Chunk, expr: *ir.CallPtr, func_ptr: *cy.types.FuncPtr, cstr: Cstr, node: *ast.Node) !GenValue {
    const ret_t = expr.base.type;
    const inst = try emit.beginCall(c, cstr, ret_t, false, node);

    const args = expr.args[0..expr.nargs];

    // Push func pointer as the first arg.
    var temp = try emit.reserve_reg(c, expr.callee.type);
    _ = try genExpr(c, expr.callee, Cstr.toTemp(temp));

    var exp_arg_reg = c.cur_proc.reg_end;
    for (args) |arg| {
        temp = try emit.reserve_reg(c, arg.type);
        if (cy.Trace) {
            if (temp != exp_arg_reg) return error.Unexpected;
            exp_arg_reg += @intCast(arg.type.reg_size());
        }
        _ = try genExpr(c, arg, Cstr.toTemp(temp));
    }

    _ = try emit.ensureExternFuncPtrDispatch(c.compiler, func_ptr);

    // Invoke extern function pointer dispatch.
    const start = c.buf.ops.items.len;
    try c.pushFCode(.call_host, &.{ inst.base, 0, 0, 0 }, node);
    try c.rt_relocations.append(c.alloc, .{.kind = .extern_func_ptr, .pc = start + 2, .data = .{.extern_func_ptr = func_ptr}});

    return emit.endCall(c, inst, ret_t, node);
}

fn gen_call(c: *Chunk, expr: *ir.Call, cstr: Cstr, node: *ast.Node) !GenValue {
    log.tracev("call {s}", .{expr.func.name()});

    if (expr.func.info.gen_intrinsic > 0) {
        return genCallIntrinsic(c, expr, cstr, @fromBackingInt(@intCast(expr.func.info.gen_intrinsic)), node);
    }

    // Inlining extends the caller's frame, so it stops at `inline_max_reg_end`. Error paths stay calls.
    if (c.cold_depth == 0 and c.cur_proc.reg_end < inline_max_reg_end and can_inline(expr.func)) {
        if (inline_cost_fits(c, expr.func)) |cost| {
            return gen_inline_call(c, expr, cost, cstr, node);
        }
    }

    const ret_t = expr.base.type;
    var callee_ret_t = ret_t;
    if (expr.func.info.generator) {
        const gen_t = ret_t.cast(.pointer).child_t;
        const val_t = gen_t.sym().instance.?.params[0].asPtr(*cy.Type).cast(.func_ptr).sig.ret;
        const next_t = try cy.sema.getOptionType(c, val_t);
        if (next_t.size() > ret_t.size()) {
            callee_ret_t = next_t;
        }
    }
    const inst = try emit.beginCall(c, cstr, callee_ret_t, false, node);

    const args = expr.args[0..expr.numArgs];

    var exp_arg_reg = c.cur_proc.reg_end;
    for (args) |arg| {
        const temp = try emit.reserve_reg(c, arg.type);
        if (cy.Trace) {
            if (temp != exp_arg_reg) return error.Unexpected;
            exp_arg_reg += @intCast(arg.type.reg_size());
        }
        _ = try genExpr(c, arg, Cstr.toTemp(temp));
    }

    const call_pc = c.buf.ops.items.len;
    if (expr.func.type == .extern_) {
        // const rt_id = (try emit.ensureExternFunc(c.compiler, expr.func)).vm_id;
        try emit.pushCall(c, inst.base, expr.func, node);
    } else {
        // const rt_id = try emit.ensureFunc(c.compiler, expr.func);
        try emit.pushCall(c, inst.base, expr.func, node);
    }
    try push_cancel_site(c, @intFromPtr(expr), call_pc);
    if (expr.func.type == .hostFunc and inst.ret.type != .discard) {
        try emit.push_chk_err_set(c, inst.ret.reg, expr.func, node);
    }

    return emit.endCall(c, inst, ret_t, node);
}

/// State while generating an inlined callee body. See `docs/decisions/project_bc_inline.md`.
pub const InlineCtx = struct {
    /// Enclosing inline. Its body contains this call site.
    parent: ?*InlineCtx,
    func: *cy.Func,
    /// 1 for an inline in a proc body, 2 for an inline inside it, and so on.
    depth: u8,
    /// IR nodes inlined under the outermost inline, including nested ones. Only kept in the outermost ctx.
    total_cost: u32,
    /// Index into `ByteCodeBuffer.inline_sites`.
    site: u32,
    /// Caller's block depth at the call. Added to the callee's IR block offsets.
    block_base: u32,
    /// Call site node.
    node: *ast.Node,
    /// Callee's source chunk.
    src_chunk: u32,
    /// Callee's index into `Chunk.funcs_debug`.
    frame_id: u32,
    ret_reg: Reg,
    /// `ret_reg` is a register the body can not name: a fresh temp, the caller's temp destination,
    /// or a local being declared. A `return {…}` then writes its fields straight into it. Another
    /// local destination may be read by the body (`p = f(&p)`), so it keeps the local rules of
    /// `gen_init_regs`.
    ret_is_temp: bool,
    /// The callee's top level body. A trailing `ret` there needs no jump.
    body_head: ?*ir.Stmt,
    /// `jump` insts that go to the end of the inlined body.
    end_jumps: std.ArrayList(u32),
    /// The inlined call expr (the key of its cancel pad) and `Chunk.inline_local_base` outside of the body.
    call_key: usize,
    outer_local_base: usize,
};

/// A site that a frame can be at while its fiber is suspended, with what it takes to generate the site's
/// cancel pad after the function body (`gen_cancel_pads`).
pub const CancelSite = struct {
    /// Key in `ByteCodeBuffer.cancel_table`: the pc that the frame is found with.
    pc: u32,
    reg_end: Reg,
    /// Copy of `Chunk.bc_local_map` at the site.
    local_map: []LocalSlot,
    /// Copy of `ByteCodeBuffer.ptr_layout_builder` at the site, and `Proc.num_ptr_locals` there. The pad is
    /// generated from this state: its frame is patched like any other when the stack moves while the pad runs
    /// (a `@deinit` that the pad calls can grow the stack, and a later `@deinit` can read a borrow).
    ptr_layout: []cy.bytecode.PtrSlot = &.{},
    num_ptr_locals: usize = 0,
    /// The pad of the site, then the pad of each inlined call that the site is inside of, innermost first.
    parts: [inline_max_depth + 1]Part,
    num_parts: u8,
    /// The frame keeps running when the fiber is cancelled (`sema_call.CancelPad.keep`). No pad is generated and
    /// `parts` is empty.
    keep: bool = false,

    pub const Part = struct {
        head: *ir.Stmt,
        local_base: usize,
    };
};

const inline_max_nodes = 40;
/// Node limit for a function marked `#[inline]`.
const inline_max_nodes_attr = 120;
/// Nested inlines stop at this depth.
const inline_max_depth = 3;
/// Limit on IR nodes inlined under one outermost call site, so nesting does not multiply code size.
const inline_max_total = 160;
/// A body up to this many nodes is inlined at any site. Bigger bodies only at hot sites (in a loop) or with `#[inline]`.
const inline_small_nodes = 16;
const inline_max_params = 8;
/// An inlined body adds its registers to the caller's frame. Inlining stops when the caller's frame reaches this
/// size, which keeps hot frames small. It is a choice, not the register width: `Reg` and the `chk_stk` frame size are u16.
const inline_max_reg_end = 160;

/// Returns the cost of inlining `func` at the current site, or null when nesting limits are reached.
/// A self call (recursion) is unrolled one level: the site is hot, and the copy's own calls stay calls
/// because the inline context chain already holds the function.
/// Whether the frame at this point of the generation is a destruction routine all the way, including the bodies
/// that are inlined into it (`sema_call.isCancelKeepFunc`). A cancel lets such a frame finish.
fn keep_chain(c: *Chunk) bool {
    const proc_func = c.funcs_debug.items[c.cur_proc.id].func orelse return false;
    if (!cy.sema_call.isCancelKeepFunc(c.compiler, proc_func)) return false;
    var cur = c.inline_ctx;
    while (cur) |cx| : (cur = cx.parent) {
        if (!cy.sema_call.isCancelKeepFunc(c.compiler, cx.func)) return false;
    }
    return true;
}

/// A cancel site inside an inlined body needs every frame part of it to be like the site (`push_cancel_site`):
/// all destruction routines, or none. Keeps the mix from where a fiber can stop: a destruction routine that can
/// run a script's `@deinit` stays a call from other code, and a script's function stays a call from a
/// destruction routine.
fn inline_keeps_cancel(c: *Chunk, func: *cy.Func) bool {
    const callee_keep = cy.sema_call.isCancelKeepFunc(c.compiler, func);
    if (keep_chain(c)) {
        if (callee_keep) return true;
        const decl = func.decl orelse return true;
        return c.compiler.chunks.items[decl.src()].is_builtin;
    }
    if (!callee_keep) return true;
    const subject = cy.sema_call.cancelKeepSubject(c, func) orelse return false;
    return !cy.sema_call.destructMayRunScript(c, subject, 0);
}

fn inline_cost_fits(c: *Chunk, func: *cy.Func) ?u32 {
    if (!inline_keeps_cancel(c, func)) return null;
    const proc_func = c.funcs_debug.items[c.cur_proc.id].func;
    const self_call = proc_func == func;
    // `can_inline` cached the body's node count.
    const block = func.data.userFunc.loc.cast(.funcBlock);
    const cost = block.bc_inline_cost;
    const hot = c.cur_proc.loop_depth > 0 or (if (proc_func) |f| f.info.bc_hot else false);
    if (cost > inline_small_nodes and !hot and !block.bc_inline_attr and !self_call) return null;
    const ctx = c.inline_ctx orelse return cost;
    if (ctx.depth >= inline_max_depth) return null;
    var root = ctx;
    var cur: ?*InlineCtx = ctx;
    while (cur) |cx| {
        if (cx.func == func) return null;
        root = cx;
        cur = cx.parent;
    }
    if (root.total_cost + cost > inline_max_total) return null;
    return cost;
}

const InlineCount = struct {
    n: u32,
    limit: u32,
    /// Params assigned or address-taken in the body (`ir.FuncBlock.bc_param_pinned`).
    pinned: u32 = 0,

    fn pin_local(self: *InlineCount, id: u8) void {
        if (id < 32) self.pinned |= @as(u32, 1) << @intCast(id);
    }
};

/// `#[inline]` raises the node limit for a hot function that is too big for the default limit.
fn has_inline_attr(func: *cy.Func) bool {
    const decl = func.decl orelse return false;
    if (decl.type() != .funcDecl) return false;
    for (decl.cast(.funcDecl).attrs.slice()) |attr| {
        if (attr.type == .inline_) return true;
    }
    return false;
}

/// Whether `func` is a small function whose IR body only uses allowed statements and expressions.
/// Calls inside the body are generated as calls or nested inlines. Inline sites are expanded in stack traces.
fn can_inline(func: *cy.Func) bool {
    switch (func.info.bc_inline) {
        1 => return true,
        2 => return false,
        else => {},
    }
    if (check_inline(func)) |count| {
        func.info.bc_inline = 1;
        const block = func.data.userFunc.loc.cast(.funcBlock);
        block.bc_inline_cost = count.n;
        block.bc_inline_attr = has_inline_attr(func);
        block.bc_param_pinned = count.pinned;
        return true;
    }
    func.info.bc_inline = 2;
    return false;
}

/// Returns the body's IR node count (and pinned params) when `func` can be inlined.
fn check_inline(func: *cy.Func) ?InlineCount {
    if (func.type != .userFunc) return null;
    if (func.info.generator or func.info.extern_) return null;
    // A function that does not return runs at most once per call site, so the call is not worth removing.
    if (func.sig.ret.id() == bt.Never) return null;
    if (func.sig.params_len > inline_max_params) return null;
    const loc = func.data.userFunc.loc;
    if (loc.code != .funcBlock) return null;
    const block = loc.cast(.funcBlock);
    if (block.skip) return null;
    var count = InlineCount{
        .n = 0,
        .limit = if (has_inline_attr(func)) inline_max_nodes_attr else inline_max_nodes,
    };
    if (!check_inline_stmts(block.bodyHead, &count)) return null;
    return count;
}

fn check_inline_stmts(head: ?*ir.Stmt, count: *InlineCount) bool {
    var stmt_opt = head;
    while (stmt_opt) |stmt| {
        count.n += 1;
        if (count.n > count.limit) return false;
        switch (stmt.code) {
            .declare_local => {
                const data = stmt.cast(.declare_local);
                if (data.init) |init| {
                    if (!check_inline_expr(init, count)) return false;
                }
            },
            .set_local => {
                const data = stmt.cast(.set_local);
                count.pin_local(data.id);
                if (!check_inline_expr(data.right, count)) return false;
            },
            .set_ret => if (!check_inline_expr(stmt.cast(.set_ret).right, count)) return false,
            .set_global => if (!check_inline_expr(stmt.cast(.set_global).expr, count)) return false,
            .set_field => {
                const data = stmt.cast(.set_field);
                if (!check_inline_expr(data.field, count)) return false;
                if (!check_inline_expr(data.right, count)) return false;
            },
            .set_deref => {
                const data = stmt.cast(.set_deref);
                if (!check_inline_expr(data.ptr, count)) return false;
                if (!check_inline_expr(data.right, count)) return false;
            },
            .discard => if (!check_inline_expr(stmt.cast(.discard).expr, count)) return false,
            .if_block => {
                const data = stmt.cast(.if_block);
                if (!check_inline_expr(data.cond_expr, count)) return false;
                if (!check_inline_stmts(data.body_head, count)) return false;
            },
            .block => if (!check_inline_stmts(stmt.cast(.block).bodyHead, count)) return false,
            // Loops use the caller's absolute block depth, and `break_` · `continue_` add `InlineCtx.block_base`.
            // A backward jump checkpoint inside the body is expanded through the inline site like any other pc.
            .loop_block => if (!check_inline_stmts(stmt.cast(.loop_block).body_head, count)) return false,
            .forRangeStmt => {
                const data = stmt.cast(.forRangeStmt);
                if (!check_inline_expr(data.start, count)) return false;
                if (!check_inline_expr(data.end, count)) return false;
                if (data.step) |step| if (!check_inline_expr(step, count)) return false;
                if (!check_inline_stmts(data.declHead, count)) return false;
                if (!check_inline_stmts(data.bodyHead, count)) return false;
            },
            .break_,
            .continue_,
            .ret,
            .trap,
            .nop_label,
            .pop_locals,
            .release => {},
            else => return false,
        }
        stmt_opt = stmt.next;
    }
    return true;
}

fn check_inline_expr(expr: *ir.Expr, count: *InlineCount) bool {
    count.n += 1;
    if (count.n > count.limit) return false;
    switch (expr.code) {
        .local,
        .const8,
        .const16,
        .const32,
        .const64,
        .truev,
        .falsev,
        .voidv,
        .undef,
        .string,
        .global,
        .init_zero => return true,
        .and_op, .or_op, .xor, .lsl, .asr, .lsr, .add, .sub, .imul, .mul, .div, .idiv, .mod, .imod,
        .fadd, .fsub, .fmod, .fmul, .fdiv => {
            // All of these are `BinOp2`. `cast` would check the exact code in Trace builds.
            const data: *ir.BinOp2 = @ptrCast(@alignCast(expr));
            return check_inline_expr(data.left, count) and check_inline_expr(data.right, count);
        },
        .cmp => {
            const data = expr.cast(.cmp);
            return check_inline_expr(data.left, count) and check_inline_expr(data.right, count);
        },
        .binary_op => {
            const data = expr.cast(.binary_op);
            return check_inline_expr(data.left, count) and check_inline_expr(data.right, count);
        },
        .unary_op => return check_inline_expr(expr.cast(.unary_op).expr, count),
        .neg, .not, .fneg, .fabs, .f2i, .i2f => {
            const data: *ir.UnOp2 = @ptrCast(@alignCast(expr));
            return check_inline_expr(data.expr, count);
        },
        .sext, .zext => {
            const data: *ir.Widen = @ptrCast(@alignCast(expr));
            return check_inline_expr(data.expr, count);
        },
        .is_zero => return check_inline_expr(expr.cast(.is_zero).child, count),
        .field => return check_inline_expr(expr.cast(.field).rec, count),
        .cast => {
            return check_inline_expr(expr.cast(.cast).expr, count);
        },
        .bitcast => return check_inline_expr(expr.cast(.bitcast).expr, count),
        .address_of => {
            const inner = expr.cast(.address_of).expr;
            if (inner.code == .local) count.pin_local(inner.cast(.local).id);
            return check_inline_expr(inner, count);
        },
        .deref => return check_inline_expr(expr.cast(.deref).expr, count),
        .trunc => return check_inline_expr(expr.cast(.trunc).expr, count),
        .retain => return check_inline_expr(expr.cast(.retain).expr, count),
        .init => {
            const data = expr.cast(.init);
            for (data.args[0..data.nargs]) |arg| {
                if (!check_inline_expr(arg, count)) return false;
            }
            return true;
        },
        .call => {
            // A call in an inlined body is generated as a call or a nested inline (`inline_cost_fits` decides).
            const data = expr.cast(.call);
            for (data.args[0..data.numArgs]) |arg| {
                if (!check_inline_expr(arg, count)) return false;
            }
            return true;
        },
        else => return false,
    }
}

fn inline_ret_jump(c: *Chunk, ctx: *InlineCtx, stmt: *ir.Stmt, node: *ast.Node) !void {
    // A return that ends the callee's top level body falls through to the end.
    // Only `trap` (an unreachable end marker, skipped when inlining) may follow it.
    var rest = stmt.next;
    while (rest) |r| {
        if (r.code != .trap) break;
        rest = r.next;
    }
    if (rest == null and is_top_level_stmt(ctx.body_head, stmt)) {
        return;
    }
    const pc = try c.pushEmptyJump(node);
    try ctx.end_jumps.append(c.alloc, pc);
}

fn is_top_level_stmt(head: ?*ir.Stmt, target: *ir.Stmt) bool {
    var stmt_opt = head;
    while (stmt_opt) |stmt| {
        if (stmt == target) return true;
        stmt_opt = stmt.next;
    }
    return false;
}

/// The caller local behind a pointer arg: `&local`, or a pointer param that is itself bound to one.
fn addr_of_local_arg(c: *Chunk, arg: *ir.Expr) ?Reg {
    switch (arg.code) {
        .address_of => {
            const inner = arg.cast(.address_of).expr;
            if (inner.code != .local) return null;
            const slot = emit.local_slot(c, inner.cast(.local).id);
            if (slot.kind != .reg) return null;
            return slot.reg;
        },
        .local => {
            const slot = emit.local_slot(c, arg.cast(.local).id);
            if (slot.kind != .addr_of) return null;
            return slot.reg;
        },
        else => return null,
    }
}

/// Generates the callee's IR body in the caller's proc instead of a `call`.
/// Args are evaluated into temps like a call, and the callee's param locals are bound to them.
fn gen_inline_call(c: *Chunk, expr: *ir.Call, cost: u32, cstr: Cstr, node: *ast.Node) !GenValue {
    const func = expr.func;
    const block = func.data.userFunc.loc.cast(.funcBlock);
    const ret_t = expr.base.type;
    const ret_size: u16 = @intCast(ret_t.reg_size());

    const temp_start = c.cur_proc.reg_end;
    // Return straight into the destination when it is a register. Args are copied to fresh temps
    // before the body runs, so `x = f(x)` still reads the old `x`.
    const direct_dst = ret_size > 0 and (cstr.type == .localReg or cstr.type == .tempReg);
    var ret_reg: Reg = 0;
    if (direct_dst) {
        ret_reg = cstr.data.slot.dst;
    } else if (ret_size > 0) {
        ret_reg = try emit.reserve_reg(c, ret_t);
    }

    const saved_local_base = c.inline_local_base;
    const saved_local_len = c.bc_local_map.items.len;

    const args = expr.args[0..expr.numArgs];
    var arg_slots: [inline_max_params]LocalSlot = undefined;
    for (args, 0..) |arg, i| {
        // `&local` binds the param to the local itself when the body never assigns the param or takes
        // its address, so field and deref accesses in the body read the local's registers.
        const pinned = i >= 32 or (block.bc_param_pinned >> @intCast(i)) & 1 != 0;
        if (!pinned) {
            if (addr_of_local_arg(c, arg)) |reg| {
                arg_slots[i] = .{ .reg = reg, .kind = .addr_of };
                continue;
            }
        }
        const temp = try emit.reserve_reg(c, arg.type);
        _ = try genExpr(c, arg, Cstr.toTemp(temp));
        arg_slots[i] = .{ .reg = temp, .kind = .reg };
    }

    // Bind callee param locals to the arg temps.
    c.inline_local_base = c.bc_local_map.items.len;
    for (arg_slots[0..args.len]) |slot| {
        try c.bc_local_map.append(c.alloc, slot);
    }

    const frame_id: u32 = @intCast(c.funcs_debug.items.len);
    try c.funcs_debug.append(c.alloc, .{ .func = func, .name = func.name(), .src_chunk = func.decl.?.src() });

    // The site is added before the body so sites stay ordered by `start`, a parent before its nested sites.
    const parent = c.inline_ctx;
    var call_loc = node.pos();
    var caller_frame = c.cur_proc.id;
    if (parent) |p| {
        caller_frame = p.frame_id;
        if (node.src() != p.src_chunk) call_loc = cy.NullId;
    }
    const site: u32 = @intCast(c.buf.inline_sites.items.len);
    const start_pc: u32 = @intCast(c.buf.ops.items.len);
    try c.buf.inline_sites.append(c.alloc, .{
        .start = start_pc,
        .end = start_pc,
        .call_loc = call_loc,
        .caller_frame = caller_frame,
        .parent = if (parent) |p| p.site else cy.NullId,
    });

    var ctx = InlineCtx{
        .parent = parent,
        .func = func,
        .depth = if (parent) |p| p.depth + 1 else 1,
        .total_cost = cost,
        .site = site,
        .block_base = c.cur_proc.block_depth,
        .node = node,
        .src_chunk = func.decl.?.src(),
        .frame_id = frame_id,
        .ret_reg = ret_reg,
        .ret_is_temp = cstr.type != .localReg or cstr.data.slot.fresh,
        .body_head = block.bodyHead,
        .end_jumps = .empty,
        .call_key = @intFromPtr(expr),
        .outer_local_base = saved_local_base,
    };
    defer ctx.end_jumps.deinit(c.alloc);
    if (parent) |p| {
        var root = p;
        while (root.parent) |pp| root = pp;
        root.total_cost += cost;
    }
    c.inline_ctx = &ctx;
    const saved_cur_node = c.curNode;
    {
        defer {
            c.inline_ctx = parent;
            c.inline_local_base = saved_local_base;
            c.curNode = saved_cur_node;
        }
        try emit.pushBlock(c, node);
        try genStmts(c, block.bodyHead);
        try emit.popBlock(c);
    }
    for (ctx.end_jumps.items) |pc| {
        try c.patchJumpToCurPc(pc, node);
    }
    c.bc_local_map.items.len = saved_local_len;

    const end_pc: u32 = @intCast(c.buf.ops.items.len);
    if (end_pc > start_pc) {
        c.buf.inline_sites.items[site].end = end_pc;
    } else {
        // An empty body has no nested sites after it.
        std.debug.assert(site == c.buf.inline_sites.items.len - 1);
        c.buf.inline_sites.items.len = site;
    }

    if (ret_size == 0) {
        try emit.pop_regs(c, temp_start, node);
        return if (cstr.type == .discard) GenValue.discard() else GenValue.initTemp(temp_start);
    }
    switch (cstr.type) {
        .localReg, .tempReg => {
            const dst = cstr.data.slot.dst;
            try emit.pop_regs(c, temp_start, node);
            return if (cstr.type == .localReg) GenValue.initLocal(dst) else GenValue.initTemp(dst);
        },
        .discard => {
            try emit.pop_regs(c, temp_start, node);
            return GenValue.discard();
        },
        else => {
            // The return temp stays reserved for the caller.
            try emit.pop_regs(c, ret_reg + ret_size, node);
            return GenValue.initTemp(ret_reg);
        },
    }
}

fn gen_call_union(c: *Chunk, expr: *ir.CallUnion, cstr: Cstr, node: *ast.Node) !GenValue {
    const ret_t = expr.base.type;
    const inst = try emit.beginCall(c, cstr, ret_t, true, node);

    // Callee.
    const arg_start = c.cur_proc.reg_end;
    var temp = try emit.reserve_reg(c, expr.callee.type);
    _ = try genExpr(c, expr.callee, Cstr.toTemp(temp));

    // Args.
    var exp_arg_reg = arg_start + 1;
    const args = expr.args[0..expr.nargs];
    for (args) |arg| {
        temp = try emit.reserve_reg(c, arg.type);
        if (cy.Trace) {
            if (temp != exp_arg_reg) return error.Unexpected;
            exp_arg_reg += @intCast(arg.type.reg_size());
        }
        _ = try genExpr(c, arg, Cstr.toTemp(temp));
    }

    const pc = c.buf.ops.items.len;
    try c.pushFCode(.call_union, &.{inst.base}, node);
    try emit.push_site_ptr_layout(c, pc);
    try push_cancel_site(c, @intFromPtr(expr), pc);
    try emit.push_chk_err_set_dyn(c, inst, ret_t, node);

    try emit.pop_regs(c, arg_start, node);
    return emit.endCall(c, inst, ret_t, node);
}

fn gen_call_ptr(c: *Chunk, expr: *ir.CallPtr, cstr: Cstr, node: *ast.Node) !GenValue {
    const func_ptr = expr.callee.type.cast(.func_ptr);
    if (func_ptr.sig.extern_) {
        return genCallExternPtr(c, expr, func_ptr, cstr, node);
    }

    const ret_t = expr.base.type;
    const inst = try emit.beginCall(c, cstr, ret_t, true, node);

    // Callee.
    var temp = try emit.reserve_reg(c, expr.callee.type);
    _ = try genExpr(c, expr.callee, Cstr.toTemp(temp));

    // Args.
    const args = expr.args[0..expr.nargs];
    for (args) |arg| {
        temp = try emit.reserve_reg(c, arg.type);
        _ = try genExpr(c, arg, Cstr.toTemp(temp));
    }

    const pc = c.buf.ops.items.len;
    try c.pushFCode(.call_ptr, &.{inst.base}, node);
    try emit.push_site_ptr_layout(c, pc);
    try push_cancel_site(c, @intFromPtr(expr), pc);
    try emit.push_chk_err_set_dyn(c, inst, ret_t, node);

    return emit.endCall(c, inst, ret_t, node);
}

fn genCompare(c: *Chunk, expr: *ir.Compare, cstr: Cstr, node: *ast.Node) !GenValue {
    const dst = try emit.selectReg(c, expr.base.type, cstr, node);
    const left = try genExpr(c, expr.left, Cstr.localOrTemp());
    const right = try genExpr(c, expr.right, Cstr.localOrTemp());
    if (expr.left.type.kind() == .float) {
        if (expr.left.type.id() == bt.F64) {
            const code: cy.OpCode = switch (expr.cond) {
                .lt => .flt,
                .le => .fle,
                .gt => .fgt,
                .ge => .fge,
                else => return error.TODO,
            };
            try c.pushCode(code, &.{ dst.reg, left.reg, right.reg }, node);
        } else {
            const code: cy.OpCode = switch (expr.cond) {
                .lt => .flt32,
                .le => .fle32,
                .gt => .fgt32,
                .ge => .fge32,
                else => return error.TODO,
            };
            try c.pushCode(code, &.{ dst.reg, left.reg, right.reg }, node);
        }
    } else {
        var bits: u32 = undefined;
        if (expr.left.type.kind() == .raw) {
            bits = expr.left.type.cast(.raw).bits;
        } else {
            bits = expr.left.type.cast(.int).bits;
        }
        if (bits < 64) {
            const unsigned = expr.cond.isUnsigned();
            if (unsigned) {
                try emit.push_zext(c, left.reg, left.reg, @intCast(bits), node);
                try emit.push_zext(c, right.reg, right.reg, @intCast(bits), node);
            } else {
                try emit.push_sext(c, left.reg, left.reg, @intCast(bits), node);
                try emit.push_sext(c, right.reg, right.reg, @intCast(bits), node);
            }
        }
        const code: cy.OpCode = switch (expr.cond) {
            .ult => .ult,
            .lt => .lt,
            .ule => .ule,
            .le => .le,
            .ugt => .ugt,
            .gt => .gt,
            .uge => .uge,
            .ge => .ge,
            else => return error.TODO,
        };
        try c.pushCode(code, &.{ dst.reg, left.reg, right.reg }, node);
    }
    try emit.pop_temp_value(c, right, node);
    try emit.pop_temp_value(c, left, node);
    return dst;
}

fn gen_fneg(c: *Chunk, expr: *ir.UnOp2, cstr: Cstr, node: *ast.Node) !GenValue {
    const dst = try emit.selectReg(c, expr.base.type, cstr, node);
    const childv = try genExpr(c, expr.expr, Cstr.localOrTemp());
    if (expr.base.type.id() == bt.F64) {
        try emit.pushInlineUnExpr(c, .fneg, dst.reg, childv.reg, node);
    } else {
        try emit.pushInlineUnExpr(c, .fneg32, dst.reg, childv.reg, node);
    }
    try emit.pop_temp_value(c, childv, node);
    return dst;
}

fn gen_fmod(c: *Chunk, expr: *ir.BinOp2, cstr: Cstr, node: *ast.Node) !GenValue {
    const dst = try emit.selectReg(c, expr.base.type, cstr, node);
    const leftv = try genExpr(c, expr.left, Cstr.localOrTemp());
    const rightv = try genExpr(c, expr.right, Cstr.localOrTemp());
    if (expr.base.type.id() == bt.F64) {
        try emit.pushInlineBinExpr(c, .fmod, dst, leftv.reg, rightv.reg, node);
    } else {
        try emit.pushInlineBinExpr(c, .fmod32, dst, leftv.reg, rightv.reg, node);
    }
    try emit.pop_temp_value(c, rightv, node);
    try emit.pop_temp_value(c, leftv, node);
    return dst;
}

fn gen_fdiv(c: *Chunk, expr: *ir.BinOp2, cstr: Cstr, node: *ast.Node) !GenValue {
    const dst = try emit.selectReg(c, expr.base.type, cstr, node);
    const leftv = try genExpr(c, expr.left, Cstr.localOrTemp());
    const rightv = try genExpr(c, expr.right, Cstr.localOrTemp());
    if (expr.base.type.id() == bt.F64) {
        try emit.pushInlineBinExpr(c, .fdiv, dst, leftv.reg, rightv.reg, node);
    } else {
        try emit.pushInlineBinExpr(c, .fdiv32, dst, leftv.reg, rightv.reg, node);
    }
    try emit.pop_temp_value(c, rightv, node);
    try emit.pop_temp_value(c, leftv, node);
    return dst;
}

fn gen_fmul(c: *Chunk, expr: *ir.BinOp2, cstr: Cstr, node: *ast.Node) !GenValue {
    const dst = try emit.selectReg(c, expr.base.type, cstr, node);
    const leftv = try genExpr(c, expr.left, Cstr.localOrTemp());
    const rightv = try genExpr(c, expr.right, Cstr.localOrTemp());
    if (expr.base.type.id() == bt.F64) {
        try emit.pushInlineBinExpr(c, .fmul, dst, leftv.reg, rightv.reg, node);
    } else {
        try emit.pushInlineBinExpr(c, .fmul32, dst, leftv.reg, rightv.reg, node);
    }
    try emit.pop_temp_value(c, rightv, node);
    try emit.pop_temp_value(c, leftv, node);
    return dst;
}

fn gen_fsub(c: *Chunk, expr: *ir.BinOp2, cstr: Cstr, node: *ast.Node) !GenValue {
    const dst = try emit.selectReg(c, expr.base.type, cstr, node);
    const leftv = try genExpr(c, expr.left, Cstr.localOrTemp());
    const rightv = try genExpr(c, expr.right, Cstr.localOrTemp());
    if (expr.base.type.id() == bt.F64) {
        try emit.pushInlineBinExpr(c, .fsub, dst, leftv.reg, rightv.reg, node);
    } else {
        try emit.pushInlineBinExpr(c, .fsub32, dst, leftv.reg, rightv.reg, node);
    }
    try emit.pop_temp_value(c, rightv, node);
    try emit.pop_temp_value(c, leftv, node);
    return dst;
}

fn gen_fadd(c: *Chunk, expr: *ir.BinOp2, cstr: Cstr, node: *ast.Node) !GenValue {
    const dst = try emit.selectReg(c, expr.base.type, cstr, node);
    const leftv = try genExpr(c, expr.left, Cstr.localOrTemp());
    const rightv = try genExpr(c, expr.right, Cstr.localOrTemp());
    if (expr.base.type.id() == bt.F64) {
        try emit.pushInlineBinExpr(c, .fadd, dst, leftv.reg, rightv.reg, node);
    } else {
        try emit.pushInlineBinExpr(c, .fadd32, dst, leftv.reg, rightv.reg, node);
    }
    try emit.pop_temp_value(c, rightv, node);
    try emit.pop_temp_value(c, leftv, node);
    return dst;
}

/// A signed op that panics on overflow (`add_ovf`, `sub_ovf`, `mul_ovf`), or `op` for a type that wraps.
fn gen_int_ovf(c: *Chunk, expr: *ir.BinOp2, op: cy.OpCode, ovf_op: cy.OpCode, cstr: Cstr, node: *ast.Node) !GenValue {
    const bits = emit.ovfBits(expr.base.type) orelse return genBinOp2(c, expr, op, cstr, node);
    const dst = try emit.selectReg(c, expr.base.type, cstr, node);
    const leftv = try genExpr(c, expr.left, Cstr.localOrTemp());
    const rightv = try genExpr(c, expr.right, Cstr.localOrTemp());
    try c.pushFCode(ovf_op, &.{ dst.reg, leftv.reg, rightv.reg, bits }, node);
    try emit.pop_temp_value(c, rightv, node);
    try emit.pop_temp_value(c, leftv, node);
    return dst;
}

fn gen_neg(c: *Chunk, expr: *ir.UnOp2, cstr: Cstr, node: *ast.Node) !GenValue {
    const bits = emit.ovfBits(expr.base.type) orelse return genUnOp2(c, expr, .neg, cstr, node);
    const dst = try emit.selectReg(c, expr.base.type, cstr, node);
    const childv = try genExpr(c, expr.expr, Cstr.localOrTemp());
    try c.pushFCode(.neg_ovf, &.{ dst.reg, childv.reg, bits }, node);
    try emit.pop_temp_value(c, childv, node);
    return dst;
}

/// Signed division: both operands sign extended like `gen_width_binop`, and the width for the quotient of the
/// smallest value by -1, which does not fit.
fn gen_idiv(c: *Chunk, expr: *ir.BinOp2, cstr: Cstr, node: *ast.Node) !GenValue {
    const bits: u16 = @intCast(expr.left.type.cast(.int).bits);
    const dst = try emit.selectReg(c, expr.base.type, cstr, node);
    const leftv = try genExpr(c, expr.left, Cstr.localOrTemp());
    const rightv = try genExpr(c, expr.right, Cstr.localOrTemp());
    if (bits < 64) {
        try emit.push_sext(c, leftv.reg, leftv.reg, @intCast(bits), node);
        try emit.push_sext(c, rightv.reg, rightv.reg, @intCast(bits), node);
    }
    try c.pushFCode(.idiv, &.{ dst.reg, leftv.reg, rightv.reg, bits }, node);
    try emit.pop_temp_value(c, rightv, node);
    try emit.pop_temp_value(c, leftv, node);
    return dst;
}

/// `a + i * k` with a small constant `k` (pointer indexing) becomes one `add_mul_i16`, `a + k` one `add_i16`.
/// A signed add of the script (`int`, `i32`) panics on overflow: `add_ovf` and `add_i16_ovf`. An address computation
/// (`semaMadd`, the unsigned `.mul` on the right) wraps.
fn gen_add(c: *Chunk, expr: *ir.BinOp2, cstr: Cstr, node: *ast.Node) !GenValue {
    const ovf_bits = emit.ovfBits(expr.base.type);
    if (expr.right.code == .mul or (expr.right.code == .imul and ovf_bits == null)) {
        const mul: *ir.BinOp2 = @ptrCast(@alignCast(expr.right));
        if (mul.right.code == .const64) {
            const k = mul.right.cast(.const64).val;
            if (k > 0 and k <= std.math.maxInt(u16)) {
                const dst = try emit.selectReg(c, expr.base.type, cstr, node);
                const leftv = try genExpr(c, expr.left, Cstr.localOrTemp());
                const idxv = try genExpr(c, mul.left, Cstr.localOrTemp());
                try c.pushCode(.add_mul_i16, &.{ dst.reg, leftv.reg, idxv.reg, @intCast(k) }, node);
                try emit.pop_temp_value(c, idxv, node);
                try emit.pop_temp_value(c, leftv, node);
                return dst;
            }
        }
    } else if (expr.right.code == .const64) {
        const k: i64 = @bitCast(expr.right.cast(.const64).val);
        if (k >= std.math.minInt(i16) and k <= std.math.maxInt(i16)) {
            const dst = try emit.selectReg(c, expr.base.type, cstr, node);
            const leftv = try genExpr(c, expr.left, Cstr.localOrTemp());
            const imm: i16 = @intCast(k);
            if (ovf_bits) |bits| {
                try c.pushFCode(.add_i16_ovf, &.{ dst.reg, leftv.reg, @bitCast(imm), bits }, node);
            } else {
                try c.pushCode(.add_i16, &.{ dst.reg, leftv.reg, @bitCast(imm) }, node);
            }
            try emit.pop_temp_value(c, leftv, node);
            return dst;
        }
    }
    if (ovf_bits != null) return gen_int_ovf(c, expr, .add, .add_ovf, cstr, node);
    return genBinOp2(c, expr, .add, cstr, node);
}

/// `a && k` with a constant `k` becomes one `and_64` with the constant inline (`Array.cap` mask in loops).
fn gen_and(c: *Chunk, expr: *ir.BinOp2, cstr: Cstr, node: *ast.Node) !GenValue {
    if (expr.right.code == .const64) {
        const k = expr.right.cast(.const64).val;
        const dst = try emit.selectReg(c, expr.base.type, cstr, node);
        const leftv = try genExpr(c, expr.left, Cstr.localOrTemp());
        const pc = c.buf.len();
        try c.pushCode(.and_64, &.{ dst.reg, leftv.reg, 0, 0, 0, 0 }, node);
        c.buf.setOpArgU64(pc + 3, k);
        try emit.pop_temp_value(c, leftv, node);
        return dst;
    }
    return genBinOp2(c, expr, .and_, cstr, node);
}

fn genBinOp2(c: *Chunk, expr: *ir.BinOp2, op: cy.OpCode, cstr: Cstr, node: *ast.Node) !GenValue {
    const dst = try emit.selectReg(c, expr.base.type, cstr, node);
    const leftv = try genExpr(c, expr.left, Cstr.localOrTemp());
    const rightv = try genExpr(c, expr.right, Cstr.localOrTemp());
    try emit.pushInlineBinExpr(c, op, dst, leftv.reg, rightv.reg, node);
    try emit.pop_temp_value(c, rightv, node);
    try emit.pop_temp_value(c, leftv, node);
    return dst;
}

/// A binary op whose result depends on the bits above the operand's width: division, remainder, logical shift right,
/// and the amount of a shift left. The upper bits of a narrow int register are undefined (`trunc` and a wrapped
/// `add` leave them as is), so both operands are extended in place first, like `genCompare`.
fn gen_width_binop(c: *Chunk, expr: *ir.BinOp2, op: cy.OpCode, signed: bool, cstr: Cstr, node: *ast.Node) !GenValue {
    const bits: u32 = switch (expr.left.type.kind()) {
        .int => expr.left.type.cast(.int).bits,
        .raw => expr.left.type.cast(.raw).bits,
        else => 64,
    };
    const dst = try emit.selectReg(c, expr.base.type, cstr, node);
    const leftv = try genExpr(c, expr.left, Cstr.localOrTemp());
    const rightv = try genExpr(c, expr.right, Cstr.localOrTemp());
    if (bits < 64) {
        if (signed) {
            try emit.push_sext(c, leftv.reg, leftv.reg, @intCast(bits), node);
            try emit.push_sext(c, rightv.reg, rightv.reg, @intCast(bits), node);
        } else {
            try emit.push_zext(c, leftv.reg, leftv.reg, @intCast(bits), node);
            try emit.push_zext(c, rightv.reg, rightv.reg, @intCast(bits), node);
        }
    }
    try emit.pushInlineBinExpr(c, op, dst, leftv.reg, rightv.reg, node);
    try emit.pop_temp_value(c, rightv, node);
    try emit.pop_temp_value(c, leftv, node);
    return dst;
}

/// Arithmetic shift right. The instruction sign extends from the int's width since the upper bits
/// of a narrow int register are undefined.
fn gen_asr(c: *Chunk, expr: *ir.BinOp2, cstr: Cstr, node: *ast.Node) !GenValue {
    const bits = expr.base.type.cast(.int).bits;
    const dst = try emit.selectReg(c, expr.base.type, cstr, node);
    const leftv = try genExpr(c, expr.left, Cstr.localOrTemp());
    const rightv = try genExpr(c, expr.right, Cstr.localOrTemp());
    try c.pushCode(.asr, &.{ dst.reg, leftv.reg, rightv.reg, @intCast(bits) }, node);
    try emit.pop_temp_value(c, rightv, node);
    try emit.pop_temp_value(c, leftv, node);
    return dst;
}

fn genBinOp(c: *Chunk, expr: *ir.BinOp, cstr: Cstr, node: *ast.Node) !GenValue {
    // Most builtin binOps do not retain.
    const dst = try emit.selectReg(c, expr.base.type, cstr, node);

    const leftv = try genExpr(c, expr.left, Cstr.localOrTemp());
    const rightv = try genExpr(c, expr.right, Cstr.localOrTemp());

    switch (expr.op) {
        .bitwiseXor => {
            if (expr.leftT.id() == bt.I64) {
                try emit.pushInlineBinExpr(c, emit.getIntOpCode(expr.op), dst, leftv.reg, rightv.reg, node);
            } else return error.Unexpected;
        },
        .pow => {
            if (expr.leftT.id() == bt.F64) {
                try emit.pushInlineBinExpr(c, emit.getFloatOpCode(expr.op), dst, leftv.reg, rightv.reg, node);
            } else if (expr.leftT.id() == bt.I64) {
                try emit.pushInlineBinExpr(c, emit.getIntOpCode(expr.op), dst, leftv.reg, rightv.reg, node);
            } else return error.Unexpected;
        },
        .bang_equal,
        .equal_equal => {
            try emit.pushCmp(c, expr.leftT, dst.reg, leftv.reg, rightv.reg, node);           
        },
        else => {
            return c.reportErrorFmt("Unsupported op: {}", &.{v(expr.op)}, node);
        },
    }

    if (expr.op == .bang_equal) {
        try c.pushFCode(.lnot, &.{dst.reg, dst.reg}, node);
    }

    try emit.pop_temp_value(c, rightv, node);
    try emit.pop_temp_value(c, leftv, node);

    return dst;
}

fn gen_trait(c: *Chunk, expr: *ir.Trait, cstr: Cstr, node: *ast.Node) !GenValue {
    const dst = try emit.selectReg(c, expr.base.type, cstr, node);
    const ref = try genExpr(c, expr.ref, Cstr.localOrTemp());

    const key = VtableKey{ .type = expr.impl_t.id(), .trait = expr.generic_t.base.id() };
    const vtable_idx = c.compiler.gen_vtables.get(key).?;

    try c.pushFCode(.trait, &.{ dst.reg, ref.reg, @intCast(expr.trait_t.id()), @intCast(vtable_idx) }, node);

    try emit.pop_temp_value(c, ref, node);
    return dst;
}

fn gen_captured(c: *Chunk, expr: *ir.Captured, cstr: Cstr, node: *ast.Node) !GenValue {
    const dst = try emit.selectReg(c, expr.base.type, cstr, node);

    try c.pushCode(.captured, &.{ dst.reg, c.cur_proc.closure_local, expr.idx }, node);
    return dst;
}

fn gen_local(c: *Chunk, expr: *ir.Local, cstr: Cstr, node: *ast.Node) !GenValue {
    const slot = emit.local_slot(c, expr.id);
    if (slot.kind == .addr_of) {
        // The pointer param used as a value: the address of the caller local it is bound to.
        const dst = try emit.selectReg(c, expr.base.type, cstr, node);
        if (dst.type != .discard) {
            try emit.push_addr(c, dst.reg, slot.reg, node);
        }
        return dst;
    }
    const reg = slot.reg;
    if (cstr.type == .simple) {
        return GenValue.initLocal(reg);
    } else {
        const dst = try emit.selectReg(c, expr.base.type, cstr, node);
        try emit.push_mov(c, dst.reg, reg, @intCast(expr.base.type.reg_size()), node);
        return dst;
    }
}

fn gen_funcptr(c: *Chunk, expr: *ir.FuncPtr, cstr: Cstr, node: *ast.Node) !GenValue {
    const dst = try emit.selectReg(c, expr.base.type, cstr, node);
    try emit.gen_funcptr2(c, dst.reg, expr.func, node);
    return dst;
}

fn genFuncUnion(c: *Chunk, expr: *ir.Func, cstr: Cstr, node: *ast.Node) !GenValue {
    const dst = try emit.selectReg(c, expr.base.type, cstr, node);
    const childv = try genExpr(c, expr.expr, Cstr.localOrTemp());

    try c.pushFCode(.fn_union, &.{ dst.reg, childv.reg, @intCast(expr.base.type.id()) }, node);
    try emit.pop_temp_value(c, childv, node);
    return dst;
}

const NullSlot = cy.NullU8;

fn gen_global(c: *Chunk, expr: *ir.Global, cstr: Cstr, node: *ast.Node) !GenValue {
    // const varId = c.compiler.genSymMap.get(expr.sym).?.varSym.id;

    const dst = try emit.selectReg(c, expr.base.type, cstr, node);

    const ptr = try emit.reserve_reg(c, c.sema.ptr_void_t);
    _ = try gen_addr_global(c, expr.sym, Cstr.toTemp(ptr), node);

    try emit.push_load(c, dst.reg, ptr, 0, expr.base.type, node);
    try emit.pop_regs(c, ptr, node);

    // if (expr.sym.type == .extern_var) {
    //     try emit.push_load_64(c, dst.reg, 0, dst.reg, node);
    // }
    return dst;
}

fn gen_set_global(c: *Chunk, stmt: *ir.SetGlobal, node: *ast.Node) !void {
    const ptr = try emit.reserve_reg(c, c.sema.ptr_void_t);
    _ = try gen_addr_global(c, stmt.sym, Cstr.toTemp(ptr), node);

    const expr = try genExpr(c, stmt.expr, Cstr.localOrTemp());
    try emit.push_store(c, ptr, 0, expr.reg, stmt.expr.type, node);
    try emit.pop_regs(c, ptr, node);
}

fn gen_discard(c: *Chunk, stmt: *ir.Discard, node: *ast.Node) !void {
    _ = node;
    const cstr = Cstr.discard();
    _ = try genExpr(c, stmt.expr, cstr);
}

fn gen_declare_local(c: *Chunk, stmt: *ir.DeclareLocal, node: *ast.Node) !void {
    // _ = node;
    const reg = try emit.reserve_local(c, stmt.id, stmt.decl_t, node);
    log.tracev("declare local {} -> %{}, type: {s}", .{stmt.id, reg, stmt.decl_t.name()});

    if (stmt.init) |init| {
        _ = try genExpr(c, init, Cstr.toFreshLocal(reg));
    }
}

fn gen_set_captured(c: *Chunk, stmt: *ir.SetGeneric, node: *ast.Node) !void {
    _ = node;
    const capData = stmt.left.cast(.captured);

    // RHS.
    // const dstRetained = c.sema.isBoxedType(data.leftT.id);
    _ = try genExpr(c, stmt.right, Cstr.toCaptured(capData.idx, stmt.right.type.is_stack_ptr()));
}

fn gen_set_ret(c: *Chunk, stmt: *ir.SetReturn, node: *ast.Node) !void {
    _ = node;
    const dst = if (c.inline_ctx) |ctx| inline_ret_cstr(ctx) else Cstr.toLocal(0);
    _ = try genExpr(c, stmt.right, dst);
}

/// Destination of an inlined body's return value.
fn inline_ret_cstr(ctx: *InlineCtx) Cstr {
    return if (ctx.ret_is_temp) Cstr.toTemp(ctx.ret_reg) else Cstr.toLocal(ctx.ret_reg);
}

fn gen_set_local(c: *Chunk, stmt: *ir.SetLocal, node: *ast.Node) !void {
    _ = node;
    const reg = emit.toLocalReg(c, stmt.id);
    _ = try genExpr(c, stmt.right, Cstr.toLocal(reg));
}

fn gen_ret(c: *Chunk, stmt: *ir.Return, node: *ast.Node) !void {
    if (c.cancel_replay) {
        // The end of a cancel pad. The pad of an inlined call's site goes on with the pad of the call.
        if (c.cancel_replay_last) {
            try emit.push_ret(c, c.cur_proc.ret_size, node);
        }
        return;
    }
    if (c.inline_ctx) |ctx| {
        try inline_ret_jump(c, ctx, &stmt.base, node);
        return;
    }
    if (c.cur_proc.type == .main) {
        try c.pushCode(.end, &.{}, node);
    } else {
        try emit.push_ret(c, c.cur_proc.ret_size, node);
    }
}

fn gen_ret_gen(c: *Chunk, stmt: *ir.ReturnGen, node: *ast.Node) !void {
    const pc = c.buf.ops.items.len;

    var reg_size = stmt.gen_t.reg_size();
    if (stmt.next_t.reg_size() > reg_size) {
        reg_size = stmt.next_t.reg_size();
    }

    // `gen_t` is the returned `^Generator`. The heap object is the boxed `Generator`, so its type id is the
    // child's like any other box. The panic sweep and `@getDeinitObject` read the size and dtor from it.
    const box_t = stmt.gen_t.cast(.pointer).child_t;
    // The frame end (`reg_end`) is a placeholder. `genFuncBlock` patches it with the final frame size.
    std.debug.assert(c.cur_proc.ret_gen_pc == null);
    c.cur_proc.ret_gen_pc = pc;
    try c.pushFCode(.ret_gen, &.{ @intCast(box_t.id()), @intCast(reg_size), c.cur_proc.reg_end, 0 }, node);
    try genStmts(c, stmt.deinit_head);
    c.buf.ops.items[pc + 4].val = @intCast(c.buf.ops.items.len - pc);
}

// In the case of generators, calls reserve the union return which can be bigger than the actual `ret_t`.
fn gen_loop_block(c: *cy.Chunk, stmt: *ir.LoopBlock, node: *ast.Node) !void {
    const top_pc = c.buf.ops.items.len;
    const jump_start: u32 = @intCast(c.blockJumpStack.items.len);

    try emit.pushBlock(c, node);
    {
        c.cur_proc.loop_depth += 1;
        defer c.cur_proc.loop_depth -= 1;
        try genStmts(c, stmt.body_head);
        c.blockJumpStack.items.len = try c.patchForBlockJumps(jump_start, c.cur_proc.block_depth-1, c.buf.ops.items.len, top_pc, node);
    } 
    try emit.popLoopBlock(c);
}

fn gen_for_range_stmt(c: *Chunk, stmt: *ir.ForRangeStmt, node: *ast.Node) !void {
    // Reserve vars until end of block, hidden from user.
    const counter = try emit.reserve_reg(c, c.sema.i64_t);
    const cond = try emit.reserve_reg(c, c.sema.bool_t);
    const rangeEnd = try emit.reserve_reg(c, c.sema.i64_t);
    // `for (a..b).step_by(k)`: the step and the distance left to the end.
    var step_reg: Reg = undefined;
    var rest_reg: Reg = undefined;
    if (stmt.step != null) {
        step_reg = try emit.reserve_reg(c, c.sema.i64_t);
        rest_reg = try emit.reserve_reg(c, c.sema.i64_t);
    }

    // Range start.
    const startv = try genExpr(c, stmt.start, Cstr.localOrTemp());

    // Range end.
    const endv = try genExpr(c, stmt.end, Cstr.toTemp(rangeEnd));
    _ = endv;

    if (stmt.step) |step| {
        _ = try genExpr(c, step, Cstr.toTemp(step_reg));
    }

    // Initialize counter.
    try emit.push_mov(c, counter, startv.reg, 1, node);

    // Begin sub-block.
    try emit.pushBlock(c, node);

    const iter_pc = c.buf.ops.items.len;

    // Perform comparison.
    if (stmt.increment) {
        if (stmt.end_inclusive) {
            try emit.pushInlineBinExpr(c, .le, GenValue.initTemp(cond), counter, rangeEnd, node);
        } else {
            try emit.pushInlineBinExpr(c, .lt, GenValue.initTemp(cond), counter, rangeEnd, node);
        }
    } else {
        if (stmt.end_inclusive) {
            try emit.pushInlineBinExpr(c, .ge, GenValue.initTemp(cond), counter, rangeEnd, node);
        } else {
            try emit.pushInlineBinExpr(c, .gt, GenValue.initTemp(cond), counter, rangeEnd, node);
        }
    }

    // Jump to end if cond is false.
    const exit_jump = try c.pushEmptyJumpNotCond(cond, node);
    // A step that fits keeps the counter in the range, so the stepped loop jumps back past the comparison.
    const body_pc = c.buf.ops.items.len;

    // Copy counter.
    // TODO: Shouldn't be necessary since the counter will be read-only.
    var eachLocal: Reg = undefined;
    if (stmt.has_each_local) {
        try genStmts(c, stmt.declHead);
        eachLocal = emit.toLocalReg(c, stmt.eachLocal);
        try emit.push_mov(c, eachLocal, counter, 1, node);
    }

    const jumpStackSave = c.blockJumpStack.items.len;

    c.cur_proc.loop_depth += 1;
    try genStmts(c, stmt.bodyHead);
    c.cur_proc.loop_depth -= 1;

    const block_offset = c.cur_proc.block_depth - 1;
    try emit.popLoopBlock(c);

    const cont_pc = c.buf.ops.items.len;

    // Update counter.
    var step_exit: ?u32 = null;
    if (stmt.step != null) {
        // The counter is inside the range here, so the distance to the end does not overflow as unsigned. Stopping
        // when the step does not fit in it never moves the counter past `int.max` or `int.min`.
        if (stmt.increment) {
            try emit.pushInlineBinExpr(c, .sub, GenValue.initTemp(rest_reg), rangeEnd, counter, node);
        } else {
            try emit.pushInlineBinExpr(c, .sub, GenValue.initTemp(rest_reg), counter, rangeEnd, node);
        }
        const fits: cy.OpCode = if (stmt.end_inclusive) .ule else .ult;
        try emit.pushInlineBinExpr(c, fits, GenValue.initTemp(cond), step_reg, rest_reg, node);
        step_exit = try c.pushEmptyJumpNotCond(cond, node);
        const move: cy.OpCode = if (stmt.increment) .add else .sub;
        try emit.pushInlineBinExpr(c, move, GenValue.initTemp(counter), counter, step_reg, node);
        try c.pushJumpBackTo(body_pc, node);
    } else {
        var inc: u16 = undefined;
        if (stmt.increment) {
            inc = 1;
        } else {
            inc = @bitCast(@as(i16, -1));
        }
        try c.pushCode(.add_i16, &.{ counter, counter, inc}, node);
        try c.pushJumpBackTo(iter_pc, node);
    }

    try c.patchJumpNotCondToCurPc(exit_jump, node);
    if (step_exit) |jump| try c.patchJumpNotCondToCurPc(jump, node);

    c.blockJumpStack.items.len = try c.patchForBlockJumps(jumpStackSave, block_offset, c.buf.ops.items.len, cont_pc, node);

    try emit.pop_regs(c, counter, node);
}

fn gen_if_block(c: *cy.Chunk, stmt: *ir.IfBlock, node: *ast.Node) !void {
    const cond_n = stmt.cond_expr.node;
    var condv: GenValue = undefined;
    const jump_miss = try push_cond_miss_jump(c, stmt.cond_expr, &condv, node);

    try emit.pushBlock(c, node);
    try genStmts(c, stmt.body_head);
    try emit.popBlock(c);

    try c.patchJumpNotCondToCurPc(jump_miss, node);

    try emit.pop_temp_value(c, condv, cond_n);
}

/// Jumps past a block when `cond` is false. `!x` (what `while opt |v|`, `for` iteration and `and`
/// lower to) tests `x` with `jump_t` instead of negating it first.
fn push_cond_miss_jump(c: *cy.Chunk, cond: *ir.Expr, condv: *GenValue, node: *ast.Node) !u32 {
    if (cond.code == .unary_op) {
        const un = cond.cast(.unary_op);
        if (un.op == .lnot) {
            condv.* = try genExpr(c, un.expr, Cstr.localOrTemp());
            return c.pushEmptyJumpCond(condv.reg, node);
        }
    }
    condv.* = try genExpr(c, cond, Cstr.localOrTemp());
    return c.pushEmptyJumpNotCond(condv.reg, node);
}

fn gen_switch_stmt(c: *Chunk, stmt: *ir.SwitchStmt, node: *ast.Node) !void {
    const childBreakJumpsStart: u32 = @intCast(c.blockJumpStack.items.len);
    _ = childBreakJumpsStart;

    const cases = stmt.cases[0..stmt.numCases];

    const caseBodyEndJumpsStart = c.listDataStack.items.len;

    var condMatchJumpsStart = c.listDataStack.items.len;

    var prevCaseMissJump: u32 = cy.NullId;
    for (cases) |case| {
        const case_n = case.node;
        const case_data = case.cast(.switch_case);
        const isElse = case_data.numConds == 0;

        // Jump here from prev case miss.
        if (prevCaseMissJump != cy.NullId) {
            try c.patchJumpToCurPc(prevCaseMissJump, node);
        }

        if (!isElse) {
            // const condMatchJumpsStart = c.listDataStack.items.len;
            const conds = case_data.conds[0..case_data.numConds];
            for (conds) |cond_loc| {
                const cond = cond_loc.cast(.case_cond);
                const cond_n = cond_loc.node;

                try genStmts(c, cond.body_head);
                const condv = try genExpr(c, cond.expr, Cstr.localOrTemp());

                const miss_jump = try c.pushEmptyJumpNotCond(condv.reg, cond_n);
                const match_jump = try c.pushEmptyJump(cond_n);
                try c.listDataStack.append(c.alloc, .{ .pc = match_jump });
                try c.patchJumpNotCondToCurPc(miss_jump, cond_n);
                // Miss continues to next cond.

                try emit.pop_temp_value(c, condv, cond_n);
            }

            // No cond matches. Jump to next case.
            prevCaseMissJump = try c.pushEmptyJump(case_n);

            if (!case_data.fallthrough) {
                // Jump here from all matching conds.
                for (c.listDataStack.items[condMatchJumpsStart..]) |pc| {
                    try c.patchJumpToCurPc(pc.pc, case_n);
                }
                c.listDataStack.items.len = condMatchJumpsStart;
            } else {
                continue;
            }
        } else {
            prevCaseMissJump = cy.NullId;
        }

        try emit.pushBlock(c, case_n);
        try genStmts(c, case_data.body_head);
        try emit.popBlock(c);

        const caseBodyEndJump = try c.pushEmptyJump(node);
        try c.listDataStack.append(c.alloc, .{ .jumpToEndPc = caseBodyEndJump });

        condMatchJumpsStart = c.listDataStack.items.len;
    }

    // Jump here from prev case miss.
    if (prevCaseMissJump != cy.NullId) {
        try c.patchJumpToCurPc(prevCaseMissJump, node);
    }

    // Jump here from case body ends.
    for (c.listDataStack.items[caseBodyEndJumpsStart..]) |pc| {
        try c.patchJumpToCurPc(pc.jumpToEndPc, node);
    }
    c.listDataStack.items.len = caseBodyEndJumpsStart;
}

pub fn pushFuncBlock(c: *Chunk, data: *ir.FuncBlock, params: []align(1) const ir.FuncParam, node: *ast.Node) !void {
    log.tracev("push func block: params={}, method={}, {}", .{data.func.sig.params_len, data.func.isMethod(), node});
    try emit.pushFuncBlockCommon(c, params, data.func, node);
}

fn gen_lambda(c: *Chunk, expr: *ir.Lambda, cstr: Cstr, node: *ast.Node) !GenValue {
    const func = expr.func;

    const dst = try emit.selectReg(c, expr.base.type, cstr, node);

    const rt_id = try emit.ensureFunc(c.compiler, func);
    _ = rt_id;
    if (expr.numCaptures == 0) {
        try emit.gen_funcptr2(c, dst.reg, func, node);
    } else {
        const captures = expr.captures[0..expr.numCaptures];
        // The new `^T` copies, in temps that the closure takes over.
        const temp_start = c.cur_proc.reg_end;
        var copy_regs: [256]Reg = undefined;
        for (captures, 0..) |_, i| {
            if (expr.copies[i]) |copy| {
                const val = try genExpr(c, copy, Cstr.localOrTemp());
                if (val.reg >= cy.heap.owned_capture_bit) return error.TooManyRegisters;
                copy_regs[i] = val.reg;
            }
        }
        const start = c.buf.ops.items.len;
        const len_data: u16 = @as(u16, @intCast(captures.len)) | (@as(u16, @intFromBool(expr.pinned_closure)) << 15);
        // Allocates, so it can panic with `OutOfMemory`: the trace needs its debug sym.
        try c.pushFCodeExt(.closure, &.{
            dst.reg, @intCast(expr.base.type.id()), 0, 0, 0, len_data, 
        }, captures.len, node);
        try c.relocations.append(c.alloc, .{.kind = .func, .pc = start + 3, .data = .{.func = func}});
        for (captures, 0..) |irVar, i| {
            const reg = if (expr.copies[i] != null) copy_regs[i] | cy.heap.owned_capture_bit else emit.toLocalReg(c, irVar);
            c.buf.ops.items[start + 7 + i].val = reg;
        }
        if (c.cur_proc.reg_end > temp_start) {
            try emit.pop_regs(c, temp_start, node);
        }
    }
    return dst;
}

fn gen_pop_locals(c: *Chunk, stmt: *ir.PopLocals, node: *ast.Node) !void {
    _ = node;
    const local_end = c.inline_local_base + stmt.local_end;
    const reg_start = emit.toLocalReg(c, @intCast(stmt.local_end));
    c.bc_local_map.items.len = local_end;

    var num_ptr_locals: usize = 0;
    for (c.buf.ptr_layout_builder.items[reg_start..c.cur_proc.reg_end]) |slot| {
        if (slot.any()) num_ptr_locals += 1;
    }
    if (num_ptr_locals > 0) {
        c.cur_proc.num_ptr_locals -= num_ptr_locals;
    }
    c.cur_proc.reg_end = reg_start;
}

fn gen_block(c: *Chunk, stmt: *ir.Block, node: *ast.Node) !void {
    try emit.pushBlock(c, node);
    const jump_stack_start = c.blockJumpStack.items.len;
    try genStmts(c, stmt.bodyHead);
    c.blockJumpStack.items.len = try c.patchBreaks(jump_stack_start, c.cur_proc.block_depth - 1, c.buf.ops.items.len, node);
    try emit.popBlock(c);
}

fn pushRelease(c: *Chunk, slot_id: Reg, optional: bool, deinit_obj: *cy.Func, key: ?usize, node: *ast.Node) !void {
    const pc = c.buf.ops.items.len;
    if (optional) {
        try c.pushCode(.release_opt, &.{slot_id, 0}, node);
    } else {
        try c.pushCode(.release, &.{slot_id, 0}, node);
    }

    // const name = try c.sema.allocTypeName(val_t);
    // defer c.alloc.free(name);
    // try genNopLabel2(c, name, node);

    const ret = c.cur_proc.reg_end;
    try emit.push_mov(c, ret + 4, slot_id, 1, node);
    // const func = try emit.ensureFunc(c.compiler, deinit_obj);
    const call_pc = c.buf.ops.items.len;
    try emit.pushCall(c, @intCast(ret), deinit_obj, node);
    if (key) |key_| {
        // The destructor runs under this frame (a `@deinit` can suspend a fiber).
        try emit.push_site_ptr_layout(c, call_pc);
        try push_cancel_site(c, key_, call_pc);
    }

    // Patch jump.
    c.buf.ops.items[pc + 2].val = @intCast(c.buf.ops.items.len - pc);
}

fn gen_const64(c: *Chunk, expr: *ir.Const64, cstr: Cstr, node: *ast.Node) !GenValue {
    const dst = try emit.selectReg(c, expr.base.type, cstr, node);
    switch (expr.base.type.id()) {
        bt.I64 => {
            try emit.genConstInt(c, @bitCast(expr.val), dst, node);
        },
        else => {
            try emit.genConst64_(c, expr.val, dst.reg, node);
        },
    }
    return dst;
}

/// Records a site with a cancel pad (`sema_call.semaCancelPad`): a call, a `suspend` or an `await`. `key` is the
/// address of the IR node and `pc` is what a frame at this site is found with: the pc of a call inst for a
/// frame under a callee frame, and the pc that `Fiber.pc` holds for the frame that suspended the fiber.
/// A site inside inlined code runs the pads of the inlined calls around it as well: the frame is the caller's.
/// The pad of the IR node at `key`. The node belongs to the chunk that is generated, or to the chunk of a
/// function that is inlined here (a `core` method in a user function): the pad is kept by the chunk that
/// analyzed the node.
fn find_cancel_pad(c: *cy.Chunk, key: usize) ?cy.sema_call.CancelPad {
    if (c.cancel_pads.get(key)) |pad| return pad;
    if (c.inline_ctx == null) return null;
    for (c.compiler.chunks.items) |chunk| {
        if (chunk == c) continue;
        if (chunk.cancel_pads.get(key)) |pad| return pad;
    }
    return null;
}

fn push_cancel_site(c: *cy.Chunk, key: usize, pc: usize) !void {
    if (c.cancel_replay) {
        try c.cancel_replay_keeps.append(c.alloc, @intCast(pc));
        return;
    }
    if (c.cur_proc.type == .main) return;
    var site = CancelSite{
        .pc = @intCast(pc),
        .reg_end = c.cur_proc.reg_end,
        .local_map = &.{},
        .parts = undefined,
        .num_parts = 0,
    };
    // The site's own pad, then the pad of each inlined call that it is inside of.
    var num_frames: usize = 1;
    var num_keep: usize = 0;
    switch (find_cancel_pad(c, key) orelse return) {
        .keep => num_keep += 1,
        .pad => |head| {
            site.parts[site.num_parts] = .{ .head = head, .local_base = c.inline_local_base };
            site.num_parts += 1;
        },
    }
    var opt_ctx = c.inline_ctx;
    while (opt_ctx) |ctx| : (opt_ctx = ctx.parent) {
        num_frames += 1;
        // The inlined call has no pad when its own proc needs none. Then this site has none either.
        switch (find_cancel_pad(c, ctx.call_key) orelse return) {
            .keep => num_keep += 1,
            .pad => |head| {
                site.parts[site.num_parts] = .{ .head = head, .local_base = ctx.outer_local_base };
                site.num_parts += 1;
            },
        }
    }
    if (num_keep > 0) {
        // A frame that keeps running continues after the call. Inside an inlined body that is only right when
        // the whole frame is a destruction routine. `inline_cost_fits` keeps the other cases from happening
        // where a fiber can stop; a site that is left over gets no entry, and a cancel there returns false.
        if (num_keep != num_frames) return;
        site.keep = true;
    }
    site.local_map = try c.alloc.dupe(LocalSlot, c.bc_local_map.items);
    errdefer c.alloc.free(site.local_map);
    site.ptr_layout = try c.alloc.dupe(cy.bytecode.PtrSlot, c.buf.ptr_layout_builder.items);
    errdefer c.alloc.free(site.ptr_layout);
    site.num_ptr_locals = c.cur_proc.num_ptr_locals;
    try c.cancel_sites.append(c.alloc, site);
}

fn cancel_sites_share_pad(a: *const CancelSite, b: *const CancelSite) bool {
    if (a.num_parts != b.num_parts or a.reg_end != b.reg_end) return false;
    for (a.parts[0..a.num_parts], b.parts[0..b.num_parts]) |pa, pb| {
        if (pa.head != pb.head or pa.local_base != pb.local_base) return false;
    }
    if (!std.mem.eql(u8, std.mem.sliceAsBytes(a.local_map), std.mem.sliceAsBytes(b.local_map))) return false;
    // The pad's start has one pointer layout (`gen_cancel_pads`).
    return cy.bytecode.PtrLayoutContext.eql(.{}, a.ptr_layout, b.ptr_layout);
}

/// Emits the cancel pads of the function that was generated, after its body, and adds its sites to
/// `ByteCodeBuffer.cancel_table`. A pad is generated with the locals and the register end of its site.
fn gen_cancel_pads(c: *cy.Chunk) !void {
    defer {
        for (c.cancel_sites.items) |site| {
            c.alloc.free(site.local_map);
            c.alloc.free(site.ptr_layout);
        }
        c.cancel_sites.clearRetainingCapacity();
        c.cancel_replay_keeps.clearRetainingCapacity();
    }
    if (c.cancel_sites.items.len == 0) return;

    const saved_map = try c.alloc.dupe(LocalSlot, c.bc_local_map.items);
    defer c.alloc.free(saved_map);
    const saved_reg_end = c.cur_proc.reg_end;
    const saved_local_base = c.inline_local_base;
    const saved_num_ptr_locals = c.cur_proc.num_ptr_locals;
    const saved_layout = try c.alloc.dupe(cy.bytecode.PtrSlot, c.buf.ptr_layout_builder.items);
    defer c.alloc.free(saved_layout);
    // Reserved first: the deferred restore can not fail.
    try c.buf.ptr_layout_builder.ensureTotalCapacity(c.alloc, saved_layout.len);
    defer {
        c.buf.ptr_layout_builder.items.len = 0;
        c.buf.ptr_layout_builder.appendSliceAssumeCapacity(saved_layout);
        c.bc_local_map.items.len = 0;
        c.bc_local_map.appendSliceAssumeCapacity(saved_map);
        c.cur_proc.reg_end = saved_reg_end;
        c.inline_local_base = saved_local_base;
        c.cur_proc.num_ptr_locals = saved_num_ptr_locals;
        c.cancel_replay = false;
        c.cold_depth -= 1;
    }
    // The destructor calls of a pad stay calls.
    c.cold_depth += 1;
    c.cancel_replay = true;

    var prev: ?*const CancelSite = null;
    var prev_pad: u32 = 0;
    for (c.cancel_sites.items) |*site| {
        if (site.keep) {
            try c.buf.cancel_table.append(c.alloc, .{ .pc = site.pc, .pad = cy.bytecode.PcCancelPad.keep });
            continue;
        }
        var pad_pc = prev_pad;
        const shared = if (prev) |p| cancel_sites_share_pad(p, site) else false;
        if (!shared) {
            pad_pc = @intCast(c.buf.ops.items.len);
            c.bc_local_map.items.len = 0;
            try c.bc_local_map.appendSlice(c.alloc, site.local_map);
            c.cur_proc.reg_end = site.reg_end;
            // The pointer layout of the site: the builder holds what the end of the body left (a register that
            // a later local reused), and the calls of the pad record it.
            c.buf.ptr_layout_builder.items.len = 0;
            try c.buf.ptr_layout_builder.appendSlice(c.alloc, site.ptr_layout);
            c.cur_proc.num_ptr_locals = site.num_ptr_locals;
            // A frame that a cancel sent here is found with the start of the pad, as its return address or as
            // `Fiber.pc` (`Thread.unwindFiber`). It waits there while the pads of the frames above it run.
            try emit.push_site_ptr_layout(c, pad_pc);
            for (site.parts[0..site.num_parts], 0..) |part, i| {
                c.inline_local_base = part.local_base;
                c.cancel_replay_last = i + 1 == site.num_parts;
                try genStmts(c, part.head);
            }
        }
        try c.buf.cancel_table.append(c.alloc, .{ .pc = site.pc, .pad = pad_pc });
        prev = site;
        prev_pad = pad_pc;
    }
    // The pads come after the body, so their call sites come after the body's sites in the sorted table.
    for (c.cancel_replay_keeps.items) |pc| {
        try c.buf.cancel_table.append(c.alloc, .{ .pc = pc, .pad = cy.bytecode.PcCancelPad.keep });
    }
}
