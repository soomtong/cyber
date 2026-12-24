//! Reads a place in memory once while it cannot have changed (step 2 of `docs/specs/2026-12-24-jit-plan.md`).
//! `self.nodes[a] > self.nodes[b]` reads the length and the buffer of `nodes` for each index. The first read goes to a
//! new local here, and the later ones copy the local.
//!
//! What is known goes along a block and into the blocks that only it leads to, as in `mir_prop.propagate`, which has to
//! run first: it goes through the start of an object in place of the address of a part, so that two reads of one place
//! look the same. Every write through a pointer, call and destructor can change any place, whatever its type: a
//! `Ptr[T]` can point anywhere.

const std = @import("std");
const cy = @import("cyber.zig");
const mir = cy.mir;
const mir_opt = @import("mir_opt.zig");
const LocalId = mir.LocalId;
const BlockId = mir.BlockId;

const none = std.math.maxInt(u32);

/// The most reads that are known at one point. The oldest one goes first.
const max_loads = 32;

/// The first read of a place.
const Load = struct {
    place: mir.Place,
    op: *mir.Operand,
    block: BlockId,
    /// The statement with the read, or the number of statements for the terminator.
    stmt: u32,
    /// The local that holds the value, made when a second read finds it.
    local: LocalId = none,
};

/// The working lists, kept from one body to the next (`mir_bc.Cache`).
pub const Lists = struct {
    preds: std.ArrayList(u32) = .empty,
    loads: std.ArrayList(Load) = .empty,
    /// The indexes in `loads` of the reads that are known here.
    known: std.ArrayList(u32) = .empty,
    /// `known` at the end of the blocks on the stack.
    saved: std.ArrayList(u32) = .empty,
    stack: std.ArrayList(Visit) = .empty,
    /// The loads that got a local.
    held: std.ArrayList(u32) = .empty,
    stmts: std.ArrayList(mir.Stmt) = .empty,
    marks: std.ArrayList(mir.Mark) = .empty,

    const Visit = struct { block: BlockId, start: u32 = 0, len: u32 = 0 };

    pub fn deinit(self: *Lists, alloc: std.mem.Allocator) void {
        inline for (@typeInfo(Lists).@"struct".field_names) |name| @field(self, name).deinit(alloc);
    }
};

/// Needs the successors of the body (`Body.buildSuccs`). `addressed`: the locals whose address is taken. Returns whether
/// a read went away.
pub fn reuseLoads(alloc: std.mem.Allocator, body: *mir.Body, addressed: []const bool, l: *Lists) !bool {
    const nb = body.blocks.items.len;
    try l.preds.resize(alloc, nb);
    const preds = l.preds.items;
    @memset(preds, 0);
    for (body.succ_list.items) |s| preds[s] += 1;
    // The entry has a way in from outside.
    preds[mir.entry_block] = none;

    l.loads.items.len = 0;
    l.held.items.len = 0;
    var r: Reuse = .{ .alloc = alloc, .body = body, .addressed = addressed, .l = l };
    for (0..nb) |root| {
        if (preds[root] == 1 or body.blocks.items[root].dead) continue;
        l.saved.items.len = 0;
        l.stack.items.len = 0;
        try l.stack.append(alloc, .{ .block = @intCast(root) });
        while (l.stack.pop()) |v| {
            l.known.items.len = 0;
            try l.known.appendSlice(alloc, l.saved.items[v.start..][0..v.len]);
            // Only the blocks that the same block leads to read the same ones, and they are next on the stack.
            const top = l.stack.getLastOrNull();
            l.saved.items.len = v.start + if (top != null and top.?.start == v.start) v.len else 0;
            try r.walk(v.block);
            const start: u32 = @intCast(l.saved.items.len);
            const len: u32 = @intCast(l.known.items.len);
            var saved = false;
            for (body.succs(v.block)) |s| {
                if (preds[s] != 1) continue;
                if (!saved) try l.saved.appendSlice(alloc, l.known.items);
                saved = true;
                try l.stack.append(alloc, .{ .block = s, .start = start, .len = len });
            }
        }
    }
    if (l.held.items.len == 0) return false;
    try insertHeld(alloc, body, l);
    return true;
}

const Reuse = struct {
    alloc: std.mem.Allocator,
    body: *mir.Body,
    addressed: []const bool,
    l: *Lists,
    block: BlockId = 0,
    stmt: u32 = 0,

    fn walk(self: *Reuse, b: BlockId) !void {
        const blk = &self.body.blocks.items[b];
        const marks = blk.marks.items;
        self.block = b;
        var mi: usize = 0;
        for (blk.stmts.items, 0..) |*s, si| {
            while (mi < marks.len and marks[mi].at <= si) : (mi += 1) self.forget(marks[mi].local);
            self.stmt = @intCast(si);
            try self.reads(s);
            switch (s.kind) {
                .assign => |*a| self.write(a.place),
                // Its code can write memory.
                .intrinsic => |*x| {
                    self.l.known.items.len = 0;
                    if (x.dest) |d| self.write(d);
                },
                // Only the count of the object changes.
                .retain, .nop, .breakpoint => {},
            }
        }
        while (mi < marks.len) : (mi += 1) self.forget(marks[mi].local);
        self.stmt = @intCast(blk.stmts.items.len);
        switch (blk.term.?.kind) {
            .switch_ => |*s| try self.read(&s.discr),
            .call => |*c| {
                for (c.args) |*o| try self.read(@constCast(o));
                self.l.known.items.len = 0;
            },
            // The consumer runs before the generator goes on.
            .drop, .suspend_, .return_gen => self.l.known.items.len = 0,
            .goto, .return_, .yield_end, .cancel_return, .unreachable_, .panic => {},
        }
    }

    fn reads(self: *Reuse, s: *mir.Stmt) !void {
        switch (s.kind) {
            .assign => |*a| switch (a.rvalue) {
                .use => |*o| try self.read(o),
                .binop => |*b| {
                    try self.read(&b.left);
                    try self.read(&b.right);
                },
                .offset => |*o| {
                    try self.read(&o.base);
                    try self.read(&o.index);
                },
                .compare => |*c| {
                    try self.read(&c.left);
                    try self.read(&c.right);
                },
                .unop => |*u| try self.read(&u.operand),
                .cast => |*c| try self.read(&c.operand),
                .aggregate => |*ag| for (ag.operands) |*o| try self.read(@constCast(o)),
                else => {},
            },
            .intrinsic => |*x| for (x.args) |*o| try self.read(@constCast(o)),
            .retain, .nop, .breakpoint => {},
        }
    }

    fn read(self: *Reuse, op: *mir.Operand) !void {
        if (op.* != .copy) return;
        const p = op.copy;
        if (p.proj.len == 0 or p.proj[0] != .deref) return;
        for (p.proj[1..]) |proj| if (proj != .field) return;
        const t = self.body.placeType(p).?;
        if (t.size() == 0 or t.size() > 8 or t.isManaged()) return;
        switch (t.kind()) {
            .int, .raw, .bool, .float, .pointer => {},
            else => return,
        }
        const l = self.l;
        for (l.known.items) |i| {
            const load = &l.loads.items[i];
            if (!samePlace(load.place, p)) continue;
            if (load.local == none) {
                load.local = try self.body.addLocal(.{ .type = t, .kind = .temp, .name = "", .node = self.nodeAt(load) });
                load.op.* = .{ .copy = .of(load.local) };
                try l.held.append(self.alloc, i);
            }
            op.* = .{ .copy = .of(load.local) };
            return;
        }
        if (l.known.items.len == max_loads) _ = l.known.orderedRemove(0);
        try l.known.append(self.alloc, @intCast(l.loads.items.len));
        try l.loads.append(self.alloc, .{ .place = p, .op = op, .block = self.block, .stmt = self.stmt });
    }

    fn nodeAt(self: *const Reuse, load: *const Load) *cy.ast.Node {
        const b = &self.body.blocks.items[load.block];
        return if (load.stmt < b.stmts.items.len) b.stmts.items[load.stmt].node else b.term.?.node;
    }

    fn write(self: *Reuse, p: mir.Place) void {
        if (mir_opt.hasDeref(p)) {
            self.l.known.items.len = 0;
        } else {
            self.forget(p.local);
        }
    }

    /// Forgets the reads that a new value of the local `x` changes: those through it, and all when a pointer can point
    /// at it.
    fn forget(self: *Reuse, x: LocalId) void {
        const known = &self.l.known;
        if (self.addressed[x]) known.items.len = 0;
        var n: usize = 0;
        for (known.items) |i| {
            if (self.l.loads.items[i].place.local == x) continue;
            known.items[n] = i;
            n += 1;
        }
        known.items.len = n;
    }
};

fn samePlace(p: mir.Place, q: mir.Place) bool {
    if (p.local != q.local or p.proj.len != q.proj.len) return false;
    for (p.proj[1..], q.proj[1..]) |x, y| {
        if (x.field.offset != y.field.offset or x.field.type != y.field.type) return false;
    }
    return true;
}

/// Puts `local = copy place` before the first read of each load that got a local.
fn insertHeld(alloc: std.mem.Allocator, body: *mir.Body, l: *Lists) !void {
    const loads = l.loads.items;
    std.mem.sort(u32, l.held.items, loads, struct {
        fn less(all: []const Load, a: u32, b: u32) bool {
            const x, const y = .{ &all[a], &all[b] };
            if (x.block != y.block) return x.block < y.block;
            if (x.stmt != y.stmt) return x.stmt < y.stmt;
            return a < b;
        }
    }.less);
    var i: usize = 0;
    while (i < l.held.items.len) {
        const b = &body.blocks.items[loads[l.held.items[i]].block];
        const bi = loads[l.held.items[i]].block;
        const stmts = b.stmts.items;
        const marks = b.marks.items;
        l.stmts.items.len = 0;
        l.marks.items.len = 0;
        var mi: usize = 0;
        for (0..stmts.len + 1) |si| {
            while (mi < marks.len and marks[mi].at <= si) : (mi += 1) {
                try l.marks.append(alloc, .{ .at = @intCast(l.stmts.items.len), .local = marks[mi].local, .live = marks[mi].live });
            }
            while (i < l.held.items.len) : (i += 1) {
                const load = &loads[l.held.items[i]];
                if (load.block != bi or load.stmt != si) break;
                const site = if (si < stmts.len) stmts[si].inline_site else b.term.?.inline_site;
                try l.marks.append(alloc, .{ .at = @intCast(l.stmts.items.len), .local = load.local, .live = true });
                try l.stmts.append(alloc, .{
                    .kind = .{ .assign = .{ .place = .of(load.local), .rvalue = .{ .use = .{ .copy = load.place } } } },
                    .node = body.locals.items[load.local].node.?,
                    .inline_site = site,
                });
            }
            if (si < stmts.len) try l.stmts.append(alloc, stmts[si]);
        }
        // Swapped and not copied: the old lists hold the next block.
        std.mem.swap(std.ArrayList(mir.Stmt), &b.stmts, &l.stmts);
        std.mem.swap(std.ArrayList(mir.Mark), &b.marks, &l.marks);
    }
}
