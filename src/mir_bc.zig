//! MIR → bytecode. Every function and main block is lowered to a MIR body (`mir_lower.zig`) and generated from it
//! through the emitter (`bc_emit.zig`). See `docs/specs/2026-12-14-mid-ir-plan.md`.
//!
//! - Registers. The return value and the parameters are where the call convention puts them (`emit.beginFunc`).
//!   Every other local gets registers after the parameters. The may-live sets of a forward data flow over
//!   `storage_live` and `storage_dead` give each local a range of the layout from the first point where it may be
//!   live to the last, and a linear scan gives it the lowest registers that no overlapping range holds.
//! - Above the locals: constants that an instruction needs in a register, and the frame of a call (its return
//!   value, the call info with the callee slot, and the arguments; `FrameShape`).
//! - Blocks are laid out by `mir.layout`. A `goto` to the next block is no jump. A jump forward is patched when its
//!   target is placed, a jump back is a backward `jump` (a checkpoint, `Chunk.pushJumpBackTo`).

const std = @import("std");
const cy = @import("cyber.zig");
const ir = cy.ir;
const ast = cy.ast;
const mir = cy.mir;
const bt = cy.types.BuiltinTypes;
const emit = @import("bc_emit.zig");
const mir_lower = @import("mir_lower.zig");
const mir_coalesce = @import("mir_coalesce.zig");
const mir_opt = @import("mir_opt.zig");
const mir_flow = @import("mir_flow.zig");
const mir_load = @import("mir_load.zig");
const mir_prop = @import("mir_prop.zig");
const mir_pair = @import("mir_pair.zig");
const mir_elem = @import("mir_elem.zig");
const inline_policy = @import("inline_policy.zig");
const log = cy.log.scoped(.mir_bc);

const Chunk = cy.chunk.Chunk;
const Reg = emit.Reg;
const LocalId = mir.LocalId;
const BlockId = mir.BlockId;

/// Generates a function block through the MIR.
pub fn genFuncBlock(c: *Chunk, stmt: *ir.FuncBlock, node: *ast.Node) !void {
    const cache = &c.compiler.mir_cache;
    if (cache.body == null) cache.body = mir.Body.init(c.alloc, .func, stmt.func, stmt.base.node);
    const body = &cache.body.?;
    try mir_lower.lowerFuncBlock(c, stmt, body, &cache.lower);
    try optimize(c.alloc, body, cache);

    if (cy.Trace) {
        try verifyBody(c, body, stmt.func.name());
        dumpBody(c, body, stmt.func.name());
    }

    const func = stmt.func;
    const snap = Snapshot.take(c);
    var too_large: ?*ast.Node = null;
    for (policies) |policy| {
        const start = try emit.beginFunc(c, func, stmt.params[0..func.sig.params_len], node);
        var gen = Gen.init(c, body, cache, policy);
        defer gen.deinit();
        gen.genBody() catch |err| {
            if (err != error.FrameTooLarge) return err;
            too_large = gen.too_large orelse too_large;
            snap.restore(c);
            continue;
        };
        // The layout of the parameters, as `beginFunc` left it.
        c.cur_proc.num_ptr_locals = gen.param_ptrs;
        try emit.endFunc(c, func, start);
        return;
    }
    return reportFrameTooLarge(c, node, too_large);
}

/// Runs the passes on a lowered body. The successors of the blocks are set after it.
fn optimize(alloc: std.mem.Allocator, body: *mir.Body, cache: *Cache) !void {
    try body.buildSuccs();
    try mir_opt.forwardAddrs(alloc, body, &cache.opt);
    try mir_opt.dropIdleMarks(alloc, body, &cache.opt);
    try mir_prop.scalarize(alloc, body, &cache.prop);
    if (try mir_flow.simplify(alloc, body, cache.prop.addressed.items, &cache.flow)) try body.buildSuccs();
    var decided = try mir_prop.propagate(alloc, body, &cache.prop);
    if (try mir_load.reuseLoads(alloc, body, cache.prop.addressed.items, &cache.load)) {
        // The new locals hold no address, and no address of them is taken.
        try cache.prop.addressed.appendNTimes(alloc, false, body.locals.items.len - cache.prop.addressed.items.len);
        // What was read twice is now one local, so more tests are known.
        if (try mir_prop.propagate(alloc, body, &cache.prop)) decided = true;
    }
    if (decided) {
        // A test that the facts decide.
        if (try mir_flow.simplify(alloc, body, cache.prop.addressed.items, &cache.flow)) try body.buildSuccs();
    }
    try mir_pair.elideStrCopies(alloc, body, &cache.pair);
    try mir_prop.removeDead(alloc, body, &cache.prop);
    // After `removeDead`, which leaves one write of a capture's copies: a move of a local that holds no value becomes
    // `undef`.
    if (try mir_elem.elideElemRetains(alloc, body, &cache.elem)) {
        // A drop that became a `goto` can leave its cancel pad with no way to it.
        try mir_flow.sweep(alloc, body, &cache.flow);
        try body.buildSuccs();
        if (try mir_flow.simplify(alloc, body, cache.prop.addressed.items, &cache.flow)) try body.buildSuccs();
        // The local that held the object for the `retain`.
        try mir_prop.removeDead(alloc, body, &cache.prop);
    }
    try mir_flow.exitsLast(alloc, body, &cache.flow);
}

/// Reports that no policy fits the function's frame in `emit.max_frame_regs` registers. The error is at the local or
/// the instruction whose registers went past the limit, as in `emit.reserve_reg_at`.
fn reportFrameTooLarge(c: *Chunk, func_node: *ast.Node, node: ?*ast.Node) anyerror {
    // A local of an inlined callee belongs to another source, so its error is at the function. A template instance
    // is generated in another chunk than its source, so the function's own source is the one compared.
    const at = if (node) |n| (if (n.src() == func_node.src()) n else func_node) else func_node;
    return c.reportErrorFmt(emit.frame_too_large_msg, &.{}, at);
}

/// How the registers are given. The policies are tried in order until the frame fits (`Gen.frameTooLarge`). Each one
/// fits some frames that the others do not. The first is the best on the examples (fewest instructions).
const Policy = struct {
    /// Whether a call gives up its slots for a local that starts after the call's leads and lives across the call,
    /// when the analysis does not cover the local because its address is taken (`Gen.needsAtCall`). This keeps the
    /// call's frame above that local, but every such call then moves its values, which can make other frames larger.
    uncovered_needed: bool = false,
    /// Whether a lead also keeps off the slots reserved for another call (`PendingSlot`). That call keeps its
    /// slots, but the lead's own call moves its values, and the frame can grow.
    pending_wants: bool = false,
};

const policies = [_]Policy{
    .{ .pending_wants = true },
    .{},
    .{ .uncovered_needed = true },
    .{ .uncovered_needed = true, .pending_wants = true },
};

/// Generates the main block of a chunk through the MIR. Its locals are in the main frame and its code ends with `end`.
/// Sets `ByteCodeBuffer.main_pc` and `mainStackSize`.
pub fn genMainBlock(c: *Chunk, stmt: *ir.MainBlock, node: *ast.Node) !void {
    const cache = &c.compiler.mir_cache;
    if (cache.body == null) cache.body = mir.Body.init(c.alloc, .main, null, stmt.base.node);
    const body = &cache.body.?;
    try mir_lower.lowerMainBlock(c, stmt, body, &cache.lower);
    try optimize(c.alloc, body, cache);
    if (cy.Trace) {
        try verifyBody(c, body, "main");
        dumpBody(c, body, "main");
    }

    const snap = Snapshot.take(c);
    var too_large: ?*ast.Node = null;
    for (policies) |policy| {
        try emit.pushProc(c, .main, c.id, null, "main", node);
        try emit.reserveMainRegs(c);
        const main_pc = c.buf.ops.items.len;
        var gen = Gen.init(c, body, cache, policy);
        defer gen.deinit();
        gen.genBody() catch |err| {
            if (err != error.FrameTooLarge) return err;
            too_large = gen.too_large orelse too_large;
            snap.restore(c);
            continue;
        };
        c.buf.mainStackSize = c.getMaxUsedRegisters();
        try emit.popProc(c);
        c.buf.main_pc = @intCast(main_pc);
        return;
    }
    return reportFrameTooLarge(c, node, too_large);
}

/// What generating a function adds to the chunk, to take back when the frame does not fit (`Gen.frameTooLarge`).
/// The function is then generated with the next `Policy`. After the last policy its frame is a compile error.
/// These are not taken back, since the next try writes them again or they are only looked up:
/// - `buf.markers` and the `pc` in `genSymMap` (the same pc)
/// - the pointer layouts and constant strings (pools)
/// - `ensureFunc` (the same id)
const Snapshot = struct {
    ops: usize,
    opcodes: usize,
    debug: usize,
    funcs: usize,
    ptrs: usize,
    cancels: usize,
    sites: usize,
    procs: usize,
    blocks: usize,
    locals: usize,
    relocs: usize,
    rt_relocs: usize,
    funcs_debug: usize,

    fn take(c: *Chunk) Snapshot {
        return .{
            .ops = c.buf.ops.items.len,
            .opcodes = c.buf.opcodes.items.len,
            .debug = c.buf.debugTable.items.len,
            .funcs = c.buf.func_table.items.len,
            .ptrs = c.buf.ptr_table.items.len,
            .cancels = c.buf.cancel_table.items.len,
            .sites = c.buf.inline_sites.items.len,
            .procs = c.proc_stack.items.len,
            .blocks = c.blocks.items.len,
            .locals = c.bc_local_map.items.len,
            .relocs = c.relocations.items.len,
            .rt_relocs = c.rt_relocations.items.len,
            .funcs_debug = c.funcs_debug.items.len,
        };
    }

    fn restore(self: Snapshot, c: *Chunk) void {
        c.buf.ops.items.len = self.ops;
        c.buf.opcodes.items.len = self.opcodes;
        c.buf.debugTable.items.len = self.debug;
        c.buf.func_table.items.len = self.funcs;
        c.buf.ptr_table.items.len = self.ptrs;
        c.buf.cancel_table.items.len = self.cancels;
        c.buf.inline_sites.items.len = self.sites;
        // `pushBlock` indents the trace log once per block.
        if (cy.Trace) c.indent -= @intCast(c.blocks.items.len - self.blocks);
        c.blocks.items.len = self.blocks;
        c.bc_local_map.items.len = self.locals;
        c.relocations.items.len = self.relocs;
        c.rt_relocations.items.len = self.rt_relocs;
        c.funcs_debug.items.len = self.funcs_debug;
        while (c.proc_stack.items.len > self.procs) {
            var proc = c.proc_stack.pop().?;
            proc.deinit(c.alloc);
        }
        if (c.proc_stack.items.len > 0) c.cur_proc = &c.proc_stack.items[c.proc_stack.items.len - 1];
        c.mir_inline = null;
    }
};

/// Trace builds: prints the MIR of the functions named by the environment variable `CYBER_MIR_DUMP` (`main` for a
/// main block).
fn dumpBody(c: *Chunk, body: *const mir.Body, name: []const u8) void {
    if (!@import("builtin").link_libc) return;
    const want = std.c.getenv("CYBER_MIR_DUMP") orelse return;
    if (!std.mem.eql(u8, std.mem.span(want), name)) return;
    var buf: std.Io.Writer.Allocating = .init(c.alloc);
    defer buf.deinit();
    mir.write(body, &buf.writer) catch {};
    std.debug.print("{s}\n", .{buf.written()});
}

fn verifyBody(c: *Chunk, body: *const mir.Body, name: []const u8) !void {
    if (try mir.verify(body, c.alloc)) |issue| {
        var buf: std.Io.Writer.Allocating = .init(c.alloc);
        defer buf.deinit();
        mir.write(body, &buf.writer) catch {};
        std.debug.panic("MIR of `{s}`: {s} (bb{} stmt {?} local {?})\n{s}", .{
            name, issue.kind.message(), issue.block, issue.stmt, issue.local, buf.written(),
        });
    }
}

/// A register that a type marks in the pointer layout (`emit.mark_stack_ptr_bytes`), counted from the type's first
/// register (`Gen.siteMarks`).
const SiteMark = struct {
    reg: u32,
    slot: cy.bytecode.PtrSlot,
};

/// The marks of a local in `Cache.site_marks`.
const MarkRange = struct {
    start: u32 = 0,
    len: u32 = std.math.maxInt(u32),
};

/// What generating a function keeps for the next one (`Compiler.mir_cache`, freed when the generation ends): the
/// body and the working lists. Allocating and freeing them for each function cost as much as lowering it.
pub const Cache = struct {
    body: ?mir.Body = null,
    lower: mir_lower.Lists = .{},
    regs: std.ArrayList(Reg) = .empty,
    sizes: std.ArrayList(u32) = .empty,
    stack_ptrs: std.ArrayList(bool) = .empty,
    marks_of: std.ArrayList(MarkRange) = .empty,
    site_marks: std.ArrayList(SiteMark) = .empty,
    mark_scratch: std.ArrayList(cy.bytecode.PtrSlot) = .empty,
    order: std.ArrayList(BlockId) = .empty,
    side_locals: std.ArrayList(bool) = .empty,
    block_pc: std.ArrayList(u32) = .empty,
    bit_words: std.ArrayList(usize) = .empty,
    ins: std.ArrayList(std.DynamicBitSetUnmanaged) = .empty,
    ranges: std.ArrayList(LiveRange) = .empty,
    by_start: std.ArrayList(LocalId) = .empty,
    start_at: std.ArrayList(u32) = .empty,
    order_at: std.ArrayList(u32) = .empty,
    active: std.ArrayList(LiveRange) = .empty,
    fixups: std.ArrayList(Fixup) = .empty,
    cancel_sites: std.ArrayList(Gen.CancelSite) = .empty,
    init_fields: std.ArrayList(cy.types.Field) = .empty,
    order_scratch: mir.OrderScratch = .{},
    coalesce: mir_coalesce.Lists = .{},
    opt: mir_opt.Lists = .{},
    flow: mir_flow.Lists = .{},
    prop: mir_prop.Lists = .{},
    load: mir_load.Lists = .{},
    pair: mir_pair.Lists = .{},
    elem: mir_elem.Lists = .{},
    eligible: std.ArrayList(bool) = .empty,
    group: std.ArrayList(LocalId) = .empty,
    lead: std.ArrayList(LocalId) = .empty,
    next_member: std.ArrayList(LocalId) = .empty,
    term_pos: std.ArrayList(u32) = .empty,
    want: std.ArrayList(Want) = .empty,
    frame_base: std.ArrayList(u32) = .empty,
    call_dest: std.ArrayList(LocalId) = .empty,
    call_pos: std.ArrayList(u32) = .empty,
    call_first: std.ArrayList(u32) = .empty,
    call_fill: std.ArrayList(u32) = .empty,
    call_leads: std.ArrayList(LocalId) = .empty,
    pending: std.ArrayList(PendingSlot) = .empty,
    across_calls: std.ArrayList(LocalId) = .empty,
    reads: std.ArrayList(u8) = .empty,
    pred_counts: std.ArrayList(u8) = .empty,

    pub fn deinit(self: *Cache, alloc: std.mem.Allocator) void {
        self.marks_of.deinit(alloc);
        self.site_marks.deinit(alloc);
        self.mark_scratch.deinit(alloc);
        self.coalesce.deinit(alloc);
        self.opt.deinit(alloc);
        self.flow.deinit(alloc);
        self.prop.deinit(alloc);
        self.load.deinit(alloc);
        self.pair.deinit(alloc);
        self.elem.deinit(alloc);
        self.eligible.deinit(alloc);
        self.group.deinit(alloc);
        self.lead.deinit(alloc);
        self.next_member.deinit(alloc);
        self.term_pos.deinit(alloc);
        self.want.deinit(alloc);
        self.frame_base.deinit(alloc);
        self.call_dest.deinit(alloc);
        self.call_pos.deinit(alloc);
        self.call_first.deinit(alloc);
        self.call_fill.deinit(alloc);
        self.call_leads.deinit(alloc);
        self.pending.deinit(alloc);
        self.across_calls.deinit(alloc);
        self.reads.deinit(alloc);
        self.pred_counts.deinit(alloc);
        if (self.body) |*b| b.deinit();
        self.lower.deinit(alloc);
        self.regs.deinit(alloc);
        self.sizes.deinit(alloc);
        self.stack_ptrs.deinit(alloc);
        self.order.deinit(alloc);
        self.side_locals.deinit(alloc);
        self.block_pc.deinit(alloc);
        self.bit_words.deinit(alloc);
        self.ins.deinit(alloc);
        self.ranges.deinit(alloc);
        self.by_start.deinit(alloc);
        self.start_at.deinit(alloc);
        self.order_at.deinit(alloc);
        self.active.deinit(alloc);
        self.fixups.deinit(alloc);
        self.cancel_sites.deinit(alloc);
        self.init_fields.deinit(alloc);
        self.order_scratch.deinit(alloc);
        self.* = .{};
    }
};

/// Returns `n` undefined items of `list`, which keeps its memory for the next function. The items are not filled,
/// unlike with `clearRetainingCapacity`, which fills them in a safe build.
fn take(comptime T: type, alloc: std.mem.Allocator, list: *std.ArrayList(T), n: usize) ![]T {
    list.items.len = 0;
    try list.ensureTotalCapacity(alloc, n);
    list.items.len = n;
    return list.items;
}

/// The points of the layout where a local may be live, from `start` to `end` (`Gen.assignRegs`).
const LiveRange = struct {
    start: u32,
    end: u32,
    local: LocalId,

    fn extend(self: *LiveRange, pos: u32) void {
        self.start = @min(self.start, pos);
        self.end = @max(self.end, pos);
    }

    fn lessThan(_: void, a: LiveRange, b: LiveRange) bool {
        if (a.start != b.start) return a.start < b.start;
        return a.local < b.local;
    }
};

/// Ends the ranges of the locals in `open` at `end` and empties it (`Gen.assignRegs`).
fn closeRanges(open: *std.DynamicBitSetUnmanaged, ranges: []LiveRange, end: u32) void {
    var it = open.iterator(.{});
    while (it.next()) |x| ranges[x].extend(end);
    open.unsetAll();
}

/// The slot of a call's frame that a lead takes as its registers (`Gen.assignRegs`): the return slot for the
/// destination of the call, or the slot of an argument. The call then finds the value where it wants it
/// (`Gen.frameStart`).
const Want = struct {
    /// The block that ends with the call, or `none_block`.
    call: BlockId,
    /// The offset of the slot from the first register of the frame (`FrameShape`).
    off: u32,
    /// The call whose return slot the lead is, or `none_block`. An argument slot of a later call overrides the return
    /// slot, and `call` then names the later call. The frame of the earlier call starts at the lead (`frameStart`),
    /// so its result is written straight into the argument slot.
    dest: BlockId = none_block,
};

const none_block = std.math.maxInt(BlockId);

/// The slot of a lead that starts later, in a frame placed already (`Gen.assignRegs`).
const PendingSlot = struct {
    local: LocalId,
    reg: u32,
    call: BlockId,
};

/// Where a call puts things, from the first register of its frame: the return slot, the call info with the callee
/// slot (`CALL_ARG_START` registers, `vm.h`), the receiver of a trait object or the pointer of an extern function, then
/// the arguments.
const FrameShape = struct {
    ret_t: *cy.Type,
    /// The size of the return slot in registers. The slot of a generator also holds the `?T` of its `yield`s
    /// (`emit.callRetSlotType`).
    slot_size: u32,
    args_off: u32,
};

const Fixup = struct {
    pc: u32,
    /// `resume_gen` · `resume_y`: the resume offset of a `ret_gen` (operand 4) or a `ret_y` (operand 2), which the
    /// VM reads as unsigned.
    kind: enum { jump, cond, test_, resume_gen, resume_y },
    target: BlockId,
    node: *ast.Node,
};

/// The condition of a jump: a `bool` in a register, or a comparison that the jump makes itself.
const Cond = union(enum) {
    reg: Reg,
    test_: Test,
    /// `@releaseOnly` of the object in the register: true when that was the last reference (`release`).
    release: Reg,

    const Test = struct {
        /// With an immediate one of `lt`, `ge`, `ult`, `uge`, `eq` and `ne`.
        cond: ir.Condition,
        kind: enum { reg, imm, reg8, imm8, f64_ },
        left: Reg,
        right: u16,
    };

    /// A `j_x` with its operands.
    const Inst = struct { code: cy.OpCode, left: Reg, right: u16 };

    /// The instruction that jumps when the result of the comparison is `when`.
    fn inst(t: Test, when: bool) Inst {
        const l = t.left;
        const r = t.right;
        if (t.kind == .f64_) {
            // A comparison with a NaN is false, so the opposite of `a < b` is not `b <= a`.
            return switch (t.cond) {
                .eq => .{ .code = if (when) .j_feq else .j_fne, .left = l, .right = r },
                .ne => .{ .code = if (when) .j_fne else .j_feq, .left = l, .right = r },
                .lt => .{ .code = if (when) .j_flt else .j_fnlt, .left = l, .right = r },
                .le => .{ .code = if (when) .j_fle else .j_fnle, .left = l, .right = r },
                .gt => .{ .code = if (when) .j_flt else .j_fnlt, .left = r, .right = l },
                .ge => .{ .code = if (when) .j_fle else .j_fnle, .left = r, .right = l },
                else => unreachable,
            };
        }
        const cond: ir.Condition = if (when) t.cond else switch (t.cond) {
            .eq => .ne,
            .ne => .eq,
            .lt => .ge,
            .le => .gt,
            .gt => .le,
            .ge => .lt,
            .ult => .uge,
            .ule => .ugt,
            .ugt => .ule,
            .uge => .ult,
        };
        return switch (t.kind) {
            .reg => switch (cond) {
                .eq => .{ .code = .j_eq, .left = l, .right = r },
                .ne => .{ .code = .j_ne, .left = l, .right = r },
                .lt => .{ .code = .j_lt, .left = l, .right = r },
                .le => .{ .code = .j_le, .left = l, .right = r },
                .gt => .{ .code = .j_lt, .left = r, .right = l },
                .ge => .{ .code = .j_le, .left = r, .right = l },
                .ult => .{ .code = .j_ult, .left = l, .right = r },
                .ule => .{ .code = .j_ule, .left = l, .right = r },
                .ugt => .{ .code = .j_ult, .left = r, .right = l },
                .uge => .{ .code = .j_ule, .left = r, .right = l },
            },
            .imm => .{ .left = l, .right = r, .code = switch (cond) {
                .eq => .j_eq_k,
                .ne => .j_ne_k,
                .lt => .j_lt_k,
                .ge => .j_ge_k,
                .ult => .j_ult_k,
                .uge => .j_uge_k,
                else => unreachable,
            } },
            .reg8 => .{ .left = l, .right = r, .code = if (cond == .eq) .j_eq_8 else .j_ne_8 },
            .imm8 => .{ .left = l, .right = r, .code = if (cond == .eq) .j_eq_8k else .j_ne_8k },
            .f64_ => unreachable,
        };
    }

    /// The comparison of the register `left` with the constant `k`, extended from `bits` bits, when the constant fits
    /// in an immediate. `x <= k` becomes `x < k + 1`.
    fn immediate(cond: ir.Condition, left: Reg, k: u64, bits: u32) ?Test {
        const shift: u6 = @intCast(64 - bits);
        switch (cond) {
            .eq, .ne, .ult, .ule, .ugt, .uge => {
                const val = (k << shift) >> shift;
                const max: u64 = if (cond == .eq or cond == .ne) std.math.maxInt(i16) else std.math.maxInt(u16);
                if (cond == .eq or cond == .ne) {
                    // The sign of a 64-bit constant is kept in the immediate.
                    const s: i64 = @bitCast(val);
                    if (s < std.math.minInt(i16) or s > max) return null;
                    return .{ .cond = cond, .kind = .imm, .left = left, .right = @truncate(val) };
                }
                const inc: u64 = @intFromBool(cond == .ule or cond == .ugt);
                if (val > max - inc) return null;
                return .{ .cond = if (cond == .ult or cond == .ule) .ult else .uge, .kind = .imm, .left = left, .right = @intCast(val + inc) };
            },
            .lt, .le, .gt, .ge => {
                const val = @as(i64, @bitCast(k << shift)) >> shift;
                const inc: i64 = @intFromBool(cond == .le or cond == .gt);
                if (val < std.math.minInt(i16) or val > std.math.maxInt(i16) - inc) return null;
                return .{ .cond = if (cond == .lt or cond == .le) .lt else .ge, .kind = .imm, .left = left, .right = @bitCast(@as(i16, @intCast(val + inc))) };
            },
        }
    }
};

/// The most statements in the head of a loop that is copied to the end of the loop (`Gen.canCopyHead`).
const max_head_stmts = 4;

/// Counts the reads of each local, up to 2 (`Gen.reads`). A borrow of the local and a write to a part of it count too.
const ReadCounter = struct {
    reads: []u8,

    pub fn use(self: *ReadCounter, p: *mir.Place, kind: anytype) !void {
        for (p.proj) |proj| {
            if (proj == .index) self.add(proj.index);
        }
        if (kind != .write or p.proj.len != 0) self.add(p.local);
    }

    fn add(self: *ReadCounter, x: LocalId) void {
        self.reads[x] = @min(self.reads[x] + 1, 2);
    }
};

const Gen = struct {
    c: *Chunk,
    body: *const mir.Body,
    cache: *Cache,
    policy: Policy,
    /// Where the frame went past `emit.max_frame_regs` (`frameTooLarge`).
    too_large: ?*ast.Node = null,
    /// The first register of each local.
    regs: []Reg = &.{},
    /// The first register above the locals.
    top: Reg = 0,
    /// The next free scratch register of the instruction being generated. Set when the first one is taken
    /// (`scratch_set`): the scratch registers start at `liveTop`.
    scratch: Reg = 0,
    scratch_set: bool = false,
    block_pc: []u32 = &.{},
    fixups: std.ArrayList(Fixup) = .empty,
    /// The calls with an entry in `cancel_table`, in the order of their pcs.
    cancel_sites: std.ArrayList(CancelSite) = .empty,
    /// The register size of each local.
    sizes: []u32 = &.{},
    /// The local whose registers each local takes (`mir_coalesce.zig`): itself, the member of its group that the
    /// linear scan gives registers to, or a parameter.
    lead: []LocalId = &.{},
    /// The frame slot that each lead takes (`Want`).
    want: []Want = &.{},
    /// The block being generated.
    cur_block: BlockId = 0,
    /// Whether that block is in the side code.
    cur_side: bool = false,
    /// How often each local is read in the body: 0, 1, or 2 for more (`ReadCounter`).
    reads: []u8 = &.{},
    /// The number of blocks that go to each block, up to 2.
    pred_counts: []u8 = &.{},
    /// The address that the last instruction made, when only the next read of its register needs it. That read can take
    /// the instruction back and make the address itself (`takeAddr`).
    last_addr: ?LastAddr = null,
    /// Where the last `x = x + 1` is (`takeInc`).
    last_inc: ?u32 = null,
    /// The last pc that a jump can lead to.
    label_pc: u32 = 0,
    /// Whether each local may hold a pointer into the stack (`emit.may_hold_stack_ptr`): the site layouts skip the
    /// others.
    stack_ptrs: []bool = &.{},
    /// The blocks in the order they are laid out (`mir.layout`). The data flow of `assignRegs` runs in it too.
    order: []BlockId = &.{},
    /// The number of blocks of `order` before the side code.
    main_len: usize = 0,
    /// Whether each local starts in the side code (trace builds check the registers with it).
    side_locals: []bool = &.{},
    /// The words of every bit set over the locals (`ins`, `live`, the scratch sets of `assignRegs`): one
    /// allocation. The sets are views into it and are not freed one by one.
    bit_words: []usize = &.{},
    /// The locals whose storage may be live at the start of each block (`assignRegs`).
    ins: []std.DynamicBitSetUnmanaged = &.{},
    /// The locals whose storage may be live at the statement being generated.
    live: std.DynamicBitSetUnmanaged = .{},
    /// `stack_ptrs` as a set.
    sp_set: std.DynamicBitSetUnmanaged = .{},
    /// The registers that each local of `sp_set` marks, from its first register (`siteMarks`): its type marks the
    /// same ones wherever it is, so a site copies them in place of walking the type again. `marks_of[x].len` is
    /// `maxInt(u32)` until the local's first site.
    marks_of: []MarkRange = &.{},
    /// The parameter registers that `beginFunc` marked in the frame's pointer layout.
    param_ptrs: usize,
    init_fields: std.ArrayList(cy.types.Field) = .empty,
    /// The frame of each inline site of the body (`mir.Body.inline_sites`).
    sites: []SiteInfo = &.{},
    /// The inline site of the code being emitted, or `mir.no_inline`.
    cur_site: u32 = mir.no_inline,
    /// The entries of `ByteCodeBuffer.inline_sites` that contain the code being emitted, outermost first: the
    /// inline site of the code and the sites around it. A site whose code is laid out in pieces gets an entry for
    /// each piece, and the entries nest like the sites.
    open: [inline_policy.inline_max_depth + 1]OpenSite = undefined,
    num_open: usize = 0,

    const SiteInfo = struct {
        /// Index in `Chunk.funcs_debug`.
        frame_id: u32,
        src_chunk: u32,
        call_loc: u32,
        caller_frame: u32,
        parent: u32,
        /// The call in the body's own code that the site is in: where a diagnostic of the inlined code points.
        root_node: *ast.Node,
    };

    const OpenSite = struct {
        site: u32,
        /// Index in `ByteCodeBuffer.inline_sites`.
        entry: u32,
    };

    const LastAddr = struct {
        /// The pc of an `add_mul_i16` or an `addr`.
        pc: u32,
        /// The register it writes.
        reg: Reg,
    };

    const CancelSite = struct {
        pc: u32,
        cancel: mir.Cancel,
    };

    fn init(c: *Chunk, body: *const mir.Body, cache: *Cache, policy: Policy) Gen {
        return .{
            .c = c,
            .body = body,
            .cache = cache,
            .policy = policy,
            .param_ptrs = c.cur_proc.num_ptr_locals,
            .fixups = cache.fixups,
            .cancel_sites = cache.cancel_sites,
            .init_fields = cache.init_fields,
        };
    }

    /// Gives the lists back to the cache. The slices are views of its lists.
    fn deinit(self: *Gen) void {
        self.c.mir_inline = null;
        self.c.alloc.free(self.sites);
        self.fixups.items.len = 0;
        self.cancel_sites.items.len = 0;
        self.init_fields.items.len = 0;
        self.cache.fixups = self.fixups;
        self.cache.cancel_sites = self.cancel_sites;
        self.cache.init_fields = self.init_fields;
    }

    /// A frame in `Chunk.funcs_debug` for each inline site: a stack trace shows the inlined function as a frame
    /// (`docs/decisions/project_bc_inline.md`).
    fn initSites(self: *Gen) !void {
        const c = self.c;
        const sites = self.body.inline_sites.items;
        if (sites.len == 0) return;
        self.sites = try c.alloc.alloc(SiteInfo, sites.len);
        for (sites, self.sites) |s, *info| {
            const src_chunk = s.func.decl.?.src();
            const frame_id: u32 = @intCast(c.funcs_debug.items.len);
            try c.funcs_debug.append(c.alloc, .{ .func = s.func, .name = s.func.name(), .src_chunk = src_chunk });
            var call_loc = s.node.pos();
            var caller_frame: u32 = c.cur_proc.id;
            var root_node = s.node;
            if (s.parent != mir.no_inline) {
                // A nested site: the caller is the enclosing callee, whose source the call is in.
                const p = self.sites[s.parent];
                caller_frame = p.frame_id;
                if (s.node.src() != p.src_chunk) call_loc = cy.NullId;
                root_node = p.root_node;
            }
            info.* = .{
                .frame_id = frame_id,
                .src_chunk = src_chunk,
                .call_loc = call_loc,
                .caller_frame = caller_frame,
                .parent = s.parent,
                .root_node = root_node,
            };
        }
    }

    /// Sets `site` as the inline site of the code emitted next (`mir.no_inline` for the body's own code). Ends the
    /// entries of `inline_sites` that do not contain that code and starts the ones it needs, so the entries are
    /// ordered by their start and each one is inside its parent (`debug.getInlineSite`). The debug symbols of the
    /// code name the frame of the site.
    fn enterSite(self: *Gen, site: u32) !void {
        if (site == self.cur_site) return;
        const c = self.c;
        const pc: u32 = @intCast(c.buf.ops.items.len);
        // The sites around `site`, outermost first.
        var chain: [inline_policy.inline_max_depth + 1]u32 = undefined;
        var n: usize = 0;
        var s = site;
        while (s != mir.no_inline) : (s = self.sites[s].parent) n += 1;
        s = site;
        var i = n;
        while (s != mir.no_inline) : (s = self.sites[s].parent) {
            i -= 1;
            chain[i] = s;
        }
        var keep: usize = 0;
        while (keep < self.num_open and keep < n and self.open[keep].site == chain[keep]) keep += 1;
        const entries = &c.buf.inline_sites;
        while (self.num_open > keep) {
            self.num_open -= 1;
            const entry = self.open[self.num_open].entry;
            entries.items[entry].end = pc;
            // An empty piece: the last entry, as the entries inside it ended before.
            if (pc == entries.items[entry].start and entry == entries.items.len - 1) entries.items.len -= 1;
        }
        for (chain[keep..n]) |cs| {
            const info = self.sites[cs];
            const parent: u32 = if (self.num_open > 0) self.open[self.num_open - 1].entry else cy.NullId;
            const entry: u32 = @intCast(entries.items.len);
            try entries.append(c.alloc, .{
                .start = pc,
                .end = pc,
                .call_loc = info.call_loc,
                .caller_frame = info.caller_frame,
                .parent = parent,
            });
            self.open[self.num_open] = .{ .site = cs, .entry = entry };
            self.num_open += 1;
        }
        self.cur_site = site;
        c.mir_inline = if (site == mir.no_inline) null else .{ .frame_id = self.sites[site].frame_id, .src_chunk = self.sites[site].src_chunk };
    }

    /// Applies the storage markers of block `b` from `marks[i]` that come before the statement `si` to `live`.
    /// Returns the index of the first marker after them.
    fn applyMarks(self: *Gen, b: BlockId, side: bool, marks: []const mir.Mark, i: usize, si: usize) !usize {
        if (!cy.Trace) return mir.applyMarks(marks, i, si, &self.live);
        var j = i;
        while (j < marks.len and marks[j].at <= si) : (j += 1) {
            marks[j].apply(&self.live);
            if (marks[j].live) try self.checkLiveRegs(b, side);
        }
        return j;
    }

    /// The node that a diagnostic of code from `site` points to. For inlined code it is the site's `root_node`, since a
    /// node of the callee is in another source.
    fn siteNode(self: *Gen, site: u32, node: *ast.Node) *ast.Node {
        return if (site == mir.no_inline) node else self.sites[site].root_node;
    }

    fn genBody(self: *Gen) !void {
        const c = self.c;
        const body = self.body;
        try self.initSites();
        try self.assignRegs();
        const order = self.order;

        const unset = std.math.maxInt(u32);
        self.block_pc = try take(u32, c.alloc, &self.cache.block_pc, body.blocks.items.len);
        @memset(self.block_pc, unset);
        self.reads = try take(u8, c.alloc, &self.cache.reads, body.locals.items.len);
        @memset(self.reads, 0);
        var counter: ReadCounter = .{ .reads = self.reads };
        for (order) |b| {
            const block = &body.blocks.items[b];
            for (block.stmts.items) |*stmt| try mir_opt.stmtPlaces(stmt, &counter);
            try mir_opt.termPlaces(&block.term.?, &counter);
        }
        self.pred_counts = try take(u8, c.alloc, &self.cache.pred_counts, body.blocks.items.len);
        @memset(self.pred_counts, 0);
        for (order) |b| {
            for (body.succs(b)) |succ| self.pred_counts[succ] = @min(self.pred_counts[succ] + 1, 2);
        }

        for (order, 0..) |b, i| {
            const side = i >= self.main_len;
            self.cur_side = side;
            self.block_pc[b] = @intCast(c.buf.ops.items.len);
            const next: ?BlockId = if (i + 1 < order.len) order[i + 1] else null;
            const term = body.blocks.items[b].term.?;
            const addr = self.last_addr;
            self.startBlock(b);
            // Only the block before leads here, so the code goes on as in one block.
            const prev = if (i > 0 and self.pred_counts[b] == 1) body.blocks.items[order[i - 1]].term.?.kind else null;
            if (prev != null and prev.? == .goto and prev.?.goto == b) {
                self.last_addr = addr;
            } else {
                self.label_pc = self.block_pc[b];
            }
            if (cy.Trace) {
                try self.checkLiveRegs(b, side);
                if (side) try self.checkSideUses(b);
            }
            if (side and self.isPad(b)) {
                // The pads are side code (`mir.layout`). A cancelled frame is found at the start of its pad while the
                // pads of the frames above it run.
                try self.setSiteLayout(null, &.{}, 0, null);
                try emit.push_site_ptr_layout(c, self.block_pc[b]);
            }
            const cond = try self.genStmts(b);
            try self.enterSite(term.inline_site);
            c.curNode = self.siteNode(term.inline_site, term.node);
            self.scratch_set = false;
            try self.genTerm(term, cond, next);
        }
        try self.enterSite(mir.no_inline);

        for (self.fixups.items) |f| {
            const target = self.block_pc[f.target];
            std.debug.assert(target != unset and target > f.pc);
            switch (f.kind) {
                .jump => c.buf.ops.items[f.pc + 1].val = try c.checkJump(target - f.pc, Chunk.max_jump, f.node),
                .cond => c.buf.ops.items[f.pc + 2].val = try c.checkJump(target - f.pc, Chunk.max_cond_jump, f.node),
                .test_ => c.buf.ops.items[f.pc + 3].val = try c.checkJump(target - f.pc, Chunk.max_cond_jump, f.node),
                .resume_gen => c.buf.ops.items[f.pc + 4].val = try checkResumeOffset(c, target - f.pc, f.node),
                .resume_y => c.buf.ops.items[f.pc + 2].val = try checkResumeOffset(c, target - f.pc, f.node),
            }
        }

        // The sites are in the order of their pcs, so the table stays sorted by pc.
        for (self.cancel_sites.items) |site| {
            const pad: u32 = switch (site.cancel) {
                .none => continue,
                .keep => cy.bytecode.PcCancelPad.keep,
                .pad => |b| self.block_pc[b],
            };
            try c.buf.cancel_table.append(c.alloc, .{ .pc = site.pc, .pad = pad });
        }
    }

    /// Starts the code of block `b`, or of a copy of it.
    fn startBlock(self: *Gen, b: BlockId) void {
        self.cur_block = b;
        self.last_addr = null;
        self.live.unsetAll();
        self.live.setUnion(self.ins[b]);
    }

    /// Generates the statements of block `b`. When the last one only makes the condition of the block's jump, no code
    /// is made for its result: the operands are put in registers, and the condition is returned for the jump.
    fn genStmts(self: *Gen, b: BlockId) !?Cond {
        const block = &self.body.blocks.items[b];
        const stmts = block.stmts.items;
        const marks = block.marks.items;
        var mi: usize = 0;
        var si: usize = 0;
        while (si < stmts.len) : (si += 1) {
            mi = try self.applyMarks(b, self.cur_side, marks, mi, si);
            const stmt = stmts[si];
            try self.enterSite(stmt.inline_site);
            self.c.curNode = self.siteNode(stmt.inline_site, stmt.node);
            self.scratch_set = false;
            if (si == stmts.len - 1) {
                // The marks after the statement make no code, so the registers still hold the operands at the jump.
                if (try self.genCond(stmt, block.term.?)) |cond| return cond;
            }
            // The assignments that pass the value on have no storage markers between them.
            const next_mark = if (mi < marks.len) marks[mi].at else stmts.len;
            const n = self.forwardLen(stmts[0..next_mark], si);
            if (n > 0) {
                const a = stmt.kind.assign;
                const place = stmts[si + n].kind.assign.place;
                const pc = self.c.buf.ops.items.len;
                try self.genAssignStmt(self.body.placeType(a.place).?, place, a.rvalue, stmt.node);
                self.noteAddr(pc, place, a.rvalue);
                si += n;
                continue;
            }
            try self.genStmt(stmt);
        }
        _ = try self.applyMarks(b, self.cur_side, marks, mi, stmts.len);
        return null;
    }

    /// The condition of the jump `term` when `stmt`, the statement before it, makes it: `t = a < b`, `t = lnot x` or
    /// `t = is_zero x`, where the jump reads the temporary `t`. A moved temporary is not read again. Returns null,
    /// with no code made, for any other statement and for a comparison that has no `j_x`.
    fn genCond(self: *Gen, stmt: mir.Stmt, term: mir.Terminator) !?Cond {
        if (term.kind != .switch_) return null;
        const s = term.kind.switch_;
        if (stmt.kind == .intrinsic and stmt.kind.intrinsic.kind == .release_only) {
            const d = stmt.kind.intrinsic.dest orelse return null;
            if (s.cases.len != 1 or s.discr != .move) return null;
            const x = s.discr.move;
            if (x.proj.len != 0 or d.proj.len != 0 or d.local != x.local or self.body.locals.items[x.local].kind != .temp) return null;
            // The code of the last reference has to follow, since `release` jumps when there are others.
            return .{ .release = try self.operandReg(stmt.kind.intrinsic.args[0], stmt.node) };
        }
        if (stmt.kind != .assign) return null;
        const a = stmt.kind.assign;
        if (s.cases.len != 1 or s.discr != .move) return null;
        const x = s.discr.move;
        if (x.proj.len != 0 or a.place.proj.len != 0 or a.place.local != x.local) return null;
        if (self.body.locals.items[x.local].kind != .temp) return null;
        switch (a.rvalue) {
            .compare => |cmp| return self.genTest(cmp.cond, cmp.left, cmp.right, stmt.node),
            .unop => |u| {
                const t = self.body.operandType(u.operand).?;
                const zero: mir.Operand = .{ .constant = .{ .type = t, .bits = 0 } };
                if (u.op == .lnot or (u.op == .is_zero and emit.eqBits(t) != null)) return self.genTest(.eq, u.operand, zero, stmt.node);
                return null;
            },
            else => return null,
        }
    }

    /// Puts the operands of a comparison in registers, extended like in `genCompare`, and picks the instructions that
    /// compare them and jump. A small constant becomes an immediate.
    fn genTest(self: *Gen, cond_: ir.Condition, left_: mir.Operand, right_: mir.Operand, node: *ast.Node) !?Cond {
        var cond = cond_;
        var left = left_;
        var right = right_;
        const t = self.body.operandType(left).?;
        if (left == .constant and right != .constant) {
            std.mem.swap(mir.Operand, &left, &right);
            cond = switch (cond) {
                .eq, .ne => cond,
                .lt => .gt,
                .le => .ge,
                .gt => .lt,
                .ge => .le,
                .ult => .ugt,
                .ule => .uge,
                .ugt => .ult,
                .uge => .ule,
            };
        }
        if (t.kind() == .float) {
            if (t.id() != bt.F64) return null;
            const l = try self.operandReg(left, node);
            const r = try self.operandReg(right, node);
            return .{ .test_ = .{ .cond = cond, .kind = .f64_, .left = l, .right = r } };
        }
        const equality = cond == .eq or cond == .ne;
        const bits: u32 = if (equality) (emit.eqBits(t) orelse return null) else intBits(t);
        const unsigned = equality or cond.isUnsigned();
        const l = try self.operandReg(left, node);
        if (right == .constant) {
            const k = right.constant.bits;
            if (bits == 8 and equality) {
                return .{ .test_ = .{ .cond = cond, .kind = .imm8, .left = l, .right = @as(u8, @truncate(k)) } };
            }
            if (Cond.immediate(cond, l, k, bits)) |x| {
                if (bits < 64) try self.extend(l, bits, unsigned, node);
                return .{ .test_ = x };
            }
        }
        const r = try self.operandReg(right, node);
        if (bits == 8 and equality) {
            return .{ .test_ = .{ .cond = cond, .kind = .reg8, .left = l, .right = r } };
        }
        if (bits < 64) {
            try self.extend(l, bits, unsigned, node);
            try self.extend(r, bits, unsigned, node);
        }
        return .{ .test_ = .{ .cond = cond, .kind = .reg, .left = l, .right = r } };
    }

    fn extend(self: *Gen, reg: Reg, bits: u32, unsigned: bool, node: *ast.Node) !void {
        if (unsigned) {
            try emit.push_zext(self.c, reg, reg, @intCast(bits), node);
        } else {
            try emit.push_sext(self.c, reg, reg, @intCast(bits), node);
        }
    }

    // ------------------------------------------------------------------------------------------- registers

    /// Gives each local its registers (see the file comment) and sets `top`.
    fn assignRegs(self: *Gen) !void {
        const c = self.c;
        const alloc = c.alloc;
        const body = self.body;
        const nl = body.locals.items.len;
        const nb = body.blocks.items.len;

        const cache = self.cache;
        self.regs = try take(Reg, alloc, &cache.regs, nl);
        self.sizes = try take(u32, alloc, &cache.sizes, nl);
        self.stack_ptrs = try take(bool, alloc, &cache.stack_ptrs, nl);
        self.marks_of = try take(MarkRange, alloc, &cache.marks_of, nl);
        @memset(self.marks_of, .{});
        cache.site_marks.items.len = 0;
        for (body.locals.items, 0..) |local, x| {
            self.sizes[x] = @intCast(emit.type_reg_size(local.type));
            self.stack_ptrs[x] = emit.may_hold_stack_ptr(local.type);
        }
        // The return value is at 0, the parameters where `beginFunc` reserved them.
        self.regs[0] = 0;
        for (0..body.num_params) |i| {
            self.regs[1 + i] = emit.toLocalReg(c, @intCast(i));
        }
        // The closure of a lambda is in the callee slot (`emit.reserveFuncSlots`).
        if (body.has_closure) self.regs[1 + body.num_params] = c.cur_proc.closure_local;
        const base: usize = c.cur_proc.reg_end;

        // The bit sets: `ins` of each block, `live`, `sp_set`, `cur`, `pinned` and `open`.
        const words_per = (nl + @bitSizeOf(usize) - 1) / @bitSizeOf(usize);
        const num_sets = nb + 5;
        self.bit_words = try take(usize, alloc, &cache.bit_words, words_per * num_sets);
        @memset(self.bit_words, 0);
        var next_set: usize = 0;
        const Sets = struct {
            fn view(words: []usize, next: *usize, per: usize, len: usize) std.DynamicBitSetUnmanaged {
                const i = next.*;
                next.* += 1;
                return .{ .bit_length = len, .masks = words[i * per ..].ptr };
            }
        };
        self.ins = try take(std.DynamicBitSetUnmanaged, alloc, &cache.ins, nb);
        const ins = self.ins;
        for (ins) |*set| set.* = Sets.view(self.bit_words, &next_set, words_per, nl);
        self.live = Sets.view(self.bit_words, &next_set, words_per, nl);
        self.sp_set = Sets.view(self.bit_words, &next_set, words_per, nl);
        for (self.stack_ptrs, 0..) |sp, x| {
            if (sp) self.sp_set.set(x);
        }
        var cur = Sets.view(self.bit_words, &next_set, words_per, nl);

        // May-live sets at the start of each block: a forward union to a fixed point, which gives the live ranges
        // too. The layout order is a reverse postorder of the body with the side code after its sites. So when a block
        // is visited, it has already taken in the sets of its predecessors that are earlier in the order. Only a
        // change along an edge back starts another round, which makes the ranges again. The lowering ends the locals
        // of a loop body before its edge back, so another round is rare.
        try mir.layoutSplit(body, alloc, &cache.order_scratch, &cache.order, &self.main_len);
        self.order = cache.order.items;
        const main_len = self.main_len;
        const order = self.order;
        // The index of each block in `order` (the blocks that the entry does not reach are not set).
        const order_at = try take(u32, alloc, &cache.order_at, nb);
        if (cy.Trace) @memset(order_at, std.math.maxInt(u32));
        for (order, 0..) |b, i| order_at[b] = @intCast(i);

        // Live ranges: the first and the last point of the layout where each local may be live. A point is the start
        // of a block, a statement, or the end of a block. A local that is live at no point gets no range and shares
        // registers with anything.
        // The side code (the cancel pads) comes after the body. A local of the body that may be live there is live at
        // some of the sites that go there, and its range in the body holds its registers at those sites. Stretching the
        // range to the side code would keep the registers from everything in between. Only the locals that start in the
        // side code get ranges there, and those keep off the registers of every local of the body that the side code
        // has live (`pinned`).
        const none = std.math.maxInt(u32);
        const ranges = try take(LiveRange, alloc, &cache.ranges, nl);
        // The locals in the order their ranges start: the points are visited in order, and the locals live at the
        // start of a block by their ids. So the linear scan needs no sort.
        const by_start = &cache.by_start;
        try by_start.ensureTotalCapacity(alloc, nl);
        var pinned = Sets.view(self.bit_words, &next_set, words_per, nl);
        // The locals of the body live at the end of the block before (at `open_end`), whose ranges do not end
        // there yet. A range is made longer only where its local stops being live: at the start of a block that does
        // not have it, or at its `storage_dead`, and not at every point it is live.
        var open = Sets.view(self.bit_words, &next_set, words_per, nl);
        // The point of each block's terminator.
        const term_pos = try take(u32, alloc, &cache.term_pos, nb);
        var side_pos: u32 = none;
        // The first round also takes the first look of the coalescing.
        var scan: ?mir_coalesce.Scan = try mir_coalesce.Scan.init(alloc, body, self.sizes, &cache.coalesce);
        var changed = true;
        while (changed) : (scan = null) {
            changed = false;
            for (ranges, 0..) |*r, x| r.* = .{ .start = none, .end = 0, .local = @intCast(x) };
            by_start.items.len = 0;
            pinned.unsetAll();
            side_pos = none;
            var pos: u32 = 0;
            open.unsetAll();
            var open_end: u32 = 0;
            for (order, 0..) |blk, oi| {
                const side = oi >= main_len;
                if (side and side_pos == none) {
                    side_pos = pos;
                    closeRanges(&open, ranges, open_end);
                }
                const block = &body.blocks.items[blk];
                cur.unsetAll();
                cur.setUnion(ins[blk]);
                if (side) {
                    var it = cur.iterator(.{});
                    while (it.next()) |x| {
                        if (ranges[x].start < side_pos) {
                            pinned.set(x);
                            continue;
                        }
                        if (ranges[x].start == none) by_start.appendAssumeCapacity(@intCast(x));
                        ranges[x].extend(pos);
                    }
                } else {
                    // What ends at the block before, and what starts here (by id, for `by_start`).
                    for (open.masks[0..words_per], cur.masks[0..words_per], 0..) |o, w, wi| {
                        var gone = o & ~w;
                        while (gone != 0) : (gone &= gone - 1) {
                            ranges[wi * @bitSizeOf(usize) + @ctz(gone)].extend(open_end);
                        }
                        var new = w & ~o;
                        while (new != 0) : (new &= new - 1) {
                            const x = wi * @bitSizeOf(usize) + @ctz(new);
                            if (ranges[x].start == none) by_start.appendAssumeCapacity(@intCast(x));
                            ranges[x].extend(pos);
                        }
                    }
                }
                // A point for each statement and each marker, in their order: a marker before the statement `at` is
                // after `at` statements and the markers before it.
                const marks = block.marks.items;
                for (marks, 0..) |m, k| {
                    const at: u32 = pos + m.at + @as(u32, @intCast(k)) + 1;
                    const x = m.local;
                    if (m.live) {
                        // A local of the body that the side code starts again would keep its range in the body.
                        if (cy.Trace and side and ranges[x].start < side_pos) {
                            std.debug.panic("MIR: side block bb{} starts _{} of the body", .{ blk, x });
                        }
                        if (ranges[x].start == none) by_start.appendAssumeCapacity(x);
                        ranges[x].extend(at);
                        cur.set(x);
                    } else {
                        if (!side or ranges[x].start >= side_pos) {
                            if (ranges[x].start == none) by_start.appendAssumeCapacity(x);
                            ranges[x].extend(at);
                        }
                        cur.unset(x);
                    }
                }
                if (scan) |*sc| {
                    for (block.stmts.items) |*stmt| {
                        switch (stmt.kind) {
                            .nop, .breakpoint => {},
                            else => try sc.stmt(stmt),
                        }
                    }
                    try sc.term(&block.term.?);
                }
                pos += @intCast(block.stmts.items.len + marks.len);
                pos += 1;
                term_pos[blk] = pos;
                if (side) {
                    var it = cur.iterator(.{});
                    while (it.next()) |x| {
                        if (ranges[x].start < side_pos) continue;
                        if (ranges[x].start == none) by_start.appendAssumeCapacity(@intCast(x));
                        ranges[x].extend(pos);
                    }
                } else {
                    @memcpy(open.masks[0..words_per], cur.masks[0..words_per]);
                    open_end = pos;
                }
                pos += 1;
                for (body.succs(blk)) |succ| {
                    // The layout has every successor of its blocks (the other entries are of an earlier function).
                    std.debug.assert(!cy.Trace or order_at[succ] != std.math.maxInt(u32));
                    // The ranges assume that the side code does not go back into the body.
                    if (cy.Trace and side and order_at[succ] < main_len) {
                        std.debug.panic("MIR: side block bb{} goes to bb{} of the body", .{ blk, succ });
                    }
                    if (!cur.subsetOf(ins[succ])) {
                        ins[succ].setUnion(cur);
                        if (order_at[succ] <= oi) changed = true;
                    }
                }
            }
            closeRanges(&open, ranges, open_end);
        }

        // Coalescing (`mir_coalesce.zig`): the members of a group take the registers of its lead, a parameter or the
        // member whose range starts first, and the lead's range becomes the hull of theirs.
        const first = body.firstFree();
        const eligible = try take(bool, alloc, &cache.eligible, nl);
        for (eligible, 0..) |*e, x| {
            e.* = if (x == 0)
                false
            else if (x <= body.num_params)
                true
            else if (x < first)
                false
            else
                ranges[x].start != none and ranges[x].start < side_pos and self.sizes[x] > 0;
        }
        // The locals whose storage is live across a call of the body: by the points of the calls, in order.
        cache.call_pos.items.len = 0;
        for (order[0..main_len]) |b| {
            if (body.blocks.items[b].term.?.kind == .call) try cache.call_pos.append(alloc, term_pos[b]);
        }
        cache.across_calls.items.len = 0;
        if (cache.call_pos.items.len > 0) {
            for (ranges[first..], first..) |r, x| {
                if (!eligible[x]) continue;
                const i = std.sort.lowerBound(u32, cache.call_pos.items, r.start, struct {
                    fn cmp(a: u32, b: u32) std.math.Order {
                        return std.math.order(a, b);
                    }
                }.cmp);
                if (i < cache.call_pos.items.len and cache.call_pos.items[i] < r.end) try cache.across_calls.append(alloc, @intCast(x));
            }
        }
        const group = try take(LocalId, alloc, &cache.group, nl);
        try mir_coalesce.coalesce(alloc, .{
            .body = body,
            .order = order,
            .eligible = eligible,
            .sizes = self.sizes,
            .stack_ptrs = self.stack_ptrs,
            .across_calls = cache.across_calls.items,
        }, &cache.coalesce, group);
        const lead = try take(LocalId, alloc, &cache.lead, nl);
        self.lead = lead;
        for (lead, 0..) |*ld, x| ld.* = @intCast(x);
        for (group, 0..) |g, x| {
            if (g >= first and LiveRange.lessThan({}, ranges[x], ranges[lead[g]])) lead[g] = @intCast(x);
        }
        for (group, 0..) |g, x| {
            lead[x] = if (g < first) g else lead[g];
            if (lead[x] != x and lead[x] >= first) ranges[lead[x]].extend(ranges[x].end);
        }
        try self.wantFrameSlots(first, ranges, term_pos);
        const want = self.want;
        const frame_base = try take(u32, alloc, &cache.frame_base, nb);
        @memset(frame_base, none);

        // Linear scan: by start, the lowest registers that no range still running holds. Two locals share registers
        // only when their ranges do not meet, so they are never live at one point of the body, or when they are in
        // one group. In the side code two locals of the body can share them while both may be live, but the side
        // code uses neither (`checkSideUses`).
        var top = base;
        for (ranges[first..]) |r| {
            if (r.start != none) continue;
            // Live at no point: it gets the registers from the base, which it can share with anything.
            if (base + self.sizes[r.local] > emit.max_frame_regs) return self.frameTooLarge(body.locals.items[r.local].node);
            self.regs[r.local] = @intCast(base);
            top = @max(top, base + self.sizes[r.local]);
        }
        if (cy.Trace) {
            self.side_locals = try take(bool, alloc, &cache.side_locals, nl);
            @memset(self.side_locals, false);
            for (by_start.items) |x| {
                if (x >= first) self.side_locals[x] = ranges[x].start >= side_pos;
            }
            if (by_start.items.len > 1) {
                for (by_start.items[0 .. by_start.items.len - 1], by_start.items[1..]) |x, y| {
                    std.debug.assert(LiveRange.lessThan({}, ranges[x], ranges[y]));
                }
            }
        }
        // The leads that take a slot of each call (`want`), by the block of the call.
        const call_first = try take(u32, alloc, &cache.call_first, nb + 1);
        @memset(call_first, 0);
        for (want[first..], first..) |w, x| {
            if (w.call != none_block and lead[x] == x) call_first[w.call + 1] += 1;
        }
        for (1..nb + 1) |b| call_first[b] += call_first[b - 1];
        const call_leads = try take(LocalId, alloc, &cache.call_leads, call_first[nb]);
        {
            const fill = try take(u32, alloc, &cache.call_fill, nb);
            @memcpy(fill, call_first[0..nb]);
            for (want[first..], first..) |w, x| {
                if (w.call == none_block or lead[x] != x) continue;
                call_leads[fill[w.call]] = @intCast(x);
                fill[w.call] += 1;
            }
        }
        // The slots that calls with a placed frame keep for their leads that start later. A local that is live when
        // such a lead starts keeps off the slot, or the lead would not get it.
        const pending = &cache.pending;
        pending.items.len = 0;
        // The ranges still running, by their first register.
        const active = &cache.active;
        active.items.len = 0;
        var pinned_added = false;
        for (by_start.items) |x| {
            if (x < first or lead[x] != x) continue;
            const r = ranges[x];
            if (!pinned_added and r.start >= side_pos) {
                // The first local of the side code: the pinned locals of the body run through all of it.
                pinned_added = true;
                var it = pinned.iterator(.{});
                while (it.next()) |y| {
                    try active.append(alloc, .{ .start = 0, .end = none, .local = lead[y] });
                }
                // The order of ranges with one first register does not matter to the scan below.
                std.sort.pdq(LiveRange, active.items, self.regs, struct {
                    fn lessThan(regs: []const Reg, a: LiveRange, b: LiveRange) bool {
                        return regs[a.local] < regs[b.local];
                    }
                }.lessThan);
            }
            // The ranges that ended, in one pass that keeps the order.
            var kept: usize = 0;
            for (active.items) |o| {
                if (o.end < r.start) continue;
                active.items[kept] = o;
                kept += 1;
            }
            active.items.len = kept;
            kept = 0;
            for (pending.items) |e| {
                if (!LiveRange.lessThan({}, r, ranges[e.local])) continue;
                pending.items[kept] = e;
                kept += 1;
            }
            pending.items.len = kept;
            const size = self.sizes[r.local];
            var reg = base;
            var at: usize = 0;
            const w = want[x];
            var fit = true;
            placed: {
                if (w.call == none_block) break :placed;
                // The frame starts above the locals that may be live at the call, except those that take a slot of
                // the frame. A local that starts later and is live at the call can still end up above the start of
                // the frame. The call then moves the values (`frameStart`).
                if (frame_base[w.call] == none) {
                    // A destination placed already in a slot of a later call (`Want.dest`) starts the frame, when
                    // nothing else live at the call is above it.
                    const dl = self.cache.call_dest.items[w.call];
                    var dest_reg: ?usize = null;
                    var p: usize = base;
                    for (active.items) |o| {
                        if (o.local == dl and want[dl].dest == w.call) {
                            dest_reg = self.regs[dl];
                            continue;
                        }
                        if (o.end >= term_pos[w.call] and want[o.local].call != w.call) p = @max(p, self.regs[o.local] + self.sizes[o.local]);
                    }
                    if (dest_reg) |d| p = if (d >= p) d else @max(p, d + self.sizes[dl]);
                    frame_base[w.call] = @intCast(p);
                    // The slots are kept free only when an argument places the frame, since an argument starts close to
                    // the call. A destination is often a local that starts long before, and keeping the slots free
                    // that long would raise the frames of the locals in between.
                    if (w.dest != w.call) {
                        for (call_leads[call_first[w.call]..call_first[w.call + 1]]) |y| {
                            if (!LiveRange.lessThan({}, r, ranges[y])) continue;
                            try pending.append(alloc, .{ .local = y, .reg = @intCast(p + want[y].off), .call = w.call });
                        }
                    }
                }
                const want_reg = frame_base[w.call] + w.off;
                if (want_reg + size > emit.max_frame_regs) break :placed;
                for (active.items) |o| {
                    const o_reg = self.regs[o.local];
                    if (want_reg < o_reg + self.sizes[o.local] and o_reg < want_reg + size) break :placed;
                }
                if (self.policy.pending_wants) {
                    for (pending.items) |e| {
                        if (e.call == w.call or r.end < ranges[e.local].start) continue;
                        if (want_reg < e.reg + self.sizes[e.local] and e.reg < want_reg + size) break :placed;
                    }
                }
                reg = want_reg;
                fit = false;
            }
            if (fit) {
                fit: while (true) {
                    at = 0;
                    for (active.items) |o| {
                        if (reg + size <= self.regs[o.local]) break;
                        reg = @max(reg, self.regs[o.local] + self.sizes[o.local]);
                        at += 1;
                    }
                    for (pending.items) |e| {
                        if (r.end < ranges[e.local].start) continue;
                        if (reg < e.reg + self.sizes[e.local] and e.reg < reg + size) {
                            reg = e.reg + self.sizes[e.local];
                            continue :fit;
                        }
                    }
                    break;
                }
            }
            if (reg + size > emit.max_frame_regs) return self.frameTooLarge(body.locals.items[r.local].node);
            self.regs[r.local] = @intCast(reg);
            top = @max(top, reg + size);
            // Keep `active` sorted by register.
            var ins_at = at;
            while (ins_at < active.items.len and self.regs[active.items[ins_at].local] < reg) ins_at += 1;
            try active.insert(alloc, ins_at, r);
        }
        for (lead, 0..) |ld, x| {
            if (ld != x) self.regs[x] = self.regs[ld];
        }
        self.top = @intCast(top);
        self.reach(top);
    }

    /// Picks the leads that take a slot of a call's frame (`Want`):
    /// - The destination of a call, when the old value of its group is not needed in the cancel pad and no member's
    ///   address is taken. The callee can write the slot before it is cancelled. It also writes the slot before it
    ///   returns, and code that runs after that, like a destructor, can read or write the local through a pointer
    ///   (`s = f(&s)`).
    /// - An argument whose group is not needed after the call. The callee owns its arguments' registers.
    ///
    /// Only the calls of the body are looked at: the side code keeps its frames above the pinned locals.
    fn wantFrameSlots(self: *Gen, first: LocalId, ranges: []const LiveRange, term_pos: []const u32) !void {
        const c = self.c;
        const alloc = c.alloc;
        const body = self.body;
        const nl = body.locals.items.len;
        const lead = self.lead;
        // The members of each group, from its lead.
        const next = try take(LocalId, alloc, &self.cache.next_member, nl);
        @memset(next, std.math.maxInt(LocalId));
        for (lead, 0..) |ld, x| {
            if (ld == x or ld < first) continue;
            next[x] = next[ld];
            next[ld] = @intCast(x);
        }
        const want = try take(Want, alloc, &self.cache.want, nl);
        self.want = want;
        @memset(want, .{ .call = none_block, .off = 0 });
        const call_dest = try take(LocalId, alloc, &self.cache.call_dest, body.blocks.items.len);
        @memset(call_dest, std.math.maxInt(LocalId));
        const lists = &self.cache.coalesce;
        for (self.order[0..self.main_len]) |b| {
            const term = body.blocks.items[b].term.?;
            if (term.kind != .call) continue;
            const call = term.kind.call;
            const shape = (try self.frameShape(call.callee)) orelse continue;
            if (call.dest) |d| dest: {
                if (d.proj.len != 0) break :dest;
                const ld = lead[d.local];
                if (ld < first or want[ld].call != none_block) break :dest;
                if (self.sizes[d.local] == 0 or self.sizes[d.local] != shape.slot_size) break :dest;
                var m = ld;
                while (m != std.math.maxInt(LocalId)) : (m = next[m]) {
                    if (!lists.covers(m)) break :dest;
                    if (call.cancel == .pad and lists.liveIn(call.cancel.pad, m)) break :dest;
                }
                want[ld] = .{ .call = b, .off = 0, .dest = b };
                call_dest[b] = ld;
            }
            var off = shape.args_off;
            for (call.args) |arg| {
                const size: u32 = @intCast(emit.type_reg_size(body.operandType(arg).?));
                if (size == 0) continue;
                defer off += size;
                const x = switch (arg) {
                    .copy, .move => |p| if (p.proj.len == 0) p.local else continue,
                    .constant => continue,
                };
                const ld = lead[x];
                if (ld < first) continue;
                // A lead that only has the return slot of an earlier call takes this slot instead.
                const old = want[ld];
                if (old.call != none_block and (old.dest != old.call or old.call == b)) continue;
                const live = b: {
                    var m = ld;
                    while (m != std.math.maxInt(LocalId)) : (m = next[m]) {
                        if (lists.liveAfter(body, b, m)) break :b true;
                    }
                    break :b false;
                };
                if (!live) want[ld] = .{ .call = b, .off = off, .dest = old.dest };
            }
        }
        // The scan places a lead in its slot when the lead starts, and the frame of that call starts above the locals
        // then live across the call. Another lead can start later, be live across the call and not go into its frame.
        // The scan can place it above the start of the frame, and the call would then move every value (`frameStart`).
        // Such a call gives up its slots, and its frame starts above everything. An example is
        // `t := a; k := one(); f(.., t, k)` with `k` used after the call.
        // Only the leads that start before that other lead give up their slots. The frame of the call is then placed
        // when the first lead left starts, above the other lead. A lead that gives up the slot of a later call goes
        // back to the return slot of its own call (`Want.dest`), which is checked again.
        // The other leads are the ones after it in `by_start`, up to the point of the call.
        const by_start = self.cache.by_start.items;
        const start_at = try take(u32, alloc, &self.cache.start_at, nl);
        for (by_start, 0..) |x, i| start_at[x] = @intCast(i);
        var again = true;
        while (again) {
            again = false;
            for (want, 0..) |w, x| {
                if (w.call == none_block or lead[x] != x or ranges[x].start == std.math.maxInt(u32)) continue;
                const pos = term_pos[w.call];
                const call = body.blocks.items[w.call].term.?.kind.call;
                for (by_start[start_at[x] + 1 ..]) |y| {
                    const r = ranges[y];
                    if (r.start > pos) break;
                    if (r.end < pos or y < first or lead[y] != y or want[y].call == w.call) continue;
                    if (!self.needsAtCall(y, next, w.call, call.callee, call.args)) continue;
                    for (want, 0..) |*o, z| {
                        if (o.call != w.call or !LiveRange.lessThan({}, ranges[z], r)) continue;
                        if (o.dest != none_block and o.dest != w.call) {
                            o.* = .{ .call = o.dest, .off = 0, .dest = o.dest };
                            again = true;
                        } else {
                            o.* = .{ .call = none_block, .off = 0 };
                        }
                    }
                    break;
                }
            }
        }
    }

    /// Whether the call that ends block `b` reads a member of the group led by `ld`, or the value of a member is known
    /// to be needed after the call. The call's frame cannot cover the registers of the group then (`deadAtCall`).
    /// The analysis covers the locals live across a call (`Input.across_calls`), except those whose address is
    /// taken. Such a local counts as needed after the call only under `Policy.uncovered_needed`.
    fn needsAtCall(self: *Gen, ld: LocalId, next: []const LocalId, b: BlockId, callee: mir.Callee, args: []const mir.Operand) bool {
        const lists = &self.cache.coalesce;
        var m = ld;
        while (m != std.math.maxInt(LocalId)) : (m = next[m]) {
            if ((self.policy.uncovered_needed or lists.covers(m)) and lists.liveAfter(self.body, b, m)) return true;
        }
        const op: ?mir.Operand = switch (callee) {
            .ptr, .func_union, .extern_ptr => |o| o,
            .trait => |t| t.recv,
            else => null,
        };
        if (op) |o| if (operandReads(o, self.lead, ld)) return true;
        for (args) |arg| {
            if (operandReads(arg, self.lead, ld)) return true;
        }
        return false;
    }

    fn frameShape(self: *Gen, callee: mir.Callee) !?FrameShape {
        const ret_t = switch (callee) {
            .func => |f| f.sig.ret,
            .ptr, .extern_ptr => |op| self.body.operandType(op).?.cast(.func_ptr).sig.ret,
            .func_union => |op| self.body.operandType(op).?.cast(.func).sig.ret,
            .trait => |t| t.ret,
            .gen_next, .gen_end, .fiber_resume => return null,
        };
        const slot_size: u32 = @intCast(emit.type_reg_size(try emit.callRetSlotType(self.c, ret_t)));
        const extra: u32 = @intFromBool(callee == .trait or callee == .extern_ptr);
        return .{ .ret_t = ret_t, .slot_size = slot_size, .args_off = slot_size + 4 + extra };
    }

    /// The first register of the frame of the call that ends the block being generated, when the leads that
    /// `wantFrameSlots` gave its slots are in the registers where the call wants them. Every other local that may be
    /// live here must be below the frame, or hold no value that is needed after the call and not be an operand of the
    /// call. An example of the second is a temporary already moved into another, whose storage ends after the call.
    /// Otherwise `null`: the frame starts at the first free register, and the values are moved.
    fn frameStart(self: *Gen, dest: ?mir.Place, callee: mir.Callee, args: []const mir.Operand, shape: FrameShape) ?Reg {
        const b = self.cur_block;
        const first = self.body.firstFree();
        var start: ?usize = null;
        var dest_lead: LocalId = std.math.maxInt(LocalId);
        if (dest) |d| {
            const w = if (d.proj.len == 0) self.want[self.lead[d.local]] else Want{ .call = none_block, .off = 0 };
            if (w.dest == b) {
                start = self.regs[d.local];
                dest_lead = self.lead[d.local];
            }
        }
        if (start == null) {
            for (args) |arg| {
                const x = switch (arg) {
                    .copy, .move => |p| if (p.proj.len == 0) p.local else continue,
                    .constant => continue,
                };
                const w = self.want[self.lead[x]];
                if (w.call != b or self.regs[x] < w.off) continue;
                start = self.regs[x] - w.off;
                break;
            }
        }
        const p = start orelse return null;
        if (p < self.c.cur_proc.reg_end or p + shape.args_off > emit.max_frame_regs) return null;
        var it = self.live.iterator(.{});
        while (it.next()) |x| {
            if (x < first or self.sizes[x] == 0) continue;
            const w = self.want[self.lead[x]];
            if (self.lead[x] == dest_lead) continue;
            if (w.call == b and self.regs[x] == p + w.off) continue;
            if (self.regs[x] + self.sizes[x] <= p) continue;
            if (self.deadAtCall(@intCast(x), callee, args)) continue;
            return null;
        }
        return @intCast(p);
    }

    /// Whether the frame of the call that ends the block being generated can cover the registers of `x`: they hold
    /// nothing that the call needs, and nothing that is needed after it on a normal edge or in its cancel pad.
    fn deadAtCall(self: *Gen, x: LocalId, callee: mir.Callee, args: []const mir.Operand) bool {
        const lists = &self.cache.coalesce;
        if (!lists.covers(x) or lists.liveAfter(self.body, self.cur_block, x)) return false;
        const op: ?mir.Operand = switch (callee) {
            .ptr, .func_union, .extern_ptr => |o| o,
            .trait => |t| t.recv,
            else => null,
        };
        const ld = self.lead[x];
        if (op) |o| if (operandReads(o, self.lead, ld)) return false;
        for (args) |arg| {
            if (operandReads(arg, self.lead, ld)) return false;
        }
        return true;
    }

    /// Checks in trace builds that the locals that may be live at this point of block `b` hold different registers. In
    /// the side code two locals of the body may share registers, since each is live at some of the sites that go
    /// there. The side code uses only the locals that are live at all of those sites (`mir.verify`), and the ranges
    /// in the body keep these apart. `checkSideUses` checks that.
    fn checkLiveRegs(self: *Gen, b: BlockId, side: bool) !void {
        const alloc = self.c.alloc;
        var held: std.ArrayList(LocalId) = .empty;
        defer held.deinit(alloc);
        var it = self.live.iterator(.{});
        while (it.next()) |x| {
            if (x < self.body.firstFree() or self.sizes[x] == 0) continue;
            try held.append(alloc, @intCast(x));
        }
        // By first register, so that only the locals whose ranges reach a local's first register are compared with it:
        // a large literal keeps thousands of locals live.
        std.mem.sort(LocalId, held.items, self, struct {
            fn lt(g: *Gen, a: LocalId, b_: LocalId) bool {
                return g.regs[a] < g.regs[b_];
            }
        }.lt);
        for (held.items, 0..) |x, i| {
            for (held.items[i + 1 ..]) |y| {
                if (self.regs[y] >= self.regs[x] + self.sizes[x]) break;
                if (side and !self.side_locals[x] and !self.side_locals[y]) continue;
                if (self.lead[x] == self.lead[y]) continue;
                const xs = self.regs[x];
                const ys = self.regs[y];
                if (xs < ys + self.sizes[y] and ys < xs + self.sizes[x]) {
                    var buf: std.Io.Writer.Allocating = .init(alloc);
                    defer buf.deinit();
                    mir.write(self.body, &buf.writer) catch {};
                    std.debug.panic("MIR of `{s}`: locals _{} (%{}) and _{} (%{}) share registers where both may be live (bb{})\n{s}", .{
                        if (self.body.func) |f| f.name() else "main", x, xs, y, ys, b, buf.written(),
                    });
                }
            }
        }
    }

    /// Checks in trace builds that no statement of the side block `b`, nor its terminator, uses a local that shares
    /// registers with another local that may be live there.
    fn checkSideUses(self: *Gen, b: BlockId) !void {
        const alloc = self.c.alloc;
        const body = self.body;
        const nl = body.locals.items.len;
        var live = try std.DynamicBitSetUnmanaged.initEmpty(alloc, nl);
        defer live.deinit(alloc);
        var usable = try std.DynamicBitSetUnmanaged.initEmpty(alloc, nl);
        defer usable.deinit(alloc);
        live.setUnion(self.ins[b]);
        const block = &body.blocks.items[b];
        const stmts = block.stmts.items;
        var mi: usize = 0;
        for (0..stmts.len + 1) |si| {
            mi = mir.applyMarks(block.marks.items, mi, si, &live);
            usable.unsetAll();
            usable.setUnion(live);
            const first = body.firstFree();
            for (0..first) |x| usable.set(x);
            var it = live.iterator(.{});
            while (it.next()) |x| {
                if (x < first or self.sizes[x] == 0) continue;
                var it2 = live.iterator(.{});
                while (it2.next()) |y| {
                    if (y == x or y < first or self.sizes[y] == 0 or self.lead[y] == self.lead[x]) continue;
                    if (self.regs[x] < self.regs[y] + self.sizes[y] and self.regs[y] < self.regs[x] + self.sizes[x]) {
                        usable.unset(x);
                        break;
                    }
                }
            }
            const bad = if (si < stmts.len) mir.stmtUseOutside(body, stmts[si], &usable) else mir.termUseOutside(body, block.term.?, &usable);
            if (bad) |l| {
                var buf: std.Io.Writer.Allocating = .init(alloc);
                defer buf.deinit();
                mir.write(body, &buf.writer) catch {};
                for (0..nl) |x| buf.writer.print("_{}: %{} x{} lead _{}\n", .{ x, self.regs[x], self.sizes[x], self.lead[x] }) catch {};
                std.debug.panic("MIR of `{s}`: bb{} stmt {} uses _{}, which shares registers with a local that may be live there\n{s}", .{
                    if (body.func) |f| f.name() else "main", b, si, l, buf.written(),
                });
            }
        }
    }

    /// Returns the error for a frame that does not fit. The caller takes the function's code back and tries the next
    /// `Policy`. After the last policy it reports the error at `node` (`Snapshot`).
    fn frameTooLarge(self: *Gen, node: ?*ast.Node) anyerror {
        self.too_large = node;
        return error.FrameTooLarge;
    }

    /// The first register above the locals whose storage may be live at the point being generated: where scratch
    /// registers and a call frame start. A local that has ended can be overwritten, so a frame is no larger than
    /// its live locals need.
    fn liveTop(self: *Gen) Reg {
        var end: usize = self.c.cur_proc.reg_end;
        var it = self.live.iterator(.{});
        while (it.next()) |x| {
            if (x < self.body.firstFree()) continue;
            end = @max(end, self.regs[x] + self.sizes[x]);
        }
        return @intCast(end);
    }

    /// Records that the frame reaches register `end` (exclusive).
    fn reach(self: *Gen, end: usize) void {
        if (end > self.c.cur_proc.max_regs) self.c.cur_proc.max_regs = @intCast(end);
    }

    fn takeScratch(self: *Gen, size: usize) !Reg {
        if (!self.scratch_set) {
            self.scratch = self.liveTop();
            self.scratch_set = true;
        }
        const reg = self.scratch;
        if (@as(usize, reg) + size > emit.max_frame_regs) return self.frameTooLarge(self.c.curNode);
        self.scratch += @intCast(size);
        self.reach(self.scratch);
        return reg;
    }

    /// The registers of a local.
    fn placeReg(self: *Gen, p: mir.Place) Reg {
        std.debug.assert(p.proj.len == 0);
        return self.regs[p.local];
    }

    const Loc = union(enum) {
        /// The value is in registers from this one.
        reg: Reg,
        /// The value is in memory at `ptr + off`.
        mem: struct { ptr: Reg, off: u16 },
    };

    /// Where the value of a place is. A local keeps a struct in its registers with the struct's memory layout, so a
    /// field that covers whole registers is in registers. Another field of a local is
    /// reached through the local's address, which goes to a scratch register. After a `deref` the place is behind the
    /// pointer: a pointer in registers is used where it is, one in memory is loaded into a scratch register.
    fn locate(self: *Gen, p: mir.Place, node: *ast.Node) !Loc {
        const c = self.c;
        // In registers from `base` at byte `off`, or in memory at `ptr + off`.
        var in_mem = false;
        var base: Reg = self.regs[p.local];
        var off: usize = 0;
        var t = self.body.locals.items[p.local].type;
        for (p.proj) |proj| {
            switch (proj) {
                .field => |f| {
                    off += f.offset;
                    t = f.type;
                },
                .deref => {
                    // A pointer in registers is at the start of a register. On wasm32 it is the low half, and the VM
                    // does not read the upper half. A 4-byte pointer field can also be the upper half (F-156). It is
                    // then loaded through the local's address.
                    if (in_mem) {
                        const ptr = try self.takeScratch(1);
                        try self.pushLoad(ptr, base, @intCast(off), t, node);
                        base = ptr;
                    } else if (off % 8 == 0) {
                        base += @intCast(off / 8);
                    } else {
                        const addr = try self.takeScratch(1);
                        try emit.push_addr(c, addr, base, node);
                        const ptr = try self.takeScratch(1);
                        try emit.push_load(c, ptr, addr, @intCast(off), t, node);
                        base = ptr;
                    }
                    in_mem = true;
                    off = 0;
                    t = t.getRefLikeChild() orelse return error.Unexpected;
                },
                .captured => |cap| {
                    // The first projection of the closure (`mir.verify`): the value is read into a scratch
                    // register. It is one register, a `^T` or a borrow.
                    if (in_mem or off != 0) return error.Unexpected;
                    const reg = try self.takeScratch(1);
                    try c.pushCode(.captured, &.{ reg, base, cap.idx }, node);
                    base = reg;
                    t = cap.type;
                },
                else => return error.Unexpected,
            }
        }
        if (in_mem) return .{ .mem = .{ .ptr = base, .off = @intCast(off) } };
        if (off % 8 == 0 and (p.proj.len == 0 or t.size() % 8 == 0)) {
            return .{ .reg = base + @as(Reg, @intCast(off / 8)) };
        }
        const ptr = try self.takeScratch(1);
        try emit.push_addr(c, ptr, base, node);
        return .{ .mem = .{ .ptr = ptr, .off = @intCast(off) } };
    }

    /// The address of a place: a local's registers, a register-aligned
    /// field of a local, or a pointer plus the field's offset.
    fn genAddressOf(self: *Gen, dst: Reg, p: mir.Place, node: *ast.Node) !void {
        const c = self.c;
        var last_deref: ?usize = null;
        for (p.proj, 0..) |proj, i| {
            if (proj == .deref) last_deref = i;
        }
        // The fields after the last pointer.
        var off: usize = 0;
        const fields_start = if (last_deref) |i| i + 1 else 0;
        for (p.proj[fields_start..]) |proj| switch (proj) {
            .field => |f| off += f.offset,
            else => return error.Unexpected,
        };
        var base: Reg = undefined;
        if (last_deref) |i| {
            // The pointer, as a place of its own.
            const ptr_place = mir.Place{ .local = p.local, .proj = p.proj[0..i] };
            base = try self.operandReg(.{ .copy = ptr_place }, node);
        } else {
            const reg = self.regs[p.local];
            if (off % 8 == 0) {
                try emit.push_addr(c, dst, reg + @as(Reg, @intCast(off / 8)), node);
                return;
            }
            base = try self.takeScratch(1);
            try emit.push_addr(c, base, reg, node);
        }
        if (off == 0) {
            try emit.push_mov(c, dst, base, 1, node);
        } else if (off <= std.math.maxInt(i16)) {
            try c.pushCode(.add_i16, &.{ dst, base, @intCast(off) }, node);
        } else {
            // `add_i16` sign-extends its immediate (N-24).
            const k = try self.takeScratch(1);
            try emit.genConst64_(c, off, k, node);
            try c.pushFCode(.add, &.{ dst, base, k }, node);
        }
    }

    /// The register that holds the operand's value. A constant, or a value in memory, is loaded into a scratch
    /// register.
    fn operandReg(self: *Gen, op: mir.Operand, node: *ast.Node) !Reg {
        switch (op) {
            .copy, .move => |p| switch (try self.locate(p, node)) {
                .reg => |r| return r,
                .mem => |m| {
                    const t = self.body.placeType(p).?;
                    const reg = try self.takeScratch(emit.type_reg_size(t));
                    try self.pushLoad(reg, m.ptr, m.off, t, node);
                    return reg;
                },
            },
            .constant => |k| {
                const reg = try self.takeScratch(1);
                try self.loadConst(reg, k, node);
                return reg;
            },
        }
    }

    /// Loads a constant: `const_16` writes the whole register and `const_32`
    /// only the lower 32 bits, so a 64-bit type takes `const_64` past 16 bits.
    fn loadConst(self: *Gen, dst: Reg, k: mir.Const, node: *ast.Node) !void {
        const c = self.c;
        if (k.type.kind() == .bool) {
            try c.pushCode(if (k.bits != 0) .true else .false, &.{dst}, node);
        } else if (k.type.id() == bt.I64) {
            try emit.genConstInt(c, @bitCast(k.bits), emit.GenValue.initTemp(dst), node);
        } else if (k.bits <= std.math.maxInt(u16)) {
            try c.pushCode(.const_16, &.{ dst, @intCast(k.bits) }, node);
        } else if (k.type.size() <= 4) {
            const pc = c.buf.ops.items.len;
            try c.pushCode(.const_32, &.{ dst, 0, 0 }, node);
            c.buf.setOpArgU32(pc + 2, @truncate(k.bits));
        } else {
            try emit.genConst64_(c, k.bits, dst, node);
        }
    }

    /// Writes the operand's value to `dst`.
    fn moveTo(self: *Gen, dst: Reg, op: mir.Operand, node: *ast.Node) !void {
        switch (op) {
            .copy, .move => |p| {
                const t = self.body.placeType(p).?;
                switch (try self.locate(p, node)) {
                    .reg => |r| try emit.push_mov(self.c, dst, r, @intCast(emit.type_reg_size(t)), node),
                    .mem => |m| try self.pushLoad(dst, m.ptr, m.off, t, node),
                }
            },
            .constant => |k| try self.loadConst(dst, k, node),
        }
    }

    // ------------------------------------------------------------------------------------------- statements

    fn genStmt(self: *Gen, stmt: mir.Stmt) !void {
        switch (stmt.kind) {
            .assign => |a| {
                const pc = self.c.buf.ops.items.len;
                try self.genAssignStmt(self.body.placeType(a.place).?, a.place, a.rvalue, stmt.node);
                self.noteAddr(pc, a.place, a.rvalue);
            },
            .nop => |label| try self.genNop(label, stmt.node),
            .breakpoint => try self.c.pushFCode(.trap_debug, &.{}, stmt.node),
            .retain => |p| {
                const reg = try self.operandReg(.{ .copy = p }, stmt.node);
                try self.c.pushCode(.retain, &.{reg}, stmt.node);
            },
            .intrinsic => |x| try self.genIntrinsic(x.dest, x.kind, x.args, x.text, stmt.node),
        }
    }

    /// `place = rv`, where `rv` makes a value of type `t` (of the size of the place's type).
    fn genAssignStmt(self: *Gen, t: *cy.Type, place: mir.Place, rv: mir.Rvalue, node: *ast.Node) !void {
        if (rv == .undef) return;
        switch (try self.locate(place, node)) {
            .reg => |r| try self.genAssign(t, r, rv, node),
            .mem => |m| {
                // `p.* = v`: the value is made in scratch registers and stored. A local's
                // value is stored from its registers.
                const src = switch (rv) {
                    .use => |op| b: {
                        const size = t.size();
                        if (op == .constant and (size == 8 or size == 1)) {
                            // The constant is loaded after the address is taken back, and not over what it is made of.
                            if (self.takeAddr(.add_mul_i16, m.ptr)) |a| {
                                var reg = try self.takeScratch(1);
                                while (reg == a[2] or reg == a[3]) reg = try self.takeScratch(1);
                                try self.loadConst(reg, op.constant, node);
                                const code: cy.OpCode = if (size == 8) .store_64x else .store_8x;
                                try self.c.pushCode(code, &.{ a[2], a[3], a[4], m.off, reg }, node);
                                return;
                            }
                        }
                        break :b try self.operandReg(op, node);
                    },
                    else => b: {
                        const reg = try self.takeScratch(emit.type_reg_size(t));
                        try self.genAssign(t, reg, rv, node);
                        break :b reg;
                    },
                };
                try self.pushStore(m.ptr, m.off, src, t, node);
            },
        }
    }

    /// A function of `core` that is one instruction (`mir.Intrinsic`). The operands are scalars in registers.
    fn genIntrinsic(self: *Gen, dest: ?mir.Place, kind: mir.Intrinsic, args: []const mir.Operand, text: []const u8,
        node: *ast.Node) !void {
        const c = self.c;
        var regs: [2]Reg = undefined;
        for (args[0..@min(args.len, 2)], 0..) |arg, i| regs[i] = try self.operandReg(arg, node);
        switch (kind) {
            .dtor_str => if (self.takeAddr(.addr, regs[0])) |a| {
                try c.pushCode(.dtor_str_l, &.{a[2]}, node);
            } else {
                try c.pushCode(.dtor_str, &.{regs[0]}, node);
            },
            // The lowering gives these a local (`lowerInto` sends a result for a projected place through one).
            .cmp_str => try c.pushCode(.cmp_str, &.{ self.placeReg(dest.?), regs[0], regs[1] }, node),
            .copy_str => if (self.takeAddr(.addr, regs[0])) |a| {
                try c.pushCode(.copy_str_l, &.{ self.placeReg(dest.?), a[2] }, node);
            } else {
                try c.pushCode(.copy_str, &.{ self.placeReg(dest.?), regs[0] }, node);
            },
            .retain => try c.pushCode(.retain, &.{regs[0]}, node),
            .release_only => {
                const reg = if (dest) |d| self.placeReg(d) else try self.takeScratch(1);
                try c.pushCode(.release_only, &.{ reg, regs[0] }, node);
            },
            .free_object => try c.pushCode(.free_object, &.{ regs[0], regs[1] }, node),
            .borrow_mark, .borrow_mark_dyn => {
                const what = try c.buf.getOrPushConstString(text[0..@min(text.len, emit.max_str_literal_len)]);
                const reg = self.placeReg(dest.?);
                if (kind == .borrow_mark) {
                    try c.pushFCode(.borrow_mark, &.{ reg, regs[0], regs[1], @intCast(args[2].constant.bits), 0, 0, 0, 0 }, node);
                } else {
                    try c.pushFCode(.borrow_mark_dyn, &.{ reg, regs[0], 0, 0, 0, 0 }, node);
                }
                const bits = (@as(u64, @intFromPtr(what.slice.ptr)) & 0xffffffffffff) | (@as(u64, what.slice.len) << 48);
                c.buf.setOpArgU64(c.buf.ops.items.len - 4, bits);
            },
            .borrow_end => try c.pushCode(.borrow_end, &.{regs[0]}, node),
            .borrow_check => {
                const what = try c.buf.getOrPushConstString(text[0..@min(text.len, emit.max_str_literal_len)]);
                try c.pushFCode(.borrow_check, &.{ regs[0], regs[1], 0, 0, 0, 0 }, node);
                const bits = (@as(u64, @intFromPtr(what.slice.ptr)) & 0xffffffffffff) | (@as(u64, what.slice.len) << 48);
                c.buf.setOpArgU64(c.buf.ops.items.len - 4, bits);
            },
            .str_len => try c.pushCode(.str_len, &.{ self.placeReg(dest.?), regs[0] }, node),
            .str_byte => {
                // Only for the bounds check when the byte is not used. It can panic, so it has a debug sym in every
                // build.
                const reg = if (dest) |d| self.placeReg(d) else try self.takeScratch(1);
                try c.pushFCode(.str_byte, &.{ reg, regs[0], regs[1] }, node);
            },
            .str_order => try c.pushCode(.str_order, &.{ self.placeReg(dest.?), regs[0], regs[1] }, node),
        }
    }

    /// The number of assignments right after `stmts[i]` that only pass its value on: `b = move a` or
    /// `b = bitcast move a` of a temporary `a`, with `b` as large as `a`. The value is made in the last one's place:
    /// a `bitcast` keeps the bits, so no copy is needed. A moved temporary
    /// is not read again, and the value is made by one instruction, or by `genInit`, which reads every operand
    /// before it writes, so the place can also be an operand.
    fn forwardLen(self: *Gen, stmts: []const mir.Stmt, i: usize) usize {
        const locals = self.body.locals.items;
        var cur = switch (stmts[i].kind) {
            .assign => |a| a.place,
            else => return 0,
        };
        var n: usize = 0;
        while (i + n + 1 < stmts.len) {
            if (cur.proj.len != 0 or locals[cur.local].kind != .temp) break;
            const next = switch (stmts[i + n + 1].kind) {
                .assign => |a| a,
                else => break,
            };
            const op = switch (next.rvalue) {
                .use => |op| op,
                .cast => |x| if (x.op == .bitcast) x.operand else break,
                else => break,
            };
            if (op != .move or op.move.proj.len != 0 or op.move.local != cur.local) break;
            if (locals[cur.local].type.size() != self.body.placeType(next.place).?.size()) break;
            n += 1;
            cur = next.place;
        }
        return n;
    }

    /// Remembers the address that `place = rv` made with the code from `start`, when it is read once (`last_addr`).
    /// A move between locals that share a register makes no code, and passes the address on.
    fn noteAddr(self: *Gen, start: usize, place: mir.Place, rv: mir.Rvalue) void {
        const ops = self.c.buf.ops.items;
        if (rv == .offset or rv == .borrow) self.last_addr = null;
        var pc = start;
        const code: cy.OpCode = switch (rv) {
            // The instructions before it only put the operands in registers.
            .offset => b: {
                pc = ops.len - 5;
                break :b .add_mul_i16;
            },
            .borrow => .addr,
            else => {
                const last = self.last_addr orelse return;
                if (place.proj.len == 0 and self.regs[place.local] == last.reg and self.reads[place.local] != 1) self.last_addr = null;
                return;
            },
        };
        if (place.proj.len != 0 or self.reads[place.local] != 1 or pc >= ops.len) return;
        if (ops[pc].opcode() != code or pc + cy.bytecode.getInstLenAt(ops.ptr + pc) != ops.len) return;
        self.last_addr = .{ .pc = @intCast(pc), .reg = self.regs[place.local] };
    }

    /// Takes back the instruction `code` when it is the last one and made the address in `reg`, which nothing else
    /// reads. Returns the instruction, whose operands are still in their registers.
    fn takeAddr(self: *Gen, code: cy.OpCode, reg: Reg) ?[5]u16 {
        const last = self.last_addr orelse return null;
        const buf = &self.c.buf;
        const pc = last.pc;
        if (last.reg != reg or buf.ops.items[pc].opcode() != code) return null;
        const len = cy.bytecode.getInstLenAt(buf.ops.items.ptr + pc);
        if (pc + len != buf.ops.items.len) return null;
        var res: [5]u16 = undefined;
        for (buf.ops.items[pc..], res[0..len]) |x, *y| y.* = x.val;
        self.takeBack(pc);
        self.block_pc[self.cur_block] = @min(self.block_pc[self.cur_block], pc);
        self.last_addr = null;
        return res;
    }

    /// Removes the last instruction, which starts at `pc`, with what the tables say about it.
    fn takeBack(self: *Gen, pc: u32) void {
        const buf = &self.c.buf;
        buf.ops.items.len = pc;
        if (cy.bytecode.RecordOpcodes) buf.opcodes.items.len -= 1;
        const syms = &buf.debugTable;
        while (syms.items.len > 0 and syms.items[syms.items.len - 1].pc >= pc) syms.items.len -= 1;
        // The instruction can come from an inline site that ended after it, or from the block before. Nothing jumps to
        // the blocks in between.
        const entries = buf.inline_sites.items;
        var i = entries.len;
        while (i > 0) {
            i -= 1;
            // The pieces that are not inside another one do not overlap, so only the last of them can reach `pc`.
            const last_piece = entries[i].start < pc and entries[i].parent == cy.NullId;
            entries[i].start = @min(entries[i].start, pc);
            entries[i].end = @min(entries[i].end, pc);
            if (last_piece) break;
        }
    }

    /// `bc_emit.push_load`. A load through the address of an element takes in the instruction that made the address.
    fn pushLoad(self: *Gen, dst: Reg, ptr: Reg, off: u16, t: *cy.Type, node: *ast.Node) !void {
        const size = t.size();
        if (size == 8 or size == 1) {
            if (self.takeAddr(.add_mul_i16, ptr)) |a| {
                try self.c.pushCode(if (size == 8) .load_64x else .load_8x, &.{ dst, a[2], a[3], a[4], off }, node);
                return;
            }
        }
        try emit.push_load(self.c, dst, ptr, off, t, node);
    }

    /// `bc_emit.push_store`, like `pushLoad`.
    fn pushStore(self: *Gen, ptr: Reg, off: u16, src: Reg, t: *cy.Type, node: *ast.Node) !void {
        const size = t.size();
        if (size == 8 or size == 1) {
            if (self.takeAddr(.add_mul_i16, ptr)) |a| {
                try self.c.pushCode(if (size == 8) .store_64x else .store_8x, &.{ a[2], a[3], a[4], off, src }, node);
                return;
            }
        }
        try emit.push_store(self.c, ptr, off, src, t, node);
    }

    fn genNop(self: *Gen, label: []const u8, node: *ast.Node) !void {
        // The labels are for the dumps of a trace build. The instruction would run in a release build too.
        if (!cy.Trace) return;
        try emit.pushNopLabel(self.c, label, node);
    }

    fn genAssign(self: *Gen, dst_t: *cy.Type, dst: Reg, rv: mir.Rvalue, node: *ast.Node) !void {
        const c = self.c;
        const body = self.body;
        switch (rv) {
            .use => |op| try self.moveTo(dst, op, node),
            .binop => |b| try self.genBinop(dst, b.op, b.left, b.right, body.operandType(b.left).?, dst_t, node),
            .offset => |o| {
                const base = try self.operandReg(o.base, node);
                const index = try self.operandReg(o.index, node);
                try c.pushCode(.add_mul_i16, &.{ dst, base, index, o.scale }, node);
            },
            .unop => |u| {
                const t = body.operandType(u.operand).?;
                const src = try self.operandReg(u.operand, node);
                switch (u.op) {
                    .neg => {
                        if (emit.ovfBits(dst_t)) |bits| {
                            try c.pushFCode(.neg_ovf, &.{ dst, src, bits }, node);
                        } else {
                            try emit.pushInlineUnExpr(c, .neg, dst, src, node);
                        }
                    },
                    .not => try emit.pushInlineUnExpr(c, .not, dst, src, node),
                    .fneg => try emit.pushInlineUnExpr(c, if (t.id() == bt.F64) .fneg else .fneg32, dst, src, node),
                    .fabs => try c.pushCode(if (t.id() == bt.F64) .fabs else .f32abs, &.{ dst, src }, node),
                    .is_zero => try emit.push_is_zero(c, dst, src, t, node),
                    .lnot => try c.pushCode(.lnot, &.{ dst, src }, node),
                }
            },
            .compare => |cmp| try self.genCompare(dst, cmp.cond, cmp.left, cmp.right, node),
            .aggregate => |ag| if (ag.box != null) {
                try self.genInitBox(ag.type, dst, ag.operands, node);
            } else switch (ag.kind) {
                .init, .init_case => try self.genInit(dst_t, dst, ag.operands, node),
                .init_zero => {
                    const ptr = try self.takeScratch(1);
                    try emit.push_addr(c, ptr, dst, node);
                    try emit.push_zero_range(c, ptr, 0, dst_t.size(), node);
                },
            },
            .borrow => |b| try self.genAddressOf(dst, b.place, node),
            .string => |str| {
                if (str.type.id() == bt.Str) {
                    try emit.pushConstString(c, str.str, dst, node);
                } else {
                    try emit.pushConstStrZPtr(c, str.str, dst, node);
                }
            },
            .lift => |l| {
                // The value is read before the box is made, so `dst` can hold the operand.
                const child_t = body.operandType(l.operand).?;
                const src = try self.operandReg(l.operand, node);
                const box = try self.takeScratch(1);
                // A `Func` object is its own heap object with the type id of `Func`, so a box of one is marked with
                // `^Func`: `@deinitObject[^Func]` releases the `Func` inside (N-109, `types.boxMarkedByRef`).
                const box_t = if (cy.types.boxMarkedByRef(child_t)) l.type else child_t;
                try emit.push_new(c, box, box_t, @intCast(child_t.size()), node);
                try emit.push_store(c, box, 0, src, child_t, node);
                try emit.push_mov(c, dst, box, 1, node);
            },
            .cast => |x| {
                const from_t = body.operandType(x.operand).?;
                switch (x.op) {
                    .trunc, .bitcast => try self.moveTo(dst, x.operand, node),
                    .sext, .zext => {
                        const src = try self.operandReg(x.operand, node);
                        const bits: u8 = @intCast(widenBits(from_t));
                        if (x.op == .sext) {
                            try emit.push_sext(c, dst, src, bits, node);
                        } else {
                            try emit.push_zext(c, dst, src, bits, node);
                        }
                    },
                    .f2i => {
                        const src = try self.operandReg(x.operand, node);
                        try c.pushFCode(if (from_t.id() == bt.F64) .f2i else .f32_2i, &.{ dst, src }, node);
                    },
                    .i2f => {
                        const src = try self.operandReg(x.operand, node);
                        // The upper bits of a narrow int register are undefined.
                        switch (from_t.kind()) {
                            .int => {
                                const bits = from_t.cast(.int).bits;
                                if (bits < 64) try emit.push_sext(c, src, src, @intCast(bits), node);
                            },
                            .raw => {
                                const bits = from_t.cast(.raw).bits;
                                if (bits < 64) try emit.push_zext(c, src, src, @intCast(bits), node);
                            },
                            else => {},
                        }
                        const unsigned = from_t.kind() == .raw and from_t.cast(.raw).bits == 64;
                        const to_f64 = x.to.id() == bt.F64;
                        const op: cy.OpCode = if (unsigned) (if (to_f64) .u2f else .u2f32) else (if (to_f64) .i2f else .i2f32);
                        try c.pushCode(op, &.{ dst, src }, node);
                    },
                    .unwrap_nz => {
                        const src = try self.operandReg(x.operand, node);
                        try c.pushFCode(.unwrap_nz, &.{ dst, src }, node);
                    },
                    .cast => return error.Unexpected,
                }
            },
            .unwrap_addr => |u| {
                const src = try self.operandReg(u.operand, node);
                try c.pushFCode(.unwrap_addr, &.{ dst, src, u.tag, 8 }, node);
            },
            .undef => {},
            .func_ptr => |f| {
                if (f.func.type == .userLambda) _ = try emit.ensureFunc(c.compiler, f.func);
                try emit.gen_funcptr2(c, dst, f.func, node);
            },
            .closure => |cl| try self.genClosure(dst, cl.func, cl.captures, cl.type, cl.pinned, node),
            .global_addr => |g| try emit.pushGlobalAddr(c, dst, g.sym, node),
            .trait_obj => |t| {
                // A trait object: `dst` gets the vtable, `dst + 1` the receiver.
                const src = try self.operandReg(t.operand, node);
                const key = emit.VtableKey{ .type = t.impl_t.id(), .trait = t.generic_t.base.id() };
                const vtable_idx = c.compiler.gen_vtables.get(key) orelse return error.Unexpected;
                try c.pushFCode(.trait, &.{ dst, src, @intCast(t.type.id()), @intCast(vtable_idx) }, node);
            },
            .func_union => |f| {
                // A function pointer boxed as a function union.
                const src = try self.operandReg(f.operand, node);
                try c.pushFCode(.fn_union, &.{ dst, src, @intCast(f.type.id()) }, node);
            },
        }
    }

    /// A lambda: the closure reads each captured value from its register when it is made. A `move`
    /// operand is a new `^T` that the closure takes over (`Heap.owned_capture_bit`).
    fn genClosure(self: *Gen, dst: Reg, func: *cy.Func, captures: []const mir.Operand, t: *cy.Type, pinned: bool, node: *ast.Node) !void {
        const c = self.c;
        _ = try emit.ensureFunc(c.compiler, func);
        const regs = try c.alloc.alloc(u16, captures.len);
        defer c.alloc.free(regs);
        for (captures, regs) |op, *r| {
            const reg = try self.operandReg(op, node);
            try emit.checkCaptureReg(c, reg, node);
            r.* = if (op == .move) reg | cy.heap.owned_capture_bit else reg;
        }
        const start = c.buf.ops.items.len;
        const len_data: u16 = @as(u16, @intCast(captures.len)) | (@as(u16, @intFromBool(pinned)) << 15);
        // Allocates, so it can panic with `OutOfMemory`: the trace needs its debug sym.
        try c.pushFCodeExt(.closure, &.{ dst, @intCast(t.id()), 0, 0, 0, len_data }, captures.len, node);
        try c.relocations.append(c.alloc, .{ .kind = .func, .pc = start + 3, .data = .{ .func = func } });
        for (regs, 0..) |r, i| c.buf.ops.items[start + 7 + i].val = r;
    }

    /// Generates the `lift` of an `init`: the operands are read, then the box is made and the fields are stored into
    /// it. A box made first would leak when a cancel comes while a field is computed (N-67).
    fn genInitBox(self: *Gen, t: *cy.Type, dst: Reg, ops: []const mir.Operand, node: *ast.Node) !void {
        const c = self.c;
        const fields = try self.initFields(t, ops);
        const regs = try c.alloc.alloc(Reg, ops.len);
        defer c.alloc.free(regs);
        for (ops, regs) |op, *r| r.* = try self.operandReg(op, node);
        const box = try self.takeScratch(1);
        try emit.push_new(c, box, t, @intCast(t.size()), node);
        try emit.push_struct_init_to(c, box, t.size(), fields, regs, node);
        try emit.push_mov(c, dst, box, 1, node);
    }

    /// The fields that the operands of an `init` go to. Valid until the next call.
    fn initFields(self: *Gen, t: *cy.Type, ops: []const mir.Operand) ![]const cy.types.Field {
        const alloc = self.c.alloc;
        const buf = &self.init_fields;
        buf.clearRetainingCapacity();
        // A struct with no size (`^Add{}` in a box): nothing to write.
        if (t.size() == 0) return buf.items;
        switch (t.kind()) {
            .struct_t => return t.cast(.struct_t).fields(),
            // The tag, then the payload of the case at 8.
            .option, .result, .choice => {
                try buf.append(alloc, t.fields().?[0]);
                if (ops.len > 1) {
                    try buf.append(alloc, .{ .sym = undefined, .type = self.body.operandType(ops[1]).?, .offset = 8 });
                }
            },
            // A C union: the case at 0. The rest of the union is zeroed with the gaps. A case with no size has no
            // operand (`init_zero`): the whole union is a gap.
            .c_union => if (ops.len > 0) {
                try buf.append(alloc, .{ .sym = undefined, .type = self.body.operandType(ops[0]).?, .offset = 0 });
            },
            // The elements in order. The rest of the vector is zeroed with the gaps.
            .vector => {
                const elem_t = t.cast(.vector).elem_t;
                for (0..ops.len) |i| {
                    try buf.append(alloc, .{ .sym = undefined, .type = elem_t, .offset = @intCast(elem_t.size() * i) });
                }
            },
            // `[..N]T`: the length, then the elements from 8. The rest is zeroed with the gaps.
            .partial_vector => {
                const elem_t = t.cast(.partial_vector).elem_t;
                try buf.append(alloc, .{ .sym = undefined, .type = self.body.operandType(ops[0]).?, .offset = 0 });
                for (1..ops.len) |i| {
                    try buf.append(alloc, .{ .sym = undefined, .type = elem_t, .offset = @intCast(8 + elem_t.size() * (i - 1)) });
                }
            },
            else => return error.Unexpected,
        }
        return buf.items;
    }

    /// Generates an `init` into the registers from `dst`. It reads every operand before it writes a field, since an
    /// operand can be in the destination (`s = {x: s.y, y: s.x}`). Fields that cover whole registers are moved there.
    /// Otherwise the fields are stored through the address of `dst` with the gaps zeroed.
    fn genInit(self: *Gen, t: *cy.Type, dst: Reg, ops: []const mir.Operand, node: *ast.Node) !void {
        const c = self.c;
        const fields = try self.initFields(t, ops);
        const dst_end = @as(usize, dst) + emit.type_reg_size(t);
        const regs = try c.alloc.alloc(Reg, ops.len);
        defer c.alloc.free(regs);

        var whole = true;
        var covered: usize = 0;
        for (fields) |f| {
            const size = f.type.size();
            if (size == 0 or size % 8 != 0 or f.offset % 8 != 0) whole = false;
            covered += size;
        }
        if (covered != t.size()) whole = false;

        for (ops, regs, 0..) |op, *r, i| {
            if (op == .constant) {
                // A `void` field has nothing to write (`emit.push_store` of size 0).
                if (op.constant.type.size() == 0) {
                    r.* = 0;
                    continue;
                }
                // Written straight to its field when the fields are in registers.
                if (!whole) {
                    r.* = try self.takeScratch(1);
                    try self.loadConst(r.*, op.constant, node);
                }
                continue;
            }
            var reg = try self.operandReg(op, node);
            const size = emit.type_reg_size(self.body.operandType(op).?);
            // A field already in its place (the coalescing gave the operand the field's registers) is not moved,
            // and no other field is written over it.
            const in_place = whole and reg == dst + fields[i].offset / 8;
            if (!in_place and reg < dst_end and reg + size > dst) {
                const tmp = try self.takeScratch(size);
                try emit.push_mov(c, tmp, reg, @intCast(size), node);
                reg = tmp;
            }
            r.* = reg;
        }

        if (whole) {
            for (fields, ops, regs) |f, op, r| {
                const fdst = dst + @as(Reg, @intCast(f.offset / 8));
                if (op == .constant) {
                    try self.loadConst(fdst, op.constant, node);
                } else {
                    try emit.push_mov(c, fdst, r, @intCast(emit.type_reg_size(f.type)), node);
                }
            }
            return;
        }
        const ptr = try self.takeScratch(1);
        try emit.push_addr(c, ptr, dst, node);
        try emit.push_struct_init_to(c, ptr, t.size(), fields, regs, node);
    }

    /// `t` is the type of the left operand, `res_t` the type of the result. The result type
    /// decides overflow checks and the float width, the operand type the width of the extensions.
    fn genBinop(self: *Gen, dst: Reg, op_: mir.BinOp, left_: mir.Operand, right_: mir.Operand, t: *cy.Type, res_t: *cy.Type, node: *ast.Node) !void {
        const c = self.c;
        var op = op_;
        var left = left_;
        var right = right_;
        switch (op) {
            .add, .wadd, .imul => if (left == .constant and right != .constant) std.mem.swap(mir.Operand, &left, &right),
            // `a - k` is `a + -k`, and overflows for the same `a`.
            .sub, .wsub => if (right == .constant and right.constant.type.size() == 8) {
                const k: i64 = @bitCast(right.constant.bits);
                if (k > -std.math.maxInt(i16) and k <= std.math.maxInt(i16)) {
                    op = if (op == .sub) .add else .wadd;
                    right.constant.bits = @bitCast(-k);
                }
            },
            else => {},
        }
        const ovf_bits = emit.ovfBits(res_t);
        // `a + k` with a small constant is one `add_i16`, `a && k` one `and_64`. Only for a 64-bit constant
        // (`const64`): the immediate is not extended from a narrower width.
        if (right == .constant and right.constant.type.size() == 8) {
            const k = right.constant.bits;
            switch (op) {
                .add, .wadd => {
                    const ki: i64 = @bitCast(k);
                    if (ki >= std.math.minInt(i16) and ki <= std.math.maxInt(i16)) {
                        const l = try self.operandReg(left, node);
                        const imm: i16 = @intCast(ki);
                        if (op == .add and ovf_bits != null) {
                            try c.pushFCode(.add_i16_ovf, &.{ dst, l, @bitCast(imm), ovf_bits.? }, node);
                        } else {
                            if (dst == l and imm == 1) self.last_inc = @intCast(c.buf.ops.items.len);
                            try c.pushCode(.add_i16, &.{ dst, l, @bitCast(imm) }, node);
                        }
                        return;
                    }
                },
                .and_ => {
                    const l = try self.operandReg(left, node);
                    const pc = c.buf.len();
                    try c.pushCode(.and_64, &.{ dst, l, 0, 0, 0, 0 }, node);
                    c.buf.setOpArgU64(pc + 3, k);
                    return;
                },
                .imul => if (ovf_bits) |bits| {
                    const ki: i64 = @bitCast(k);
                    if (ki >= std.math.minInt(i16) and ki <= std.math.maxInt(i16)) {
                        const l = try self.operandReg(left, node);
                        try c.pushFCode(.mul_i16_ovf, &.{ dst, l, @truncate(k), bits }, node);
                        return;
                    }
                },
                .idiv, .imod => {
                    const ki: i64 = @bitCast(k);
                    if (intBits(t) == 64 and ki != 0 and ki != -1 and ki >= std.math.minInt(i16) and ki <= std.math.maxInt(i16)) {
                        const l = try self.operandReg(left, node);
                        try c.pushCode(if (op == .idiv) .idiv_k else .imod_k, &.{ dst, l, @truncate(k) }, node);
                        return;
                    }
                },
                .lsl, .lsr => if (intBits(t) == 64 and k < 64) {
                    const l = try self.operandReg(left, node);
                    try c.pushCode(if (op == .lsl) .lsl_k else .lsr_k, &.{ dst, l, @intCast(k) }, node);
                    return;
                },
                else => {},
            }
        }

        const l = try self.operandReg(left, node);
        const r = try self.operandReg(right, node);
        const f64_ = res_t.id() == bt.F64;
        switch (op) {
            .add, .sub, .imul => {
                const code: cy.OpCode, const ovf: cy.OpCode = switch (op) {
                    .add => .{ .add, .add_ovf },
                    .sub => .{ .sub, .sub_ovf },
                    else => .{ .imul, .mul_ovf },
                };
                if (ovf_bits) |bits| {
                    try c.pushFCode(ovf, &.{ dst, l, r, bits }, node);
                } else {
                    try self.bin(code, dst, l, r, node);
                }
            },
            .wadd => try self.bin(.add, dst, l, r, node),
            .wsub => try self.bin(.sub, dst, l, r, node),
            .mul => try self.bin(.mul, dst, l, r, node),
            .div => try self.widthBin(.div, false, dst, l, r, t, node),
            .mod => try self.widthBin(.mod, false, dst, l, r, t, node),
            .imod => try self.widthBin(.imod, true, dst, l, r, t, node),
            .lsl => try self.widthBin(.lsl, false, dst, l, r, t, node),
            .lsr => try self.widthBin(.lsr, false, dst, l, r, t, node),
            .idiv => {
                const bits: u16 = @intCast(t.cast(.int).bits);
                if (bits < 64) {
                    try emit.push_sext(c, l, l, @intCast(bits), node);
                    try emit.push_sext(c, r, r, @intCast(bits), node);
                }
                try c.pushFCode(.idiv, &.{ dst, l, r, bits }, node);
            },
            .asr => try c.pushCode(.asr, &.{ dst, l, r, @intCast(res_t.cast(.int).bits) }, node),
            .and_ => try self.bin(.and_, dst, l, r, node),
            .or_ => try self.bin(.or_, dst, l, r, node),
            .xor => try self.bin(.xor, dst, l, r, node),
            .pow => try self.bin(.pow, dst, l, r, node),
            .fadd => try self.bin(if (f64_) .fadd else .fadd32, dst, l, r, node),
            .fsub => try self.bin(if (f64_) .fsub else .fsub32, dst, l, r, node),
            .fmul => try self.bin(if (f64_) .fmul else .fmul32, dst, l, r, node),
            .fdiv => try self.bin(if (f64_) .fdiv else .fdiv32, dst, l, r, node),
            .fmod => try self.bin(if (f64_) .fmod else .fmod32, dst, l, r, node),
        }
    }

    fn bin(self: *Gen, code: cy.OpCode, dst: Reg, l: Reg, r: Reg, node: *ast.Node) !void {
        try self.c.pushFCode(code, &.{ dst, l, r }, node);
    }

    /// A binary operator of a narrow int: the operands are extended in place from the int's width first.
    fn widthBin(self: *Gen, code: cy.OpCode, signed: bool, dst: Reg, l: Reg, r: Reg, t: *cy.Type, node: *ast.Node) !void {
        const c = self.c;
        const bits = switch (t.kind()) {
            .int, .raw => intBits(t),
            else => 64,
        };
        if (bits < 64) {
            if (signed) {
                try emit.push_sext(c, l, l, @intCast(bits), node);
                try emit.push_sext(c, r, r, @intCast(bits), node);
            } else {
                try emit.push_zext(c, l, l, @intCast(bits), node);
                try emit.push_zext(c, r, r, @intCast(bits), node);
            }
        }
        try self.bin(code, dst, l, r, node);
    }

    /// A comparison of two operands of one type into a `bool`: `<` · `<=` · `>` · `>=` of numbers and pointers, and
    /// `==` · `!=` of the types that `emit.pushCmp` compares.
    fn genCompare(self: *Gen, dst: Reg, cond_: ir.Condition, left: mir.Operand, right: mir.Operand, node: *ast.Node) !void {
        var cond = cond_;
        const c = self.c;
        const t = self.body.operandType(left).?;
        const l = try self.operandReg(left, node);
        const r = try self.operandReg(right, node);
        switch (cond) {
            .eq, .ne => {
                try emit.pushCmp(c, t, dst, l, r, node);
                if (cond == .ne) try c.pushFCode(.lnot, &.{ dst, dst }, node);
                return;
            },
            else => {},
        }
        if (t.kind() == .float) {
            const f64_ = t.id() == bt.F64;
            const code: cy.OpCode = switch (cond) {
                .lt => if (f64_) .flt else .flt32,
                .le => if (f64_) .fle else .fle32,
                .gt => if (f64_) .fgt else .fgt32,
                .ge => if (f64_) .fge else .fge32,
                else => return error.Unexpected,
            };
            try c.pushCode(code, &.{ dst, l, r }, node);
            return;
        }
        const bits = intBits(t);
        if (bits < 64) {
            if (cond.isUnsigned()) {
                try emit.push_zext(c, l, l, @intCast(bits), node);
                try emit.push_zext(c, r, r, @intCast(bits), node);
            } else {
                try emit.push_sext(c, l, l, @intCast(bits), node);
                try emit.push_sext(c, r, r, @intCast(bits), node);
            }
        }
        const code: cy.OpCode = switch (cond) {
            .ult => .ult,
            .lt => .lt,
            .ule => .ule,
            .le => .le,
            .ugt => .ugt,
            .gt => .gt,
            .uge => .uge,
            .ge => .ge,
            else => return error.Unexpected,
        };
        try c.pushCode(code, &.{ dst, l, r }, node);
    }

    // ------------------------------------------------------------------------------------------- terminators

    /// `cond` is the condition of a `switch_` when `genStmts` returned one.
    fn genTerm(self: *Gen, term: mir.Terminator, cond_: ?Cond, next: ?BlockId) !void {
        const c = self.c;
        const node = term.node;
        switch (term.kind) {
            .goto => |b| if (self.canCopyHead(b)) {
                try self.genHeadCopy(b, term, next);
            } else {
                try self.jumpTo(b, next, node);
            },
            .switch_ => |s| {
                if (s.cases.len != 1) return error.Unexpected;
                const case = s.cases[0];
                const cond = cond_ orelse Cond{ .reg = try self.operandReg(s.discr, node) };
                // A bool: `jump_t` · `jump_f`. The block after this one is reached by falling through.
                if (next == case.target) {
                    try self.condJump(cond, case.value == 0, s.otherwise, node);
                } else {
                    try self.condJump(cond, case.value != 0, case.target, node);
                    try self.jumpTo(s.otherwise, next, node);
                }
            },
            // A cancel pad returns like the end of the function.
            // The main block ends the program.
            .return_, .cancel_return => if (self.body.kind == .main) {
                try c.pushCode(.end, &.{}, node);
            } else {
                try emit.push_ret(c, c.cur_proc.ret_size, node);
            },
            .unreachable_ => try c.pushFCode(.trap, &.{}, node),
            .call => |call| {
                const pc = try self.genCall(call.dest, call.callee, call.args, node);
                if (call.cancel != .none) {
                    try self.cancel_sites.append(c.alloc, .{ .pc = pc, .cancel = call.cancel });
                }
                // A call that does not return needs no way on.
                if (!mir_flow.neverReturns(call.callee)) {
                    try self.jumpTo(call.next, next, node);
                } else if (next != call.next) {
                    // A host function can return by mistake. The code of another block follows.
                    try c.pushFCode(.trap, &.{}, node);
                }
            },
            .drop => |d| {
                const pc = try self.genDrop(d.place, d.optional, d.deinit, node);
                if (d.cancel != .none) {
                    try self.cancel_sites.append(c.alloc, .{ .pc = pc, .cancel = d.cancel });
                }
                try self.jumpTo(d.next, next, node);
            },
            // The start of a generator ends: `ret_gen`. The deinit code starts right after the instruction (the
            // layout puts it there) and the first `next` goes on at the resume offset.
            .return_gen => |r| {
                const pc = c.buf.ops.items.len;
                const box_t = r.gen_t.cast(.pointer).child_t;
                const reg_size = @max(r.gen_t.reg_size(), r.next_t.reg_size());
                // The frame end is patched with the frame size (`emit.endFunc`).
                std.debug.assert(c.cur_proc.ret_gen_pc == null);
                c.cur_proc.ret_gen_pc = pc;
                try c.pushFCode(.ret_gen, &.{ @intCast(box_t.id()), @intCast(reg_size), c.cur_proc.reg_end, 0 }, node);
                try self.genResume(pc, 4, .resume_gen, r.resume_, r.deinit, next, node);
            },
            // `await`: the fiber's pc is the `await` itself, which runs again at a resume and reads the
            // future's register again.
            .suspend_ => |s| if (s.kind == .await_) {
                const reg = try self.operandReg(s.value orelse return error.Unexpected, node);
                try self.setSiteLayout(null, &.{}, 0, null);
                // A future read from memory is in a scratch register, which the live locals do not cover.
                if (reg >= self.liveTop()) try self.markSiteSlot(self.body.operandType(s.value.?).?, reg);
                const pc: u32 = @intCast(c.buf.ops.items.len);
                try c.pushFCode(.await_op, &.{reg}, node);
                try emit.push_site_ptr_layout(c, pc);
                if (s.cancel != .none) try self.cancel_sites.append(c.alloc, .{ .pc = pc, .cancel = s.cancel });
                try self.jumpTo(s.resume_, next, node);
            } else if (s.kind == .suspend_) {
                // `suspend`: the fiber's pc is the instruction after it.
                try c.pushFCode(.suspend_op, &.{}, node);
                try self.setSiteLayout(null, &.{}, 0, null);
                const pc: u32 = @intCast(c.buf.ops.items.len);
                try emit.push_site_ptr_layout(c, pc);
                if (s.cancel != .none) try self.cancel_sites.append(c.alloc, .{ .pc = pc, .cancel = s.cancel });
                try self.jumpTo(s.resume_, next, node);
            } else {
                // `yield`: `ret_y`, laid out like `return_gen`.
                const pc = c.buf.ops.items.len;
                try c.pushCode(.ret_y, &.{ @intCast(s.ret_opt_t.?.reg_size()), 0, 0 }, node);
                try self.genResume(pc, 2, .resume_y, s.resume_, s.deinit, next, node);
            },
            .yield_end => |t| try c.pushCode(.ret_y, &.{ @intCast(t.reg_size()), 4, 1 }, node),
            // The lowering makes none.
            .panic => return error.Unexpected,
        }
    }

    /// Generates the deinit code and the resume point of the `ret_gen` or `ret_y` at `pc`, whose resume offset is
    /// operand `operand`. The VM runs the deinit code from the next instruction. A resume offset that points to the
    /// next instruction tells it that there is no deinit code. The deinit code is laid out right after the site: in a
    /// long generator a jump to the side code would be out of reach. The resume block comes after the deinit code, and
    /// the resume offset is patched when that block is placed.
    fn genResume(self: *Gen, pc: usize, operand: usize, kind: @FieldType(Fixup, "kind"), resume_: BlockId, deinit_code: ?BlockId,
        next: ?BlockId, node: *ast.Node) !void {
        const c = self.c;
        if (deinit_code) |d| {
            // `d` is the next block unless the layout changes. A jump to it then keeps the code right.
            try self.jumpTo(d, next, node);
            std.debug.assert(!self.isPlaced(resume_));
            try self.fixups.append(c.alloc, .{ .pc = @intCast(pc), .kind = kind, .target = resume_, .node = node });
        } else {
            c.buf.ops.items[pc + operand].val = @intCast(c.buf.ops.items.len - pc);
            try self.jumpTo(resume_, next, node);
        }
    }

    /// Generates a `gen_next` or a `gen_end` and returns the pc of the instruction. The generator's frame runs above
    /// `base`, and its return slot is the `?T` at `ret`.
    fn genGenCall(self: *Gen, dest: ?mir.Place, callee: mir.Callee, node: *ast.Node) !u32 {
        const c = self.c;
        const op = switch (callee) {
            .gen_next, .gen_end => |op| op,
            else => return error.Unexpected,
        };
        const next_t = try mir_lower.generatorNextType(c, self.body.operandType(op).?);
        const gen = try self.operandReg(op, node);
        const ret_size = emit.type_reg_size(next_t);
        const ret = try self.takeScratch(ret_size);
        const base = try self.takeScratch(4);
        try self.setSiteLayout(null, &.{}, 0, null);
        try self.markSiteSlot(next_t, ret);
        const pc: u32 = @intCast(c.buf.ops.items.len);
        try c.pushFCode(if (callee == .gen_next) .gen_next else .gen_end, &.{ ret, base, gen }, node);
        try emit.push_site_ptr_layout(c, pc);
        if (dest) |d| try emit.push_mov(c, self.placeReg(d), ret, @intCast(ret_size), node);
        return pc;
    }

    /// Generates a call and returns the pc of the call instruction. The call frame starts above the locals: the return
    /// value, the call info with the callee slot (four registers, `FrameShape`), then the arguments.
    fn genCall(self: *Gen, dest: ?mir.Place, callee: mir.Callee, args: []const mir.Operand, node: *ast.Node) !u32 {
        const c = self.c;
        if (callee == .gen_next or callee == .gen_end) return self.genGenCall(dest, callee, node);
        if (callee == .fiber_resume) {
            // `resume` of a fiber: the fiber runs on its own stack, so this frame needs no pointer layout and
            // no cancel site. The status goes straight to the destination.
            const fiber = try self.operandReg(callee.fiber_resume, node);
            const dst = if (dest) |d| self.placeReg(d) else try self.takeScratch(1);
            const pc: u32 = @intCast(c.buf.ops.items.len);
            try c.pushFCode(.fiber_resume, &.{ dst, fiber }, node);
            return pc;
        }
        const shape = (try self.frameShape(callee)).?;
        const ret_t = shape.ret_t;
        const ret_size = emit.type_reg_size(ret_t);
        const placed = self.frameStart(dest, callee, args, shape);
        if (placed) |start| {
            // The values that the frame takes in are in its slots already, and every other local is below it.
            self.scratch = start;
            self.scratch_set = true;
        }
        // A discarded result still gets its slot: the callee writes below `base`. A generator's slot also holds the
        // `?T` of its `yield`s, which can be larger (`emit.callRetSlotType`). All the slots are taken before a value
        // is moved into one: a move can take scratch registers, which must not be a slot that already holds its
        // value.
        const ret = try self.takeScratch(shape.slot_size);
        const base = try self.takeScratch(shape.args_off - shape.slot_size);
        const args_reg: usize = ret + shape.args_off;
        var args_size: usize = 0;
        for (args) |arg| args_size += emit.type_reg_size(self.body.operandType(arg).?);
        _ = try self.takeScratch(args_size);
        switch (callee) {
            // A function value is in the callee slot.
            .ptr, .func_union => |op| try self.moveTo(base + 3, op, node),
            // The trait object spans the callee slot and the receiver's.
            .trait => |t| try self.moveTo(base + 3, t.recv, node),
            // The dispatch function's first argument.
            .extern_ptr => |op| try self.moveTo(base + 4, op, node),
            else => {},
        }
        var arg_reg = args_reg;
        for (args) |arg| {
            const size = emit.type_reg_size(self.body.operandType(arg).?);
            // A `void` argument has no slot.
            if (size == 0) continue;
            try self.moveTo(@intCast(arg_reg), arg, node);
            arg_reg += size;
        }
        // The receiver of a `&Dyn[T]` can point into the stack.
        try self.setSiteLayout(if (callee == .trait) callee.trait.recv else null, args, args_reg, placed);
        // The callee writes its result to the return slot: a borrow there must be patched when the stack moves
        // before it is read.
        try self.markSiteSlot(ret_t, ret);
        const pc: u32 = @intCast(c.buf.ops.items.len);
        switch (callee) {
            .func => |func| {
                try emit.pushCall(c, base, func, node);
                if (dest != null and func.type == .hostFunc) try emit.push_chk_err_set(c, ret, func, node);
            },
            .ptr, .func_union => {
                // A function pointer or a function union in the callee slot.
                try c.pushFCode(if (callee == .ptr) .call_ptr else .call_union, &.{base}, node);
                try emit.push_site_ptr_layout(c, pc);
                if (dest != null) try emit.push_chk_err_set_dyn_reg(c, ret, ret_t, node);
            },
            .trait => |t| {
                try c.pushFCode(.call_trait, &.{ base, t.vtable_idx }, node);
                try emit.push_site_ptr_layout(c, pc);
                if (dest != null) try emit.push_chk_err_set_dyn_reg(c, ret, ret_t, node);
            },
            .extern_ptr => |op| {
                const func_ptr = self.body.operandType(op).?.cast(.func_ptr);
                _ = try emit.ensureExternFuncPtrDispatch(c.compiler, func_ptr);
                try c.pushFCode(.call_host, &.{ base, 0, 0, 0 }, node);
                try c.rt_relocations.append(c.alloc, .{ .kind = .extern_func_ptr, .pc = pc + 2, .data = .{ .extern_func_ptr = func_ptr } });
                try emit.push_site_ptr_layout(c, pc);
            },
            else => unreachable,
        }
        if (dest) |d| try emit.push_mov(c, self.placeReg(d), ret, @intCast(ret_size), node);
        return pc;
    }

    /// Generates a `release` of the counted pointer at `place` and, for the last reference, a call of `deinit` with
    /// the object. Returns the pc of the call, since the destructor runs under this frame.
    fn genDrop(self: *Gen, place: mir.Place, optional: bool, deinit_fn: *cy.Func, node: *ast.Node) !u32 {
        const c = self.c;
        const reg = try self.operandReg(.{ .copy = place }, node);
        const pc = c.buf.ops.items.len;
        try c.pushCode(if (optional) .release_opt else .release, &.{ reg, 0 }, node);
        const ret_size = emit.type_reg_size(deinit_fn.sig.ret);
        _ = try self.takeScratch(ret_size);
        const base = try self.takeScratch(4);
        const arg = try self.takeScratch(1);
        try emit.push_mov(c, arg, reg, 1, node);
        // The object is the destructor's: the argument slot is not a pointer of this frame.
        try self.setSiteLayout(null, &.{}, 0, null);
        const call_pc: u32 = @intCast(c.buf.ops.items.len);
        try emit.pushCall(c, base, deinit_fn, node);
        c.buf.ops.items[pc + 2].val = @intCast(c.buf.ops.items.len - pc);
        return call_pc;
    }

    /// Sets the frame's pointer layout (`ptr_layout_builder`) to the one of the site being generated: the parameters,
    /// and the locals whose storage may be live here (`bc_emit.push_site_ptr_layout`). In the body a local that shares
    /// its registers with another is live only where the other is not. In the side code two such locals can both be
    /// marked. That is safe: the side code reads neither, and a register is patched only when its value points into
    /// the old stack. The call frame above the locals is the callee's, but its arguments are marked too, since a host
    /// function has no layout of its own.
    /// - `trait_obj` is the trait object of a trait call, in the two registers before `args_reg` (`genCall`).
    /// - `frame` is where `frameStart` put the call's frame. A local whose registers reach into the frame holds no
    ///   value then (`deadAtCall`), or it is an argument in its slot and is marked as an argument.
    fn setSiteLayout(self: *Gen, trait_obj: ?mir.Operand, args: []const mir.Operand, args_reg: usize, frame: ?Reg) !void {
        const c = self.c;
        const builder = &c.buf.ptr_layout_builder;
        const base = c.cur_proc.reg_end;
        const scratch_end = if (self.scratch_set) self.scratch else 0;
        try builder.resize(c.alloc, @max(@max(self.top, base), scratch_end));
        @memset(builder.items[base..], .{});
        var n = self.param_ptrs;
        const words = (self.live.bit_length + @bitSizeOf(usize) - 1) / @bitSizeOf(usize);
        for (self.live.masks[0..words], self.sp_set.masks[0..words], 0..) |lw, sw, wi| {
            var w = lw & sw;
            while (w != 0) : (w &= w - 1) {
                const x = wi * @bitSizeOf(usize) + @ctz(w);
                if (frame) |f| if (self.regs[x] + self.sizes[x] > f) continue;
                n += try self.markLocal(@intCast(x));
            }
        }
        if (trait_obj) |op| n += emit.mark_stack_ptr_regs(c, self.body.operandType(op).?, args_reg - 2, .{});
        var reg = args_reg;
        for (args) |arg| {
            const t = self.body.operandType(arg).?;
            const may_hold = switch (arg) {
                .copy, .move => |p| p.proj.len != 0 or self.stack_ptrs[p.local],
                .constant => true,
            };
            if (may_hold) n += emit.mark_stack_ptr_regs(c, t, reg, .{});
            reg += emit.type_reg_size(t);
        }
        c.cur_proc.num_ptr_locals = n;
        // The layout ends at its last pointer: `push_site_ptr_layout` lists its pointer registers from it.
        var end = builder.items.len;
        while (end > base and !builder.items[end - 1].any()) end -= 1;
        builder.items.len = end;
    }

    /// Marks the registers of the local `x` in the layout that `setSiteLayout` makes, and returns how many it marked
    /// (`emit.mark_stack_ptr_regs`). Copying the local's marks gives the same layout as marking its type when its
    /// registers are not marked yet. Otherwise (two locals that share registers in the side code) the type is marked
    /// again, which merges the slots.
    fn markLocal(self: *Gen, x: LocalId) !usize {
        const marks = try self.siteMarks(x);
        const items = self.c.buf.ptr_layout_builder.items;
        const reg = self.regs[x];
        for (marks) |m| {
            if (items[reg + m.reg].any()) return emit.mark_stack_ptr_regs(self.c, self.body.locals.items[x].type, reg, .{});
        }
        for (marks) |m| items[reg + m.reg] = m.slot;
        return marks.len;
    }

    /// The registers that the type of the local `x` marks, from its first register. Made at the local's first site.
    fn siteMarks(self: *Gen, x: LocalId) ![]const SiteMark {
        const cache = self.cache;
        const range = &self.marks_of[x];
        if (range.len == std.math.maxInt(u32)) {
            const alloc = self.c.alloc;
            const scratch = try take(cy.bytecode.PtrSlot, alloc, &cache.mark_scratch, self.sizes[x]);
            @memset(scratch, .{});
            _ = emit.mark_stack_ptr_into(scratch, self.body.locals.items[x].type, 0, .{});
            range.start = @intCast(cache.site_marks.items.len);
            for (scratch, 0..) |slot, i| {
                if (slot.any()) try cache.site_marks.append(alloc, .{ .reg = @intCast(i), .slot = slot });
            }
            range.len = @intCast(cache.site_marks.items.len - range.start);
        }
        return cache.site_marks.items[range.start..][0..range.len];
    }

    /// Adds a value of `t` at `reg` to the layout that `setSiteLayout` made.
    fn markSiteSlot(self: *Gen, t: *cy.Type, reg: Reg) !void {
        if (!emit.may_hold_stack_ptr(t)) return;
        const c = self.c;
        const builder = &c.buf.ptr_layout_builder;
        const end = reg + emit.type_reg_size(t);
        if (builder.items.len < end) {
            const old = builder.items.len;
            try builder.resize(c.alloc, end);
            @memset(builder.items[old..], .{});
        }
        c.cur_proc.num_ptr_locals += emit.mark_stack_ptr_regs(c, t, reg, .{});
        var len = builder.items.len;
        while (len > c.cur_proc.reg_end and !builder.items[len - 1].any()) len -= 1;
        builder.items.len = len;
    }

    fn isPad(self: *Gen, b: BlockId) bool {
        for (self.cancel_sites.items) |site| {
            if (site.cancel == .pad and site.cancel.pad == b) return true;
        }
        return false;
    }

    fn jumpTo(self: *Gen, target: BlockId, next: ?BlockId, node: *ast.Node) !void {
        if (next == target) return;
        const c = self.c;
        if (self.isPlaced(target)) {
            try c.pushJumpBackTo(self.block_pc[target], node);
            return;
        }
        const pc = try c.pushEmptyJump(node);
        try self.fixups.append(c.alloc, .{ .pc = pc, .kind = .jump, .target = target, .node = node });
    }

    /// Jumps to `target` when the condition is `when`. These instructions only jump forward: a target behind is
    /// reached by skipping a backward `jump` with the opposite test.
    fn condJump(self: *Gen, cond: Cond, when: bool, target: BlockId, node: *ast.Node) !void {
        const c = self.c;
        const placed = self.isPlaced(target);
        const pc: u32 = @intCast(c.buf.ops.items.len);
        const jump_when = when != placed;
        switch (cond) {
            .reg => |r| try c.pushCode(if (jump_when) .jump_t else .jump_f, &.{ r, 0 }, node),
            .test_ => |t| {
                const inst = Cond.inst(t, jump_when);
                try c.pushCode(inst.code, &.{ inst.left, inst.right, 0 }, node);
            },
            .release => |r| {
                // `release` jumps when there are other references. For the opposite it jumps over a jump that is
                // always taken.
                try c.pushCode(.release, &.{ r, 0 }, node);
                if (jump_when) {
                    const at: u32 = @intCast(c.buf.ops.items.len);
                    try c.pushCode(.j_eq, &.{ r, r, 0 }, node);
                    c.buf.ops.items[pc + 2].val = @intCast(c.buf.ops.items.len - pc);
                    if (placed) {
                        const len = c.buf.ops.items.len - at;
                        try c.pushJumpBackTo(self.block_pc[target], node);
                        c.buf.ops.items[at + len - 1].val = @intCast(c.buf.ops.items.len - at);
                        return;
                    }
                    try self.fixups.append(c.alloc, .{ .pc = at, .kind = .test_, .target = target, .node = node });
                    return;
                }
            },
        }
        if (placed) {
            const len = c.buf.ops.items.len - pc;
            try c.pushJumpBackTo(self.block_pc[target], node);
            c.buf.ops.items[pc + len - 1].val = @intCast(c.buf.ops.items.len - pc);
            return;
        }
        try self.fixups.append(c.alloc, .{ .pc = pc, .kind = if (cond == .test_) .test_ else .cond, .target = target, .node = node });
    }

    /// Whether a jump back to the loop head `b` can run a copy of the head instead (`genHeadCopy`): the head is short
    /// and ends with the test of the loop, whose one side is the body, after the head, and whose other side is an exit
    /// that is not laid out yet.
    fn canCopyHead(self: *Gen, b: BlockId) bool {
        if (!self.isPlaced(b)) return false;
        const block = &self.body.blocks.items[b];
        const s = switch (block.term.?.kind) {
            .switch_ => |s| s,
            else => return false,
        };
        if (s.cases.len != 1) return false;
        var n: usize = 0;
        for (block.stmts.items) |stmt| {
            // These make no code.
            if (stmt.kind == .nop or (stmt.kind == .assign and stmt.kind.assign.rvalue == .undef)) continue;
            n += 1;
        }
        if (n > max_head_stmts) return false;
        if (block.stmts.items.len > 0) {
            // There is no `loop_x` for the condition of a `release`.
            const last = block.stmts.items[block.stmts.items.len - 1].kind;
            if (last == .intrinsic and last.intrinsic.kind == .release_only) return false;
        }
        const then = s.cases[0].target;
        if (self.isPlaced(then) == self.isPlaced(s.otherwise)) return false;
        const inner = if (self.isPlaced(then)) then else s.otherwise;
        return self.block_pc[inner] > self.block_pc[b];
    }

    /// Ends a loop with a copy of its head `b`, whose test jumps back to the body. An iteration then runs one jump and
    /// not two. The registers hold at this jump what they hold at the start of the head (`ins`). `loop_x` is the
    /// checkpoint that the backward `jump` was, and comes after the statements of the head and before the test.
    fn genHeadCopy(self: *Gen, b: BlockId, back: mir.Terminator, next: ?BlockId) !void {
        const c = self.c;
        const node = back.node;
        self.startBlock(b);
        const s = self.body.blocks.items[b].term.?.kind.switch_;
        const cond = try self.genStmts(b) orelse b: {
            self.scratch_set = false;
            break :b Cond{ .reg = try self.operandReg(s.discr, node) };
        };
        try self.enterSite(back.inline_site);
        c.curNode = self.siteNode(back.inline_site, node);
        const case = s.cases[0];
        const to_case = self.isPlaced(case.target);
        const target = if (to_case) case.target else s.otherwise;
        const exit = if (to_case) s.otherwise else case.target;
        const when = (case.value != 0) == to_case;
        // The step of a `for` and its test are one instruction.
        const inc = cond == .test_ and Cond.inst(cond.test_, when).code == .j_lt and
            self.takeInc(Cond.inst(cond.test_, when).left);
        const pc = c.buf.ops.items.len;
        const dist = try c.checkJump(pc - self.block_pc[target], Chunk.max_cond_jump, node);
        switch (cond) {
            .reg => |r| try c.pushFCode(if (when) .loop_t else .loop_f, &.{ r, dist }, node),
            .test_ => |t| {
                const inst = Cond.inst(t, when);
                const code = if (inc) .loop_inc_lt else cy.bytecode.loopOf(inst.code);
                try c.pushFCode(code, &.{ inst.left, inst.right, dist }, node);
            },
            .release => unreachable,
        }
        if (next == exit) return;
        // The exit can be as far as the test in the head can jump, which is farther than a `jump`. A register is equal
        // to itself, so this always jumps.
        const reg = switch (cond) {
            .reg => |r| r,
            .test_ => |t| t.left,
            .release => unreachable,
        };
        const exit_pc: u32 = @intCast(c.buf.ops.items.len);
        try c.pushCode(.j_eq, &.{ reg, reg, 0 }, node);
        try self.fixups.append(c.alloc, .{ .pc = exit_pc, .kind = .test_, .target = exit, .node = node });
    }

    /// Takes back the instruction before this pc when it is `reg = reg + 1` and no jump leads here.
    fn takeInc(self: *Gen, reg: Reg) bool {
        const buf = &self.c.buf;
        const pc = self.last_inc orelse return false;
        if (pc + 4 != buf.ops.items.len or pc < self.label_pc or buf.ops.items[pc + 1].val != reg) return false;
        self.takeBack(pc);
        self.last_inc = null;
        return true;
    }

    fn isPlaced(self: *Gen, b: BlockId) bool {
        return self.block_pc[b] != std.math.maxInt(u32);
    }
};

/// A resume offset of `ret_gen` or `ret_y`, which the VM reads as an unsigned operand.
fn checkResumeOffset(c: *Chunk, offset: usize, node: *ast.Node) !u16 {
    if (offset > std.math.maxInt(u16)) {
        return c.reportErrorFmt("The function body is too large. The deinit code of a `yield` can span at most 65535 bytecode slots. Move part of the body into another function.", &.{}, node);
    }
    return @intCast(offset);
}

/// The width that a `sext` or a `zext` of `t` extends from. For a pointer or a borrow it is its size
/// (`mir_lower.widenBits`).
fn widenBits(t: *cy.Type) u32 {
    return switch (t.kind()) {
        .pointer, .borrow, .ex_borrow => @intCast(t.size() * 8),
        else => intBits(t),
    };
}

fn intBits(t: *cy.Type) u32 {
    return switch (t.kind()) {
        .int => t.cast(.int).bits,
        .raw => t.cast(.raw).bits,
        else => 64,
    };
}

/// Whether an operand reads the registers of a local of the group led by `ld`: the base of its place or an index.
fn operandReads(op: mir.Operand, lead: []const LocalId, ld: LocalId) bool {
    const p = switch (op) {
        .copy, .move => |p| p,
        .constant => return false,
    };
    if (lead[p.local] == ld) return true;
    for (p.proj) |proj| {
        if (proj == .index and lead[proj.index] == ld) return true;
    }
    return false;
}
