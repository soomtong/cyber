//! Register coalescing for the MIR → bytecode generator (`mir_bc.zig`), step 2 of
//! `docs/specs/2026-12-14-mid-ir-plan.md`. A copy `d = s` of one local to another costs a `mov` (the last item below
//! says what counts as a copy). When `d` and `s` never hold different values where both are needed, they can share
//! registers and the `mov` goes away (`bc_emit.push_mov` skips a move to itself).
//!
//! - Interference. A backward data flow over the body gives the locals whose value is needed later (value liveness, not
//!   storage). A local `a` that is written where a local `b` is live interferes with `b`. The exception is a write that
//!   copies `b`: then both hold the same value (Chaitin). When the write is not a copy, `a` also interferes with the
//!   locals that the statement reads. So an instruction sequence that writes part of its destination before it reads
//!   all its operands still works.
//! - Locals whose address is taken (`&x`, `&x.f`) are left alone: a write through the pointer is not seen here.
//! - Groups. The copies are taken in program order, and two groups merge when no member of one interferes with a member
//!   of the other. The storage of a group counts as live over the hull of its members' ranges, and `assignRegs` gives
//!   that hull one set of registers.
//! - A parameter keeps the register the call convention gives it, so a group with a parameter takes that register. Two
//!   parameters never merge. The frame's pointer layout marks the parameters once (`emit.beginFunc`), below the
//!   registers that a site layout resets. So a member joins a parameter only when that layout is right for the member
//!   too: neither of them may hold a stack pointer, or both may and mark it alike (one type, or two single pointers
//!   such as `&T` and `Ptr[T]`).
//! - A copy is a `use`, a `bitcast` between types of one size, or a struct of one field made of a local
//!   (`wrapOf`). Not a `trunc`: an instruction can extend a narrow operand in its register, which would change a
//!   wider value that shares it.

const std = @import("std");
const cy = @import("cyber.zig");
const mir = cy.mir;
const LocalId = mir.LocalId;
const BlockId = mir.BlockId;

const none = std.math.maxInt(u32);

/// The most locals that the analysis covers. The rest are left alone: the interference rows grow with the square of the
/// number of locals.
const max_locals = 1024;

const Pair = struct { dst: LocalId, src: LocalId };

/// The working lists, kept from one body to the next (`mir_bc.Cache`).
pub const Lists = struct {
    pairs: std.ArrayList(Pair) = .empty,
    /// The index of each local among the ones in copies (`dense`), or `none`.
    dense: std.ArrayList(u32) = .empty,
    addressed: std.ArrayList(bool) = .empty,
    /// The local of each dense index.
    locals: std.ArrayList(LocalId) = .empty,
    /// The union-find parent of each dense index.
    parent: std.ArrayList(u32) = .empty,
    /// The parameter in the group of each root, or `none`.
    fixed: std.ArrayList(LocalId) = .empty,
    /// For each root, the type of a member that may hold a stack pointer, or `null` when none may.
    sp_type: std.ArrayList(?*cy.Type) = .empty,
    /// For each root, whether the members that may hold a stack pointer have types with different pointer layouts
    /// (`sameLayout`).
    sp_mixed: std.ArrayList(bool) = .empty,
    /// For each root, whether some member cannot hold a stack pointer.
    no_sp: std.ArrayList(bool) = .empty,
    words: std.ArrayList(usize) = .empty,
    sets: std.ArrayList(std.DynamicBitSetUnmanaged) = .empty,
    uses: std.ArrayList(LocalId) = .empty,
    /// What each statement and terminator of the body reads and writes, in layout order: decoded once.
    events: std.ArrayList(Info) = .empty,
    /// The events of each block: `events[ev_start[b]..ev_end[b]]`, the terminator's last.
    ev_start: std.ArrayList(u32) = .empty,
    ev_end: std.ArrayList(u32) = .empty,
    /// The destinations and the arguments of the calls, which the call frames can take in (`liveAfter`).
    frame_locals: std.ArrayList(LocalId) = .empty,
    changed_at: std.ArrayList(u32) = .empty,
    visited_at: std.ArrayList(u32) = .empty,
    /// The live-in set of each block, over the dense locals, from the last `coalesce`. Empty when it had none.
    live_in: []std.DynamicBitSetUnmanaged = &.{},

    /// Whether the value of `x` may be needed after the terminator of block `b`, on any edge including the one to the
    /// cancel pad. True for a local the analysis did not cover.
    pub fn liveAfter(self: *const Lists, body: *const mir.Body, b: BlockId, x: LocalId) bool {
        if (self.live_in.len == 0) return true;
        const d = self.dense.items[x];
        if (d == none) return true;
        for (body.succs(b)) |s| {
            if (self.live_in[s].isSet(d)) return true;
        }
        return false;
    }

    /// Whether the analysis covers `x`. It does not cover a local whose address is taken, because it does not see a
    /// write or a read through a pointer.
    pub fn covers(self: *const Lists, x: LocalId) bool {
        return self.live_in.len != 0 and self.dense.items[x] != none;
    }

    /// Whether the value of `x` may be needed at the start of block `b`. True for a local the analysis did not
    /// cover.
    pub fn liveIn(self: *const Lists, b: BlockId, x: LocalId) bool {
        if (self.live_in.len == 0) return true;
        const d = self.dense.items[x];
        if (d == none) return true;
        return self.live_in[b].isSet(d);
    }

    pub fn deinit(self: *Lists, alloc: std.mem.Allocator) void {
        self.pairs.deinit(alloc);
        self.dense.deinit(alloc);
        self.addressed.deinit(alloc);
        self.locals.deinit(alloc);
        self.parent.deinit(alloc);
        self.fixed.deinit(alloc);
        self.sp_type.deinit(alloc);
        self.sp_mixed.deinit(alloc);
        self.no_sp.deinit(alloc);
        self.words.deinit(alloc);
        self.sets.deinit(alloc);
        self.uses.deinit(alloc);
        self.events.deinit(alloc);
        self.ev_start.deinit(alloc);
        self.ev_end.deinit(alloc);
        self.frame_locals.deinit(alloc);
        self.changed_at.deinit(alloc);
        self.visited_at.deinit(alloc);
    }
};

pub const Input = struct {
    body: *const mir.Body,
    /// The blocks the entry reaches.
    order: []const BlockId,
    /// Whether each local can share registers: the parameters, and the locals that get registers of their own
    /// with a range in the body (not one that starts in the side code).
    eligible: []const bool,
    /// The register size of each local.
    sizes: []const u32,
    /// Whether each local may hold a pointer into the stack.
    stack_ptrs: []const bool,
    /// Locals whose storage may be live across a call of the body. The analysis covers them too, after the frame
    /// locals. So the call's frame can take the registers of a local whose value is not needed after the call
    /// (`mir_bc.Gen.deadAtCall`), such as a pointer temporary that only read its value.
    across_calls: []const LocalId = &.{},
};

/// What a statement or a terminator reads and writes.
const Info = struct {
    /// The local written in its registers (not through a pointer), or `none`.
    def: LocalId = none,
    /// Whether all of `def` is written.
    whole: bool = false,
    /// `def = src`, a copy of a whole local of the same register size, or `none`.
    copy_src: LocalId = none,
    /// The locals it reads: `Lists.uses[uses_start..uses_end]`.
    uses_start: u32 = 0,
    uses_end: u32 = 0,
    /// A call whose destination is written on the edge to `next` only.
    call_dest: bool = false,
};

const Coalescer = struct {
    alloc: std.mem.Allocator,
    in: Input,
    l: *Lists,
    info: Info = .{},

    /// Records a read of `x` when it is a dense local.
    fn read(self: *Coalescer, x: LocalId) !void {
        if (self.l.dense.items[x] != none) try self.l.uses.append(self.alloc, x);
    }

    fn readPlace(self: *Coalescer, p: mir.Place) !void {
        try self.read(p.local);
        for (p.proj) |proj| {
            if (proj == .index) try self.read(proj.index);
        }
    }

    fn readOperand(self: *Coalescer, op: mir.Operand) !void {
        switch (op) {
            .copy, .move => |p| try self.readPlace(p),
            .constant => {},
        }
    }

    fn readOperands(self: *Coalescer, ops: []const mir.Operand) !void {
        for (ops) |op| try self.readOperand(op);
    }

    fn writePlace(self: *Coalescer, p: mir.Place) !void {
        if (hasDeref(p)) {
            // A write through the pointer reads it.
            try self.readPlace(p);
            return;
        }
        for (p.proj) |proj| {
            if (proj == .index) try self.read(proj.index);
        }
        self.info.def = p.local;
        self.info.whole = p.proj.len == 0;
    }

    fn borrowPlace(self: *Coalescer, p: mir.Place) !void {
        if (hasDeref(p)) {
            try self.readPlace(p);
            return;
        }
        self.l.addressed.items[p.local] = true;
        for (p.proj) |proj| {
            if (proj == .index) try self.read(proj.index);
        }
    }

    /// Fills `info` and `uses` for a statement.
    fn stmt(self: *Coalescer, s: *const mir.Stmt) !void {
        self.info = .{ .uses_start = @intCast(self.l.uses.items.len) };
        switch (s.kind) {
            .assign => |*a| {
                try self.writePlace(a.place);
                switch (a.rvalue) {
                    .use => |op| {
                        try self.readOperand(op);
                        if (copyOf(op)) |src| self.setDenseCopy(a.place, src);
                    },
                    .binop => |x| {
                        try self.readOperand(x.left);
                        try self.readOperand(x.right);
                    },
                    .offset => |x| {
                        try self.readOperand(x.base);
                        try self.readOperand(x.index);
                    },
                    .compare => |x| {
                        try self.readOperand(x.left);
                        try self.readOperand(x.right);
                    },
                    .unop => |x| try self.readOperand(x.operand),
                    .cast => |x| {
                        try self.readOperand(x.operand);
                        // `mir_bc.genAssign` moves it. A `trunc` is not a copy: an instruction can sign- or zero-extend
                        // a narrow operand in its register (`genCompare`, `widthBin`), which would change the
                        // wider value that shares it.
                        if (x.op == .bitcast) {
                            if (copyOf(x.operand)) |src| self.setDenseCopy(a.place, src);
                        }
                    },
                    .borrow => |x| try self.borrowPlace(x.place),
                    .aggregate => |*x| {
                        try self.readOperands(x.operands);
                        if (wrapOf(x)) |src| self.setDenseCopy(a.place, src);
                    },
                    .closure => |x| try self.readOperands(x.captures),
                    .func_union => |x| try self.readOperand(x.operand),
                    .lift => |x| try self.readOperand(x.operand),
                    .trait_obj => |x| try self.readOperand(x.operand),
                    .unwrap_addr => |x| try self.readOperand(x.operand),
                    .string, .func_ptr, .global_addr, .undef => {},
                }
            },
            .retain => |p| try self.readPlace(p),
            .intrinsic => |x| {
                try self.readOperands(x.args);
                if (x.dest) |d| try self.writePlace(d);
            },
            .nop, .breakpoint => {},
        }
    }

    /// Fills only what the search for copies needs of a statement: its copy (`info.copy_src`, `info.def`) and the
    /// locals whose address it takes.
    fn scan(self: *Coalescer, s: *const mir.Stmt) void {
        self.info.copy_src = none;
        const a = switch (s.kind) {
            .assign => |*a| a,
            else => return,
        };
        self.info.def = a.place.local;
        switch (a.rvalue) {
            .use => |op| if (copyOf(op)) |src| self.setCopy(a.place, src),
            .cast => |*x| if (x.op == .bitcast) {
                if (copyOf(x.operand)) |src| self.setCopy(a.place, src);
            },
            .borrow => |*x| if (!hasDeref(x.place)) {
                self.l.addressed.items[x.place.local] = true;
            },
            .aggregate => |*x| if (wrapOf(x)) |src| self.setCopy(a.place, src),
            else => {},
        }
    }

    /// `setCopy` for the events. Only a copy to a dense local matters there (`interfere`).
    fn setDenseCopy(self: *Coalescer, dst: mir.Place, src: LocalId) void {
        if (self.l.dense.items[dst.local] != none) self.setCopy(dst, src);
    }

    fn setCopy(self: *Coalescer, dst: mir.Place, src: LocalId) void {
        if (dst.proj.len != 0 or dst.local == src) return;
        if (self.in.sizes[dst.local] != self.in.sizes[src]) return;
        const locals = self.in.body.locals.items;
        const dst_t = locals[dst.local].type;
        const src_t = locals[src].type;
        if (dst_t != src_t and dst_t.size() != src_t.size()) return;
        self.info.copy_src = src;
    }

    /// Fills `info` and `uses` for a terminator.
    fn term(self: *Coalescer, t: *const mir.Terminator) !void {
        self.info = .{ .uses_start = @intCast(self.l.uses.items.len) };
        switch (t.kind) {
            .goto, .return_, .return_gen, .yield_end, .cancel_return, .unreachable_, .panic => {},
            .switch_ => |s| try self.readOperand(s.discr),
            .drop => |d| try self.readPlace(d.place),
            .call => |*c| {
                switch (c.callee) {
                    .func => {},
                    .ptr, .func_union, .extern_ptr, .gen_next, .gen_end, .fiber_resume => |op| try self.readOperand(op),
                    .trait => |x| try self.readOperand(x.recv),
                }
                try self.readOperands(c.args);
                if (c.dest) |d| {
                    try self.writePlace(d);
                    self.info.call_dest = self.info.def != none and self.info.whole;
                }
            },
            .suspend_ => |s| if (s.value) |op| try self.readOperand(op),
        }
    }

    /// Completes the info of the statement or terminator just decoded. Keeps it as an event when it reads or writes a
    /// dense local, or when `always` is set. Adds its reads and its write to the sets of the block: `gen` holds what
    /// the block reads before it writes it, and `kill` what the block writes.
    fn record(self: *Coalescer, always: bool, gen: *std.DynamicBitSetUnmanaged, kill: *std.DynamicBitSetUnmanaged) !void {
        const ev = &self.info;
        ev.uses_end = @intCast(self.l.uses.items.len);
        const def = if (ev.def != none) self.l.dense.items[ev.def] else none;
        if (!always and def == none and ev.uses_end == ev.uses_start) return;
        // The reads are dense (`read`).
        for (self.usesOf(ev.*)) |u| {
            const d = self.l.dense.items[u];
            if (!kill.isSet(d)) gen.set(d);
        }
        if (def != none and ev.whole and !ev.call_dest) kill.set(def);
        try self.l.events.append(self.alloc, ev.*);
    }

    fn usesOf(self: *const Coalescer, ev: Info) []const LocalId {
        return self.l.uses.items[ev.uses_start..ev.uses_end];
    }

    fn dense(self: *const Coalescer, x: LocalId) u32 {
        return self.l.dense.items[x];
    }

    /// Turns `live` from what is live after an event into what is live before it. With `kill`, a write of a whole local
    /// removes that local from `live`.
    fn transfer(self: *const Coalescer, ev: Info, live: *std.DynamicBitSetUnmanaged, kill: bool) void {
        if (kill and ev.def != none and ev.whole) {
            const d = self.dense(ev.def);
            if (d != none) live.unset(d);
        }
        for (self.usesOf(ev)) |u| {
            const d = self.dense(u);
            if (d != none) live.set(d);
        }
    }

    /// Sets `live` to what is live after a terminator (event `ev`, successors `succs`). When `writes` is given, also
    /// records what the terminator's write interferes with. The destination of a call is written on the edge to `next`
    /// only: a cancel pad sees the value that the destination had before.
    fn termOut(self: *const Coalescer, succs: []const BlockId, ev: Info, live_in: []std.DynamicBitSetUnmanaged,
        live: *std.DynamicBitSetUnmanaged, writes: ?[]std.DynamicBitSetUnmanaged) void {
        @memset(live.masks[0..numMasks(live.bit_length)], 0);
        const d = if (ev.call_dest) self.dense(ev.def) else none;
        if (d != none) {
            live.setUnion(live_in[succs[0]]);
            if (writes) |w| self.interfere(ev, live, w);
            live.unset(d);
            for (succs[1..]) |s| live.setUnion(live_in[s]);
            return;
        }
        for (succs) |s| live.setUnion(live_in[s]);
        if (writes) |w| self.interfere(ev, live, w);
    }

    /// Records the locals that the write of an event interferes with. `live` is what is live after the event. Only the
    /// row of the written local gets them (see `writes` in `coalesce`).
    fn interfere(self: *const Coalescer, ev: Info, live: *const std.DynamicBitSetUnmanaged, writes: []std.DynamicBitSetUnmanaged) void {
        if (ev.def == none) return;
        const d = self.dense(ev.def);
        if (d == none) return;
        const row = &writes[d];
        if (ev.copy_src != none) {
            // All but the source. If an earlier write has set the source's bit, it stays.
            const src = self.dense(ev.copy_src);
            const had = src != none and row.isSet(src);
            row.setUnion(live.*);
            if (src != none and !had) row.unset(src);
        } else {
            row.setUnion(live.*);
            for (self.usesOf(ev)) |u| {
                const x = self.dense(u);
                if (x != none) row.set(x);
            }
        }
    }

    fn find(self: *Coalescer, x: u32) u32 {
        const parent = self.l.parent.items;
        var r = x;
        while (parent[r] != r) r = parent[r];
        var y = x;
        while (parent[y] != r) {
            const next = parent[y];
            parent[y] = r;
            y = next;
        }
        return r;
    }
};

fn numMasks(bits: usize) usize {
    return (bits + @bitSizeOf(usize) - 1) / @bitSizeOf(usize);
}

/// Whether values of `a` and `b` get the same marks in a pointer layout (`emit.mark_stack_ptr_regs`). They do when `a`
/// and `b` are one type, or when each is a single pointer (`Ptr[T]`, `&T`, an ex borrow).
fn sameLayout(a: *cy.Type, b: *cy.Type) bool {
    return a == b or (singlePtr(a) and singlePtr(b));
}

fn singlePtr(t: *cy.Type) bool {
    return t.is_stack_ptr() or t.kind() == .ex_borrow;
}
fn intersects(a: std.DynamicBitSetUnmanaged, b: std.DynamicBitSetUnmanaged) bool {
    for (a.masks[0..numMasks(a.bit_length)], b.masks[0..numMasks(b.bit_length)]) |x, y| {
        if (x & y != 0) return true;
    }
    return false;
}

/// `a = a - b`.
fn subtract(a: *std.DynamicBitSetUnmanaged, b: std.DynamicBitSetUnmanaged) void {
    const words = (a.bit_length + @bitSizeOf(usize) - 1) / @bitSizeOf(usize);
    for (a.masks[0..words], b.masks[0..words]) |*x, y| x.* &= ~y;
}

fn hasDeref(p: mir.Place) bool {
    for (p.proj) |proj| {
        if (proj == .deref) return true;
    }
    return false;
}

/// The local that a struct of one field is made of, when the field is the whole struct. `w = init W {move x}` is a copy
/// of the bits of `x`, and `mir_bc.genInit` leaves them in place when `w` shares the registers of `x`.
fn wrapOf(x: anytype) ?LocalId {
    if (x.kind != .init or x.box != null or x.operands.len != 1) return null;
    if (x.type.kind() != .struct_t) return null;
    const fields = x.type.cast(.struct_t).fields();
    if (fields.len != 1) return null;
    const size = x.type.size();
    if (size == 0 or size % 8 != 0 or fields[0].offset != 0 or fields[0].type.size() != size) return null;
    return copyOf(x.operands[0]);
}

fn copyOf(op: mir.Operand) ?LocalId {
    return switch (op) {
        .copy, .move => |p| if (p.proj.len == 0) p.local else null,
        .constant => null,
    };
}

fn take(comptime T: type, alloc: std.mem.Allocator, list: *std.ArrayList(T), n: usize) ![]T {
    list.items.len = 0;
    try list.ensureTotalCapacity(alloc, n);
    list.items.len = n;
    return list.items;
}

/// The first look at a body. It collects the copies, the addressed locals and the locals of the call frames.
/// `mir_bc.Gen.assignRegs` runs it along with its own walk over the statements.
pub const Scan = struct {
    co: Coalescer,

    /// `sizes`: the register size of each local.
    pub fn init(alloc: std.mem.Allocator, body: *const mir.Body, sizes: []const u32, l: *Lists) !Scan {
        const addressed = try take(bool, alloc, &l.addressed, body.locals.items.len);
        @memset(addressed, false);
        l.pairs.items.len = 0;
        l.frame_locals.items.len = 0;
        return .{ .co = .{ .alloc = alloc, .in = .{
            .body = body,
            .order = &.{},
            .eligible = &.{},
            .sizes = sizes,
            .stack_ptrs = &.{},
        }, .l = l } };
    }

    /// Takes the next statement in layout order. The caller skips `nop` and `breakpoint`.
    pub fn stmt(self: *Scan, s: *const mir.Stmt) !void {
        const co = &self.co;
        co.scan(s);
        if (co.info.copy_src != none) try co.l.pairs.append(co.alloc, .{ .dst = co.info.def, .src = co.info.copy_src });
    }

    /// Takes the terminator of a block, after the block's statements.
    pub fn term(self: *Scan, t: *const mir.Terminator) !void {
        if (t.kind != .call) return;
        const l = self.co.l;
        const call = &t.kind.call;
        if (call.dest) |d| {
            if (d.proj.len == 0) try l.frame_locals.append(self.co.alloc, d.local);
        }
        for (call.args) |arg| {
            if (copyOf(arg)) |x| try l.frame_locals.append(self.co.alloc, x);
        }
    }
};

/// Groups the locals that can share registers. `group[x]` gets the local whose registers `x` takes: the parameter of
/// the group if it has one, or else one member, the same for the whole group. A local in no group gets itself. Runs
/// after a `Scan` of every block of `in.order`, and needs the successors of the body (`Body.buildSuccs`, `next` of a
/// call first).
pub fn coalesce(alloc: std.mem.Allocator, in: Input, l: *Lists, group: []LocalId) !void {
    const body = in.body;
    const nl = body.locals.items.len;
    for (group, 0..) |*g, x| g.* = @intCast(x);

    var co: Coalescer = .{ .alloc = alloc, .in = in, .l = l };
    const addressed = l.addressed.items;
    l.live_in = &.{};
    l.uses.items.len = 0;
    l.events.items.len = 0;
    const blocks = body.blocks.items;
    // No local is dense yet: `Coalescer.read` keeps none.
    const dense = try take(u32, alloc, &l.dense, nl);
    @memset(dense, none);

    // Give a dense index to the locals of the copies that can share registers.
    const first = body.firstFree();
    l.locals.items.len = 0;
    var num_pairs: usize = 0;
    for (l.pairs.items) |p| {
        if (!in.eligible[p.dst] or !in.eligible[p.src] or addressed[p.dst] or addressed[p.src]) continue;
        if (in.sizes[p.dst] == 0) continue;
        if (p.dst < first and p.src < first) continue;
        const new = @as(usize, @intFromBool(dense[p.dst] == none)) + @intFromBool(dense[p.src] == none);
        if (l.locals.items.len + new > max_locals) continue;
        for ([_]LocalId{ p.dst, p.src }) |x| {
            if (dense[x] == none) {
                dense[x] = @intCast(l.locals.items.len);
                try l.locals.append(alloc, x);
            }
        }
        l.pairs.items[num_pairs] = p;
        num_pairs += 1;
    }
    l.pairs.items.len = num_pairs;
    for ([_][]const LocalId{ l.frame_locals.items, in.across_calls }) |list| {
        for (list) |x| {
            if (!in.eligible[x] or addressed[x] or x < first or dense[x] != none) continue;
            if (l.locals.items.len == max_locals) break;
            dense[x] = @intCast(l.locals.items.len);
            try l.locals.append(alloc, x);
        }
    }
    const n = l.locals.items.len;
    if (n == 0) return;

    // The sets: the live-in set of each block, `live`, and for each dense local its `writes` and `members`.
    const nb = blocks.len;
    const words_per = (n + @bitSizeOf(usize) - 1) / @bitSizeOf(usize);
    const num_sets = 3 * nb + 1 + 2 * n;
    const words = try take(usize, alloc, &l.words, words_per * num_sets);
    @memset(words, 0);
    const sets = try take(std.DynamicBitSetUnmanaged, alloc, &l.sets, num_sets);
    for (sets, 0..) |*s, i| s.* = .{ .bit_length = n, .masks = words[i * words_per ..].ptr };
    const live_in = sets[0..nb];
    l.live_in = live_in;
    const gen = sets[nb .. 2 * nb];
    const kill = sets[2 * nb .. 3 * nb];
    var live = sets[3 * nb];
    // `writes[x]`: the locals live where `x` is written, and the operands of the write when it is not a copy. Two
    // locals interfere when either one is in the other's row. Only the written local's row is set, which costs one
    // union of words for a write rather than a bit in the row of every live local. The row of a group's root is the
    // union of its members' rows, and `members` has the members.
    const writes = sets[3 * nb + 1 .. 3 * nb + 1 + n];
    const members = sets[3 * nb + 1 + n ..];

    // Collect what each statement and terminator reads and writes of the dense locals. A block's events are
    // `events[ev_start[b]..ev_end[b]]`, with its terminator's event last. The same loop fills `gen` (what each block
    // reads before a write in it) and `kill` (what it writes). A call's destination is handled on its edges
    // (`termOut`).
    const ev_start = try take(u32, alloc, &l.ev_start, blocks.len);
    const ev_end = try take(u32, alloc, &l.ev_end, blocks.len);
    for (in.order) |b| {
        ev_start[b] = @intCast(l.events.items.len);
        for (blocks[b].stmts.items) |*s| {
            switch (s.kind) {
                .nop, .breakpoint => continue,
                else => {},
            }
            try co.stmt(s);
            try co.record(false, &gen[b], &kill[b]);
        }
        const t = &blocks[b].term.?;
        try co.term(t);
        try co.record(true, &gen[b], &kill[b]);
        ev_end[b] = @intCast(l.events.items.len);
    }

    const events = l.events.items;
    // Value liveness to a fixed point. The blocks are visited in reverse layout order. After the first round a block is
    // visited again only when the live-in set of a successor changed after the block's last visit. `clock` counts the
    // changes.
    const changed_at = try take(u32, alloc, &l.changed_at, nb);
    const visited_at = try take(u32, alloc, &l.visited_at, nb);
    @memset(changed_at, 0);
    var clock: u32 = 0;
    var first_round = true;
    var changed = true;
    while (changed) : (first_round = false) {
        changed = false;
        var i = in.order.len;
        while (i > 0) {
            i -= 1;
            const b = in.order[i];
            const succs = body.succs(b);
            if (!first_round) {
                const stale = for (succs) |succ| {
                    if (changed_at[succ] > visited_at[b]) break true;
                } else false;
                if (!stale) continue;
            }
            visited_at[b] = clock;
            const term_ev = events[ev_end[b] - 1];
            co.termOut(succs, term_ev, live_in, &live, null);
            subtract(&live, kill[b]);
            live.setUnion(gen[b]);
            if (!live.eql(live_in[b])) {
                @memcpy(live_in[b].masks[0..words_per], live.masks[0..words_per]);
                clock += 1;
                changed_at[b] = clock;
                changed = true;
            }
        }
    }

    // Interference.
    for (in.order) |b| {
        const evs = events[ev_start[b]..ev_end[b]];
        const nst = evs.len - 1;
        co.termOut(body.succs(b), evs[nst], live_in, &live, writes);
        co.transfer(evs[nst], &live, !evs[nst].call_dest);
        var si = nst;
        while (si > 0) {
            si -= 1;
            co.interfere(evs[si], &live, writes);
            co.transfer(evs[si], &live, true);
        }
        if (b == mir.entry_block) {
            // The parameters are written before the entry.
            for (1..1 + body.num_params) |p| {
                const d = dense[p];
                if (d != none) writes[d].setUnion(live);
            }
        }
    }

    // Merge the groups of each copy, in program order.
    const parent = try take(u32, alloc, &l.parent, n);
    const fixed = try take(LocalId, alloc, &l.fixed, n);
    const sp_type = try take(?*cy.Type, alloc, &l.sp_type, n);
    const sp_mixed = try take(bool, alloc, &l.sp_mixed, n);
    @memset(sp_mixed, false);
    const no_sp = try take(bool, alloc, &l.no_sp, n);
    for (0..n) |i| {
        const x = l.locals.items[i];
        parent[i] = @intCast(i);
        members[i].set(i);
        fixed[i] = if (x < first) x else none;
        sp_type[i] = if (in.stack_ptrs[x]) body.locals.items[x].type else null;
        no_sp[i] = !in.stack_ptrs[x];
    }
    for (l.pairs.items) |p| {
        const a = co.find(dense[p.dst]);
        const b = co.find(dense[p.src]);
        if (a == b or intersects(writes[a], members[b]) or intersects(writes[b], members[a])) continue;
        if (fixed[a] != none and fixed[b] != none) continue;
        const sp: ?*cy.Type = sp_type[a] orelse sp_type[b];
        const sp_mix = sp_mixed[a] or sp_mixed[b] or
            (sp_type[a] != null and sp_type[b] != null and !sameLayout(sp_type[a].?, sp_type[b].?));
        const nsp = no_sp[a] or no_sp[b];
        const param = if (fixed[a] != none) fixed[a] else fixed[b];
        if (param != none) {
            // The pointer layout marks the parameter's registers in every site, as its type says.
            if (in.stack_ptrs[param]) {
                if (nsp or sp_mix or !sameLayout(sp.?, body.locals.items[param].type)) continue;
            } else if (sp != null) continue;
        }
        // The root with a parameter stays the root.
        const root, const other = if (fixed[b] != none) .{ b, a } else .{ a, b };
        parent[other] = root;
        fixed[root] = param;
        sp_type[root] = sp;
        sp_mixed[root] = sp_mix;
        no_sp[root] = nsp;
        writes[root].setUnion(writes[other]);
        members[root].setUnion(members[other]);
    }

    // A group with a parameter is named by the parameter, another group by the local of its root.
    for (0..n) |i| {
        const r = co.find(@intCast(i));
        group[l.locals.items[i]] = if (fixed[r] != none) fixed[r] else l.locals.items[r];
    }
}

