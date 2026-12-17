//! Register coalescing for the MIR → bytecode generator (`mir_bc.zig`), step 2 of
//! `docs/specs/2026-12-14-mid-ir-plan.md`. A copy `d = s` of one local to another (see below) costs a `mov`. When `d` and `s` never hold different values where both are needed,
//! they can share registers and the `mov` goes away (`bc_emit.push_mov` skips a move to itself).
//!
//! - Interference. A backward data flow over the body gives the locals whose value is needed later (value
//!   liveness, not storage). A local written where another one is live interferes with it, except when the write
//!   is a copy of that one: then both hold the same value (Chaitin). A local written by any other statement also
//!   interferes with the locals the statement reads, so an instruction sequence that writes part of its
//!   destination before it reads all its operands still works.
//! - Locals whose address is taken (`&x`, `&x.f`) are left alone: a write through the pointer is not seen here.
//! - Groups. The copies are taken in program order, and two groups merge when no member of one interferes with a
//!   member of the other. Members of a group are live, by storage, in the hull of their ranges, which `assignRegs`
//!   gives one set of registers.
//! - A parameter keeps the register the call convention gives it, so a group with a parameter takes that register.
//!   Two parameters never merge. The frame's pointer layout marks the parameters once (`emit.beginFunc`) below the
//!   registers that a site layout resets, so a member joins a parameter only when the layout is right for it too:
//!   neither may hold a stack pointer, or both may and have one type.
//! - A copy is a `use` or a `bitcast` between types of one size. Not a `trunc`: an instruction can extend a narrow
//!   operand in its register, which would change a wider value that shares it.

const std = @import("std");
const cy = @import("cyber.zig");
const mir = cy.mir;
const LocalId = mir.LocalId;
const BlockId = mir.BlockId;

const none = std.math.maxInt(u32);

/// With more locals in copies than this, the rest are left alone: the interference matrix grows with the square.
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
    /// The type of the members that may hold a stack pointer, of each root: `null` when none may.
    sp_type: std.ArrayList(?*cy.Type) = .empty,
    /// Whether the members of each root that may hold a stack pointer have different types.
    sp_mixed: std.ArrayList(bool) = .empty,
    /// Whether a member of each root can not hold a stack pointer.
    no_sp: std.ArrayList(bool) = .empty,
    words: std.ArrayList(usize) = .empty,
    sets: std.ArrayList(std.DynamicBitSetUnmanaged) = .empty,
    uses: std.ArrayList(LocalId) = .empty,
    /// The destinations and the arguments of the calls, which the call frames can take in (`liveAfter`).
    frame_locals: std.ArrayList(LocalId) = .empty,
    /// The live-in set of each block, over the dense locals, from the last `coalesce`. Empty when it had none.
    live_in: []std.DynamicBitSetUnmanaged = &.{},

    /// Whether the value of `x` may be needed after the terminator of block `b`: on any edge, the cancel pad too.
    /// True for a local the analysis did not cover.
    pub fn liveAfter(self: *const Lists, body: *const mir.Body, b: BlockId, x: LocalId) bool {
        if (self.live_in.len == 0) return true;
        const d = self.dense.items[x];
        if (d == none) return true;
        var it = body.blocks.items[b].term.?.successors();
        while (it.next()) |s| {
            if (self.live_in[s].isSet(d)) return true;
        }
        return false;
    }

    /// Whether the analysis covers `x`: a local whose address is taken is not, as a write or a read through a pointer
    /// is not seen.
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
        self.frame_locals.deinit(alloc);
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
};

/// What a statement or a terminator reads and writes.
const Info = struct {
    /// The local written in its registers (not through a pointer), or `none`.
    def: LocalId = none,
    /// Whether all of `def` is written.
    whole: bool = false,
    /// `def = src`, a copy of a whole local of the same register size, or `none`.
    copy_src: LocalId = none,
};

const Coalescer = struct {
    alloc: std.mem.Allocator,
    in: Input,
    l: *Lists,
    info: Info = .{},

    fn readPlace(self: *Coalescer, p: mir.Place) !void {
        try self.l.uses.append(self.alloc, p.local);
        for (p.proj) |proj| {
            if (proj == .index) try self.l.uses.append(self.alloc, proj.index);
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
            if (proj == .index) try self.l.uses.append(self.alloc, proj.index);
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
            if (proj == .index) try self.l.uses.append(self.alloc, proj.index);
        }
    }

    /// Fills `info` and `uses` for a statement.
    fn stmt(self: *Coalescer, s: mir.Stmt) !void {
        self.info = .{};
        self.l.uses.items.len = 0;
        switch (s.kind) {
            .assign => |a| {
                try self.writePlace(a.place);
                switch (a.rvalue) {
                    .use => |op| {
                        try self.readOperand(op);
                        if (copyOf(op)) |src| self.setCopy(a.place, src);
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
                            if (copyOf(x.operand)) |src| self.setCopy(a.place, src);
                        }
                    },
                    .borrow => |x| try self.borrowPlace(x.place),
                    .aggregate => |x| try self.readOperands(x.operands),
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
            .storage_live, .storage_dead, .nop, .breakpoint => {},
        }
    }

    fn setCopy(self: *Coalescer, dst: mir.Place, src: LocalId) void {
        if (dst.proj.len != 0 or dst.local == src) return;
        if (self.in.sizes[dst.local] != self.in.sizes[src]) return;
        const locals = self.in.body.locals.items;
        if (locals[dst.local].type.size() != locals[src].type.size()) return;
        self.info.copy_src = src;
    }

    /// Fills `info` and `uses` for a terminator.
    fn term(self: *Coalescer, t: mir.Terminator) !void {
        self.info = .{};
        self.l.uses.items.len = 0;
        switch (t.kind) {
            .goto, .return_, .return_gen, .yield_end, .cancel_return, .unreachable_, .panic => {},
            .switch_ => |s| try self.readOperand(s.discr),
            .drop => |d| try self.readPlace(d.place),
            .call => |c| {
                switch (c.callee) {
                    .func => {},
                    .ptr, .func_union, .extern_ptr, .gen_next, .gen_end, .fiber_resume => |op| try self.readOperand(op),
                    .trait => |x| try self.readOperand(x.recv),
                }
                try self.readOperands(c.args);
                if (c.dest) |d| try self.writePlace(d);
            },
            .suspend_ => |s| if (s.value) |op| try self.readOperand(op),
        }
    }

    fn dense(self: *const Coalescer, x: LocalId) u32 {
        return self.l.dense.items[x];
    }

    /// Backward transfer of the info just collected. `kill`: the write ends what was live of the local after it.
    fn transfer(self: *Coalescer, live: *std.DynamicBitSetUnmanaged, kill: bool) void {
        if (kill and self.info.def != none and self.info.whole) {
            const d = self.dense(self.info.def);
            if (d != none) live.unset(d);
        }
        for (self.l.uses.items) |u| {
            const d = self.dense(u);
            if (d != none) live.set(d);
        }
    }

    /// Collects the info of a terminator, records what its write interferes with when `matrix` is given, and makes
    /// `live` what is live before it. The destination of a call is written on the edge to `next` only: a cancel
    /// pad sees the value it had before.
    fn termBackward(self: *Coalescer, t: mir.Terminator, live_in: []std.DynamicBitSetUnmanaged,
        live: *std.DynamicBitSetUnmanaged, matrix: ?[]std.DynamicBitSetUnmanaged) !void {
        try self.term(t);
        live.setRangeValue(.{ .start = 0, .end = live.bit_length }, false);
        const d = if (self.info.def != none and self.info.whole) self.dense(self.info.def) else none;
        if (t.kind == .call and d != none) {
            var it = t.successors();
            live.setUnion(live_in[it.next().?]);
            if (matrix) |m| self.interfere(live, m);
            live.unset(d);
            while (it.next()) |s| live.setUnion(live_in[s]);
            self.transfer(live, false);
            return;
        }
        var it = t.successors();
        while (it.next()) |s| live.setUnion(live_in[s]);
        if (matrix) |m| self.interfere(live, m);
        self.transfer(live, true);
    }

    /// Records what the write of the info just collected interferes with: `live` is what is live after it.
    fn interfere(self: *Coalescer, live: *const std.DynamicBitSetUnmanaged, matrix: []std.DynamicBitSetUnmanaged) void {
        if (self.info.def == none) return;
        const d = self.dense(self.info.def);
        if (d == none) return;
        const src: u32 = if (self.info.copy_src != none) self.dense(self.info.copy_src) else none;
        var it = live.iterator(.{});
        while (it.next()) |x| {
            if (x == d or x == src) continue;
            matrix[d].set(x);
            matrix[x].set(d);
        }
        if (self.info.copy_src == none) {
            for (self.l.uses.items) |u| {
                const x = self.dense(u);
                if (x == none or x == d) continue;
                matrix[d].set(x);
                matrix[x].set(d);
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

fn hasDeref(p: mir.Place) bool {
    for (p.proj) |proj| {
        if (proj == .deref) return true;
    }
    return false;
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

/// Groups the locals that can share registers. `group[x]` gets the local whose registers `x` takes: a parameter in
/// the group, or else any member, the same for all of them. A local in no group gets itself.
pub fn coalesce(alloc: std.mem.Allocator, in: Input, l: *Lists, group: []LocalId) !void {
    const body = in.body;
    const nl = body.locals.items.len;
    for (group, 0..) |*g, x| g.* = @intCast(x);

    var co: Coalescer = .{ .alloc = alloc, .in = in, .l = l };
    const addressed = try take(bool, alloc, &l.addressed, nl);
    @memset(addressed, false);
    l.pairs.items.len = 0;
    l.frame_locals.items.len = 0;
    l.live_in = &.{};
    const blocks = body.blocks.items;
    for (in.order) |b| {
        for (blocks[b].stmts.items) |s| {
            try co.stmt(s);
            if (co.info.copy_src != none) try l.pairs.append(alloc, .{ .dst = co.info.def, .src = co.info.copy_src });
        }
        const t = blocks[b].term.?;
        try co.term(t);
        if (t.kind == .call) {
            const call = t.kind.call;
            if (call.dest) |d| {
                if (d.proj.len == 0) try l.frame_locals.append(alloc, d.local);
            }
            for (call.args) |arg| {
                if (copyOf(arg)) |x| try l.frame_locals.append(alloc, x);
            }
        }
    }

    // The locals of the copies that can share registers.
    const first = body.firstFree();
    const dense = try take(u32, alloc, &l.dense, nl);
    @memset(dense, none);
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
    for (l.frame_locals.items) |x| {
        if (!in.eligible[x] or addressed[x] or x < first or dense[x] != none) continue;
        if (l.locals.items.len == max_locals) break;
        dense[x] = @intCast(l.locals.items.len);
        try l.locals.append(alloc, x);
    }
    const n = l.locals.items.len;
    if (n == 0) return;

    // The sets: the live-in set of each block, `live`, and a row of the matrix for each dense local.
    const nb = blocks.len;
    const words_per = (n + @bitSizeOf(usize) - 1) / @bitSizeOf(usize);
    const num_sets = nb + 1 + n;
    const words = try take(usize, alloc, &l.words, words_per * num_sets);
    @memset(words, 0);
    const sets = try take(std.DynamicBitSetUnmanaged, alloc, &l.sets, num_sets);
    for (sets, 0..) |*s, i| s.* = .{ .bit_length = n, .masks = words[i * words_per ..].ptr };
    const live_in = sets[0..nb];
    l.live_in = live_in;
    var live = sets[nb];
    const matrix = sets[nb + 1 ..];

    // Value liveness to a fixed point, the blocks in reverse layout order.
    var changed = true;
    while (changed) {
        changed = false;
        var i = in.order.len;
        while (i > 0) {
            i -= 1;
            const b = in.order[i];
            try co.termBackward(blocks[b].term.?, live_in, &live, null);
            const stmts = blocks[b].stmts.items;
            var si = stmts.len;
            while (si > 0) {
                si -= 1;
                try co.stmt(stmts[si]);
                co.transfer(&live, true);
            }
            if (!live.eql(live_in[b])) {
                live_in[b].setRangeValue(.{ .start = 0, .end = n }, false);
                live_in[b].setUnion(live);
                changed = true;
            }
        }
    }

    // Interference.
    for (in.order) |b| {
        try co.termBackward(blocks[b].term.?, live_in, &live, matrix);
        const stmts = blocks[b].stmts.items;
        var si = stmts.len;
        while (si > 0) {
            si -= 1;
            try co.stmt(stmts[si]);
            co.interfere(&live, matrix);
            co.transfer(&live, true);
        }
        if (b == mir.entry_block) {
            // The parameters are written before the entry.
            for (1..1 + body.num_params) |p| {
                const d = dense[p];
                if (d == none) continue;
                var it = live.iterator(.{});
                while (it.next()) |x| {
                    if (x == d) continue;
                    matrix[d].set(x);
                    matrix[x].set(d);
                }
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
        fixed[i] = if (x < first) x else none;
        sp_type[i] = if (in.stack_ptrs[x]) body.locals.items[x].type else null;
        no_sp[i] = !in.stack_ptrs[x];
    }
    for (l.pairs.items) |p| {
        const a = co.find(dense[p.dst]);
        const b = co.find(dense[p.src]);
        if (a == b or matrix[a].isSet(b)) continue;
        if (fixed[a] != none and fixed[b] != none) continue;
        const sp: ?*cy.Type = sp_type[a] orelse sp_type[b];
        const sp_mix = sp_mixed[a] or sp_mixed[b] or (sp_type[a] != null and sp_type[b] != null and sp_type[a] != sp_type[b]);
        const nsp = no_sp[a] or no_sp[b];
        const param = if (fixed[a] != none) fixed[a] else fixed[b];
        if (param != none) {
            // The pointer layout marks the parameter's registers in every site, as its type says.
            if (in.stack_ptrs[param]) {
                if (nsp or sp_mix or sp != body.locals.items[param].type) continue;
            } else if (sp != null) continue;
        }
        // The root with a parameter stays the root.
        const root, const other = if (fixed[b] != none) .{ b, a } else .{ a, b };
        parent[other] = root;
        fixed[root] = param;
        sp_type[root] = sp;
        sp_mixed[root] = sp_mix;
        no_sp[root] = nsp;
        matrix[root].setUnion(matrix[other]);
        var it = matrix[other].iterator(.{});
        while (it.next()) |x| matrix[x].set(root);
    }

    // A parameter root names its group. Another root names it by any member: the root's local.
    for (0..n) |i| {
        const r = co.find(@intCast(i));
        group[l.locals.items[i]] = if (fixed[r] != none) fixed[r] else l.locals.items[r];
    }
}

