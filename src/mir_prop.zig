//! Passes the values of locals on before the bytecode is generated (step 2 of
//! `docs/specs/2026-12-24-jit-plan.md`). An inlined call leaves many copies: its parameters, the parts of `self` and the
//! `?T` of a `next`. `mir_coalesce` removes a copy whose two locals can share registers. These passes also remove the
//! ones where the source goes on, like a loop counter that is an argument.
//!
//! - `scalarize` splits a local that is only made from its parts and read by its parts into one local for each part.
//! - `propagate` reads the source of a copy in place of the copy while neither has changed, and a small constant in
//!   place of a local that holds it. The facts are kept along a block and into the blocks that only it leads to.
//!   A comparison that an earlier branch has decided becomes a constant: `xs[i]` in `while i < xs.len()` needs no
//!   check of its own when `i` cannot be negative.
//! - `removeDead` removes the writes of locals that nothing reads, and all of a local that nothing uses.

const std = @import("std");
const cy = @import("cyber.zig");
const mir = cy.mir;
const mir_opt = @import("mir_opt.zig");
const mir_flow = @import("mir_flow.zig");
const bc_emit = @import("bc_emit.zig");
const LocalId = mir.LocalId;
const BlockId = mir.BlockId;

const none = std.math.maxInt(u32);

/// The most parts of a local that `scalarize` splits.
const max_parts = 8;
/// The largest value that is split, or that is read from the source of its copy: a larger one stays in registers for
/// longer when its source is read later, and the frame grows.
const max_size = 64;
/// The most facts, and the most `Less`, that are kept. The oldest one goes first.
const max_facts = 32;

const Part = struct { off: u32, type: *cy.Type, local: LocalId = none };

/// `dst` holds at byte `off` what `src` holds.
const Fact = struct {
    dst: LocalId,
    off: u32,
    size: u32,
    type: *cy.Type,
    /// A `copy` of a place in registers, or a constant.
    src: mir.Operand,
    /// The bytes of the source local. `src_local` is `none` for a constant.
    src_local: LocalId = none,
    src_off: u32 = 0,
    /// The source has another type of the same size: only what it points at is read through it.
    cast: bool = false,
    /// `dst` holds the address of `src`, a place behind the pointer in `src_local`: only what `dst` points at is read
    /// through it.
    addr: bool = false,
};

/// `left < right` holds here, as signed or as unsigned 64-bit integers.
const Less = struct {
    left: mir.Operand,
    right: mir.Operand,
    unsigned: bool,
};

/// The comparison that a local holds the result of.
const Test = struct {
    local: LocalId = none,
    less: Less = undefined,
    /// The value of the local when `less` holds.
    holds: bool = false,
};

/// The working lists, kept from one body to the next (`mir_bc.Cache`).
pub const Lists = struct {
    /// The locals whose address is taken. `scalarize` finds them for all the passes: no pass takes another address.
    addressed: std.ArrayList(bool) = .empty,
    /// `parts[part_start[x]..][0..part_len[x]]` are the parts of the local `x` (`scalarize`).
    part_start: std.ArrayList(u32) = .empty,
    part_len: std.ArrayList(u8) = .empty,
    parts: std.ArrayList(Part) = .empty,
    /// The locals that `scalarize` cannot split.
    whole: std.ArrayList(bool) = .empty,
    /// The copies of a whole local that has parts to another.
    copies: std.ArrayList([2]LocalId) = .empty,
    stmts: std.ArrayList(mir.Stmt) = .empty,
    marks: std.ArrayList(mir.Mark) = .empty,
    preds: std.ArrayList(u32) = .empty,
    /// `known[x]` is the number of the visit when a fact, a `Less` or the last test names the local `x`.
    known: std.ArrayList(u32) = .empty,
    facts: std.ArrayList(Fact) = .empty,
    /// The facts at the end of the blocks on the stack.
    saved: std.ArrayList(Fact) = .empty,
    /// `less` and `saved_less` are to `Less` what `facts` and `saved` are to `Fact`.
    less: std.ArrayList(Less) = .empty,
    saved_less: std.ArrayList(Less) = .empty,
    /// The locals that never hold a negative number (`Prop.notNegative`).
    not_neg: std.ArrayList(bool) = .empty,
    stack: std.ArrayList(Visit) = .empty,
    reads: std.ArrayList(u32) = .empty,
    writes: std.ArrayList(u32) = .empty,
    /// The locals that lost their last read (`removeDead`).
    freed: std.ArrayList(LocalId) = .empty,
    ended: std.ArrayList(u32) = .empty,

    const Visit = struct {
        block: BlockId,
        start: u32 = 0,
        len: u32 = 0,
        less_start: u32 = 0,
        less_len: u32 = 0,
        /// What the branch to the block tells.
        edge: ?Less = null,
    };

    pub fn deinit(self: *Lists, alloc: std.mem.Allocator) void {
        inline for (@typeInfo(Lists).@"struct".field_names) |name| @field(self, name).deinit(alloc);
    }
};

/// The hidden local that holds what `main` returns. The host reads it from its registers after the main block
/// (`sema.sema_program`).
fn isMainResult(body: *const mir.Body, x: mir.Local) bool {
    return body.kind == .main and x.kind == .user and std.mem.eql(u8, x.name, "_main_res");
}

// ------------------------------------------------------------------------------------------------- scalarize

/// Splits locals into their parts. A local is split when every write of the whole local makes it from its parts
/// (`init`, `init_case`) or copies another local that is split too, and every other use is of one part or of something
/// behind it. A local whose address is taken, or that is passed or dropped as a whole, is left alone.
/// Also finds the locals whose address is taken (`Lists.addressed`), since it looks at every statement.
pub fn scalarize(alloc: std.mem.Allocator, body: *mir.Body, l: *Lists) !void {
    const nl = body.locals.items.len;
    const first = body.firstFree();
    try l.part_len.resize(alloc, nl);
    try l.part_start.resize(alloc, nl);
    @memset(l.part_len.items, 0);
    l.parts.items.len = 0;
    try l.whole.resize(alloc, nl);
    for (l.whole.items, body.locals.items) |*w, local| w.* = isMainResult(body, local);

    l.copies.items.len = 0;
    try l.addressed.resize(alloc, nl);
    @memset(l.addressed.items, false);

    var any = false;
    for (body.blocks.items) |*b| {
        for (b.stmts.items) |*s| {
            if (s.kind != .assign) continue;
            const a = &s.kind.assign;
            if (a.rvalue == .borrow) {
                const p = &a.rvalue.borrow.place;
                if (!mir_opt.hasDeref(p.*)) l.addressed.items[p.local] = true;
                continue;
            }
            if (a.place.proj.len != 0) continue;
            switch (a.rvalue) {
                .aggregate => if (a.place.local >= first and try collectParts(alloc, body, l, a.place.local, &a.rvalue)) {
                    any = true;
                } else {
                    l.whole.items[a.place.local] = true;
                },
                .use => |op| if (copyOf(op)) |src| {
                    const t = body.locals.items[src].type;
                    switch (t.kind()) {
                        .struct_t, .option, .result, .choice => {},
                        else => continue,
                    }
                    if (a.place.local < first or src < first or src == a.place.local or t.size() > max_size) {
                        l.whole.items[a.place.local] = true;
                        l.whole.items[src] = true;
                    } else {
                        try l.copies.append(alloc, .{ a.place.local, src });
                    }
                },
                else => {},
            }
        }
    }
    if (!any) return;
    // The two locals of a copy get the same parts.
    var changed = true;
    while (changed) {
        changed = false;
        for (l.copies.items) |p| {
            for ([_][2]LocalId{ p, .{ p[1], p[0] } }) |q| {
                if (l.whole.items[q[0]] or l.whole.items[q[1]]) continue;
                for (0..l.part_len.items[q[1]]) |i| {
                    const part = partsOf(l, q[1])[i];
                    switch (try addPart(alloc, l, q[0], part.off, part.type)) {
                        .new => changed = true,
                        .same => {},
                        .none => l.whole.items[q[0]] = true,
                    }
                }
            }
        }
    }

    var check: PartCheck = .{ .l = l };
    for (body.blocks.items) |*b| {
        for (b.stmts.items) |*s| {
            if (s.kind == .assign) {
                const a = &s.kind.assign;
                if (a.place.proj.len == 0 and l.part_len.items[a.place.local] != 0) switch (a.rvalue) {
                    .aggregate => |ag| {
                        // The parts are written one after the other, so no operand can read the local.
                        for (ag.operands) |*op| {
                            try mir_opt.opPlace(op, &check);
                            switch (op.*) {
                                .copy, .move => |p| if (p.local == a.place.local) check.keep(p.local),
                                .constant => {},
                            }
                        }
                        continue;
                    },
                    .use => |op| if (copyOf(op) != null) continue,
                    .undef => continue,
                    else => {},
                };
            }
            try mir_opt.stmtPlaces(s, &check);
        }
        try mir_opt.termPlaces(&b.term.?, &check);
    }
    changed = true;
    while (changed) {
        changed = false;
        for (l.copies.items) |p| {
            if (l.whole.items[p[0]] == l.whole.items[p[1]]) continue;
            l.whole.items[p[0]] = true;
            l.whole.items[p[1]] = true;
            changed = true;
        }
    }

    any = false;
    for (first..nl) |x| {
        if (l.whole.items[x]) l.part_len.items[x] = 0;
        const n = l.part_len.items[x];
        if (n == 0) continue;
        any = true;
        const from = body.locals.items[x];
        // The address of a split local is not taken.
        for (partsOf(l, @intCast(x))) |*p| {
            try l.addressed.append(alloc, false);
            p.local = try body.addLocal(.{ .type = p.type, .kind = from.kind, .name = from.name, .node = from.node });
        }
    }
    if (!any) return;

    var rewrite: PartRewrite = .{ .l = l, .nl = nl };
    for (body.blocks.items) |*b| {
        l.stmts.items.len = 0;
        l.marks.items.len = 0;
        const marks = b.marks.items;
        var mi: usize = 0;
        for (b.stmts.items, 0..) |*s, si| {
            mi = try splitMarks(alloc, l, nl, marks, mi, si);
            if (s.kind == .assign) {
                const a = s.kind.assign;
                if (a.place.proj.len == 0 and a.place.local < nl and l.part_len.items[a.place.local] != 0) {
                    const parts = partsOf(l, a.place.local);
                    switch (a.rvalue) {
                        // The parts hold unknown values from here on, which `keepsNotNegative` has to see.
                        .undef => for (parts) |p| {
                            var res = s.*;
                            res.kind = .{ .assign = .{ .place = .of(p.local), .rvalue = .{ .undef = p.type } } };
                            try l.stmts.append(alloc, res);
                        },
                        .use => |op| {
                            const move = op == .move;
                            const src = copyOf(op).?;
                            for (parts) |p| {
                                const from = for (partsOf(l, src)) |q| {
                                    if (q.off == p.off) break mir.Place.of(q.local);
                                } else return error.Unexpected;
                                try pushPart(alloc, l, s.*, p.local, if (move) .{ .move = from } else .{ .copy = from });
                            }
                        },
                        // The constants last: a value is best made right before the copy that takes it.
                        .aggregate => |ag| for ([_]bool{ false, true }) |constants| {
                            for (ag.operands, 0..) |*op, i| {
                                if ((op.* == .constant) != constants or body.operandType(op.*).?.size() == 0) continue;
                                const off = partOffset(ag.type, i);
                                const part = for (parts) |p| {
                                    if (p.off == off) break p.local;
                                } else return error.Unexpected;
                                try mir_opt.opPlace(op, &rewrite);
                                try pushPart(alloc, l, s.*, part, op.*);
                            }
                        },
                        else => return error.Unexpected,
                    }
                    continue;
                }
            }
            try mir_opt.stmtPlaces(s, &rewrite);
            try l.stmts.append(alloc, s.*);
        }
        _ = try splitMarks(alloc, l, nl, marks, mi, b.stmts.items.len);
        try mir_opt.termPlaces(&b.term.?, &rewrite);
        // Swapped and not copied: the old lists hold the next block.
        std.mem.swap(std.ArrayList(mir.Stmt), &b.stmts, &l.stmts);
        std.mem.swap(std.ArrayList(mir.Mark), &b.marks, &l.marks);
    }
}

/// Adds `part = op` in place of the statement `s`.
fn pushPart(alloc: std.mem.Allocator, l: *Lists, s: mir.Stmt, part: LocalId, op: mir.Operand) !void {
    var res = s;
    res.kind = .{ .assign = .{ .place = .of(part), .rvalue = .{ .use = op } } };
    try l.stmts.append(alloc, res);
}

/// Copies the markers before the statement `si`, those of a split local for each part.
fn splitMarks(alloc: std.mem.Allocator, l: *Lists, nl: usize, marks: []const mir.Mark, i: usize, si: usize) !usize {
    var j = i;
    const at: u32 = @intCast(l.stmts.items.len);
    while (j < marks.len and marks[j].at <= si) : (j += 1) {
        const m = marks[j];
        const n = if (m.local < nl) l.part_len.items[m.local] else 0;
        if (n == 0) {
            try l.marks.append(alloc, .{ .at = at, .local = m.local, .live = m.live });
            continue;
        }
        for (partsOf(l, m.local)) |p| {
            try l.marks.append(alloc, .{ .at = at, .local = p.local, .live = m.live });
        }
    }
    return j;
}

/// The byte offset of the operand `i` of an aggregate of a type that `collectParts` takes.
fn partOffset(t: *cy.Type, i: usize) u32 {
    if (t.kind() == .struct_t) return @intCast(t.cast(.struct_t).fields()[i].offset);
    return @intCast(8 * i);
}

/// Adds the parts that `rv` writes to the parts of the local `x`. Returns false when `x` cannot be split.
fn collectParts(alloc: std.mem.Allocator, body: *mir.Body, l: *Lists, x: LocalId, rv: *const mir.Rvalue) !bool {
    const ag = rv.aggregate;
    if (ag.box != null or ag.kind == .init_zero or ag.type.size() > max_size) return false;
    switch (ag.type.kind()) {
        .struct_t => if (ag.type.cast(.struct_t).fields().len != ag.operands.len) return false,
        .option, .result, .choice => if (ag.operands.len > 2) return false,
        else => return false,
    }
    for (ag.operands, 0..) |op, i| {
        const t = body.operandType(op).?;
        if (t.size() == 0) continue;
        if (try addPart(alloc, l, x, partOffset(ag.type, i), t) == .none) return false;
    }
    return l.part_len.items[x] > 0;
}

/// Adds a part to the local `x`. `none`: there is no room, or `x` has a part of another type there, as in two cases with
/// payloads of different types.
fn addPart(alloc: std.mem.Allocator, l: *Lists, x: LocalId, off: u32, t: *cy.Type) !enum { new, same, none } {
    for (partsOf(l, x)) |p| {
        if (p.off == off) return if (p.type == t) .same else .none;
    }
    const len = &l.part_len.items[x];
    if (len.* == max_parts) return .none;
    // The parts of one local lie together, so there is room for all when the first is added.
    if (len.* == 0) {
        l.part_start.items[x] = @intCast(l.parts.items.len);
        try l.parts.appendNTimes(alloc, undefined, max_parts);
    }
    l.parts.items[l.part_start.items[x] + len.*] = .{ .off = off, .type = t };
    len.* += 1;
    return .new;
}

fn partsOf(l: *const Lists, x: LocalId) []Part {
    const len = l.part_len.items[x];
    if (len == 0) return &.{};
    return l.parts.items[l.part_start.items[x]..][0..len];
}

/// A moved local is only read again as the number that a fact tells about.
fn asCopy(op: mir.Operand) mir.Operand {
    return if (op == .move) .{ .copy = op.move } else op;
}

fn sameOperand(a: mir.Operand, b: mir.Operand) bool {
    if (a == .constant and b == .constant) return a.constant.bits == b.constant.bits;
    if (a != .copy or b != .copy) return false;
    const p, const q = .{ a.copy, b.copy };
    if (p.local != q.local or p.proj.len != q.proj.len) return false;
    for (p.proj, q.proj) |x, y| {
        switch (x) {
            .field => |f| if (y != .field or y.field.offset != f.offset or y.field.type != f.type) return false,
            .deref => if (y != .deref) return false,
            else => return false,
        }
    }
    return true;
}

fn isInt(t: *cy.Type) bool {
    return t.kind() == .int or t.kind() == .raw;
}

fn copyOf(op: mir.Operand) ?LocalId {
    return switch (op) {
        .copy, .move => |p| if (p.proj.len == 0) p.local else null,
        .constant => null,
    };
}

/// The place under the local of a part that a place under the split local becomes, or null when it is not in one part.
fn findPart(l: *const Lists, p: mir.Place) ?mir.Place {
    const parts = partsOf(l, p.local);
    var off: u32 = 0;
    for (p.proj, 0..) |proj, i| {
        if (proj != .field) return null;
        off += proj.field.offset;
        for (parts) |part| {
            if (part.off == off and part.type == proj.field.type) return .{ .local = part.local, .proj = p.proj[i + 1 ..] };
        }
    }
    return null;
}

/// Finds the locals that cannot be split.
const PartCheck = struct {
    l: *Lists,

    pub fn use(self: *PartCheck, p: *mir.Place, kind: anytype) !void {
        for (p.proj) |proj| {
            if (proj == .index) self.keep(proj.index);
        }
        if (self.l.part_len.items[p.local] == 0) return;
        if ((kind == .borrow and !mir_opt.hasDeref(p.*)) or findPart(self.l, p.*) == null) self.keep(p.local);
    }

    fn keep(self: *PartCheck, x: LocalId) void {
        self.l.whole.items[x] = true;
    }
};

const PartRewrite = struct {
    l: *const Lists,
    /// The number of locals before the parts were added.
    nl: usize,

    pub fn use(self: *PartRewrite, p: *mir.Place, kind: anytype) !void {
        _ = kind;
        if (p.local >= self.nl or self.l.part_len.items[p.local] == 0) return;
        p.* = findPart(self.l, p.*) orelse return error.Unexpected;
    }
};

// ------------------------------------------------------------------------------------------------- propagate

/// Reads the source of a copy in place of the copy where neither has changed since. Needs the successors of the body
/// (`Body.buildSuccs`). Returns whether a comparison became a constant.
pub fn propagate(alloc: std.mem.Allocator, body: *mir.Body, l: *Lists) !bool {
    const nb = body.blocks.items.len;
    try l.preds.resize(alloc, nb);
    const preds = l.preds.items;
    @memset(preds, 0);
    for (body.succ_list.items) |s| preds[s] += 1;
    // The entry has a way in from outside.
    preds[mir.entry_block] = none;

    try l.known.resize(alloc, body.locals.items.len);
    @memset(l.known.items, 0);
    var p: Prop = .{ .alloc = alloc, .body = body, .l = l, .addressed = l.addressed.items };
    for (0..nb) |root| {
        if (preds[root] == 1 or body.blocks.items[root].dead) continue;
        l.saved.items.len = 0;
        l.saved_less.items.len = 0;
        l.stack.items.len = 0;
        try l.stack.append(alloc, .{ .block = @intCast(root) });
        while (l.stack.pop()) |v| {
            l.facts.items.len = 0;
            try l.facts.appendSlice(alloc, l.saved.items[v.start..][0..v.len]);
            l.less.items.len = 0;
            try l.less.appendSlice(alloc, l.saved_less.items[v.less_start..][0..v.less_len]);
            // The blocks that are still on the stack were pushed before this one, with their facts below its own. Only
            // the other blocks that the same block leads to read the same ones, and they are next on the stack.
            const top = l.stack.getLastOrNull();
            const shared = top != null and top.?.start == v.start and top.?.less_start == v.less_start;
            l.saved.items.len = v.start + if (shared) v.len else 0;
            l.saved_less.items.len = v.less_start + if (shared) v.less_len else 0;
            if (v.edge) |e| {
                if (l.less.items.len == max_facts) _ = l.less.orderedRemove(0);
                try l.less.append(alloc, e);
            }
            p.last = .{};
            p.visit += 1;
            for (l.facts.items) |*f| p.know(f);
            for (l.less.items) |*f| {
                p.knowOperand(f.left);
                p.knowOperand(f.right);
            }
            try p.block(v.block);
            const less_start: u32 = @intCast(l.saved_less.items.len);
            const start: u32 = @intCast(l.saved.items.len);
            var saved = false;
            for (body.succs(v.block)) |s| {
                if (preds[s] != 1) continue;
                if (!saved) {
                    try l.saved.appendSlice(alloc, l.facts.items);
                    try l.saved_less.appendSlice(alloc, l.less.items);
                }
                saved = true;
                try l.stack.append(alloc, .{
                    .block = s,
                    .start = start,
                    .len = @intCast(l.facts.items.len),
                    .less_start = less_start,
                    .less_len = @intCast(l.less.items.len),
                    .edge = p.edgeTo(v.block, s),
                });
            }
        }
    }
    return p.decided;
}

/// The bytes of a local that a place without a pointer is.
const Range = struct { off: u32, size: u32, type: *cy.Type };

const Prop = struct {
    alloc: std.mem.Allocator,
    body: *mir.Body,
    l: *Lists,
    addressed: []const bool,
    /// The last comparison in the block, while its operands and its result are unchanged.
    last: Test = .{},
    /// Whether a comparison became a constant.
    decided: bool = false,
    has_not_neg: bool = false,
    /// The number of the visit of a block, for `Lists.known`.
    visit: u32 = 0,

    fn know(self: *Prop, f: *const Fact) void {
        self.l.known.items[f.dst] = self.visit;
        if (f.src_local != none) self.l.known.items[f.src_local] = self.visit;
    }

    fn knowOperand(self: *Prop, op: mir.Operand) void {
        switch (op) {
            .copy, .move => |p| self.l.known.items[p.local] = self.visit,
            .constant => {},
        }
    }

    fn knows(self: *const Prop, x: LocalId) bool {
        return self.l.known.items[x] == self.visit;
    }

    fn block(self: *Prop, b: BlockId) !void {
        const blk = &self.body.blocks.items[b];
        const marks = blk.marks.items;
        var mi: usize = 0;
        for (blk.stmts.items, 0..) |*s, si| {
            while (mi < marks.len and marks[mi].at <= si) : (mi += 1) self.kill(marks[mi].local, 0, none);
            try self.stmt(s);
        }
        while (mi < marks.len) : (mi += 1) self.kill(marks[mi].local, 0, none);
        try self.term(&blk.term.?);
    }

    fn stmt(self: *Prop, s: *mir.Stmt) !void {
        switch (s.kind) {
            .assign => |*a| {
                switch (a.rvalue) {
                    .use => |*o| try self.operand(o),
                    .binop => |*b| {
                        try self.operand(&b.left);
                        try self.operand(&b.right);
                    },
                    .offset => |*o| {
                        try self.operand(&o.base);
                        try self.operand(&o.index);
                    },
                    .compare => |*c| {
                        self.compareSources(&c.left, &c.right);
                        try self.operand(&c.left);
                        try self.operand(&c.right);
                    },
                    .unop => |*u| try self.operand(&u.operand),
                    .cast => |*c| try self.operand(&c.operand),
                    .borrow => |*b| try self.pointer(&b.place),
                    .aggregate => |*ag| try self.operands(ag.operands),
                    .closure => |*c| try self.operands(c.captures),
                    .func_union => |*f| try self.operand(&f.operand),
                    .lift => |*f| try self.operand(&f.operand),
                    .trait_obj => |*t| try self.operand(&t.operand),
                    .unwrap_addr => |*u| try self.operand(&u.operand),
                    .string, .func_ptr, .global_addr, .undef => {},
                }
                const is_test = a.rvalue == .compare;
                try self.write(&a.place);
                if (is_test) try self.decide(a.place, &a.rvalue);
                try self.learn(a.place, a.rvalue);
            },
            .retain => |*p| try self.pointer(p),
            .intrinsic => |*x| {
                try self.operands(x.args);
                // These only read memory, so what is known of an addressed local still holds after them.
                switch (x.kind) {
                    .cmp_str, .str_len, .str_byte, .str_order => {},
                    else => self.killAddressed(),
                }
                if (x.dest) |*d| try self.write(d);
            },
            .nop, .breakpoint => {},
        }
    }

    fn term(self: *Prop, t: *mir.Terminator) !void {
        switch (t.kind) {
            .goto, .return_, .yield_end, .cancel_return, .unreachable_, .panic => {},
            // The consumer runs before the generator goes on.
            .return_gen => self.killAddressed(),
            .switch_ => |*s| {
                // The test ends the life of its operand, but the edges still tell what it was (`edgeTo`).
                const last = self.last;
                try self.operand(&s.discr);
                self.last = last;
            },
            .drop => |*d| {
                try self.pointer(&d.place);
                self.killAddressed();
            },
            .suspend_ => |*s| {
                if (s.value) |*o| try self.operand(o);
                self.killAddressed();
            },
            .call => |*c| {
                switch (c.callee) {
                    .func => {},
                    .ptr, .func_union, .extern_ptr, .gen_next, .gen_end, .fiber_resume => |*o| try self.operand(o),
                    .trait => |*tr| try self.operand(&tr.recv),
                }
                try self.operands(c.args);
                self.killAddressed();
                if (c.dest) |*d| try self.write(d);
            },
        }
    }

    fn operands(self: *Prop, ops: []const mir.Operand) !void {
        for (ops) |*o| try self.operand(@constCast(o));
    }

    /// Reads an operand from the source of what it copies.
    fn operand(self: *Prop, op: *mir.Operand) !void {
        switch (op.*) {
            .constant => return,
            .copy, .move => |*p| {
                if (try self.sourceOf(p.*)) |src| {
                    op.* = src;
                    if (op.* == .copy and mir_opt.hasDeref(op.copy)) try self.addrSource(&op.copy);
                    return;
                }
                if (mir_opt.hasDeref(p.*)) try self.addrSource(p);
            },
        }
        // A moved local is not read again (`mir_bc.forwardLen` leaves it unwritten), so nothing may read it from here.
        if (op.* == .move) self.kill(op.move.local, 0, none);
    }

    /// A comparison of two values cast to another type of the same size (the check of an index compares it with the
    /// length as raw bits) compares the values themselves. The condition says how the bits are read.
    fn compareSources(self: *Prop, left: *mir.Operand, right: *mir.Operand) void {
        const l = self.castSource(left.*) orelse return;
        const t = self.body.operandType(l).?;
        if (t.size() != 8 or !isInt(t) or !isInt(self.body.operandType(left.*).?)) return;
        const r: mir.Operand = switch (right.*) {
            .constant => |c| .{ .constant = .{ .type = t, .bits = c.bits } },
            else => self.castSource(right.*) orelse return,
        };
        if (self.body.operandType(r).? != t) return;
        left.* = l;
        right.* = r;
    }

    /// What the whole local `op` was cast from.
    fn castSource(self: *const Prop, op: mir.Operand) ?mir.Operand {
        const x = copyOf(op) orelse return null;
        if (!self.knows(x)) return null;
        for (self.l.facts.items) |*f| {
            if (f.dst == x and f.cast and !f.addr and f.off == 0 and f.type == self.body.locals.items[x].type) return f.src;
        }
        return null;
    }

    /// Reads the pointer that a place goes through from the source of what it copies.
    fn pointer(self: *Prop, p: *mir.Place) !void {
        if (!mir_opt.hasDeref(p.*)) return;
        if (try self.sourceOf(p.*)) |src| p.* = src.copy;
        try self.addrSource(p);
    }

    /// Goes from the start of the object in place of the address of a part of it: `p.*.len` after `p = &h.*.nodes` is
    /// `h.*.nodes.len`. The reads of one place then look the same, and no address is made for them.
    fn addrSource(self: *Prop, p: *mir.Place) !void {
        if (p.proj[0] != .deref or !self.knows(p.local)) return;
        for (self.l.facts.items) |*f| {
            if (f.dst != p.local or !f.addr) continue;
            const src = f.src.copy;
            const proj = try self.body.allocator().alloc(mir.Proj, src.proj.len + p.proj.len - 1);
            @memcpy(proj[0..src.proj.len], src.proj);
            @memcpy(proj[src.proj.len..], p.proj[1..]);
            p.* = .{ .local = src.local, .proj = proj };
            return;
        }
    }

    /// The operand that holds what `p` holds, when a fact tells.
    fn sourceOf(self: *Prop, p: mir.Place) !?mir.Operand {
        if (!self.knows(p.local)) return null;
        var n: usize = 0;
        while (n < p.proj.len and p.proj[n] == .field) n += 1;
        const rest = p.proj[n..];
        if (rest.len != 0 and rest[0] != .deref) return null;
        const range = self.rangeOf(.{ .local = p.local, .proj = p.proj[0..n] }) orelse return null;
        for (self.l.facts.items) |*f| {
            if (f.dst != p.local or f.addr or range.off < f.off or range.off + range.size > f.off + f.size) continue;
            const same = range.off == f.off and range.type == f.type;
            if (f.src == .constant) {
                if (same and rest.len == 0) return f.src;
                continue;
            }
            const src = f.src.copy;
            if (f.cast) {
                if (range.off != f.off or range.size != f.size or rest.len == 0) continue;
                const child = range.type.getRefLikeChild() orelse continue;
                if (self.body.placeType(src).?.getRefLikeChild() != child) continue;
            }
            if (same or f.cast) {
                if (rest.len == 0) return f.src;
                if (src.proj.len == 0) return .{ .copy = .{ .local = src.local, .proj = rest } };
                const proj = try self.body.allocator().alloc(mir.Proj, src.proj.len + rest.len);
                @memcpy(proj[0..src.proj.len], src.proj);
                @memcpy(proj[src.proj.len..], rest);
                return .{ .copy = .{ .local = src.local, .proj = proj } };
            }
            // A part of what was copied. It has to be whole registers of the source too.
            const off = f.src_off + range.off - f.off;
            if (off % 8 != 0 or range.size % 8 != 0) continue;
            const proj = try self.body.allocator().alloc(mir.Proj, 1 + rest.len);
            proj[0] = .{ .field = .{ .offset = off, .type = range.type } };
            @memcpy(proj[1..], rest);
            return .{ .copy = .{ .local = src.local, .proj = proj } };
        }
        return null;
    }

    /// The bytes of a place that is a local or a field of one, or null for another place.
    fn rangeOf(self: *const Prop, p: mir.Place) ?Range {
        var off: u32 = 0;
        var t = self.body.locals.items[p.local].type;
        for (p.proj) |proj| {
            if (proj != .field) return null;
            off += @intCast(proj.field.offset);
            t = proj.field.type;
        }
        return .{ .off = off, .size = @intCast(t.size()), .type = t };
    }

    /// Forgets what a write of `p` changes.
    fn write(self: *Prop, p: *mir.Place) !void {
        try self.pointer(p);
        if (mir_opt.hasDeref(p.*)) {
            self.killAddressed();
        } else if (self.rangeOf(p.*)) |r| {
            self.kill(p.local, r.off, r.size);
        } else {
            self.kill(p.local, 0, none);
        }
    }

    /// Forgets the facts about the bytes `off..off + size` of the local `x`.
    fn kill(self: *Prop, x: LocalId, off: u32, size: u32) void {
        // An addressed local can also be what a pointer in a `Less` points at (`reads`).
        if (!self.knows(x) and !self.addressed[x]) return;
        const facts = &self.l.facts;
        const end = off +| size;
        var n: usize = 0;
        for (facts.items, 0..) |*f, i| {
            if (f.dst == x and f.off < end and off < f.off + f.size) continue;
            if (f.src_local == x and f.src_off < end and off < f.src_off + f.size) continue;
            if (n != i) facts.items[n] = f.*;
            n += 1;
        }
        facts.items.len = n;

        const less = &self.l.less;
        n = 0;
        for (less.items) |f| {
            if (self.reads(f.left, x, off, end) or self.reads(f.right, x, off, end)) continue;
            less.items[n] = f;
            n += 1;
        }
        less.items.len = n;
        const last = &self.last;
        if (last.local == none) return;
        if (last.local == x or self.reads(last.less.left, x, off, end) or self.reads(last.less.right, x, off, end)) last.local = none;
    }

    /// Whether an operand reads some of the bytes `off..end` of the local `x`.
    fn reads(self: *const Prop, op: mir.Operand, x: LocalId, off: u32, end: u32) bool {
        const p = switch (op) {
            .copy, .move => |p| p,
            .constant => return false,
        };
        // What a pointer in the operand points at can be `x`.
        if (self.addressed[x] and mir_opt.hasDeref(p)) return true;
        if (p.local != x) return false;
        const r = self.rangeOf(p) orelse return true;
        return r.off < end and off < r.off + r.size;
    }

    /// Whether a write through a pointer can change an operand.
    fn inMemory(self: *const Prop, op: mir.Operand) bool {
        return switch (op) {
            .copy, .move => |p| self.addressed[p.local] or mir_opt.hasDeref(p),
            .constant => false,
        };
    }

    /// Forgets the facts about the locals that a write through a pointer, or the code of a call, can change.
    fn killAddressed(self: *Prop) void {
        const facts = &self.l.facts;
        var n: usize = 0;
        for (facts.items, 0..) |*f, i| {
            if (self.addressed[f.dst] or (f.src_local != none and self.addressed[f.src_local])) continue;
            if (n != i) facts.items[n] = f.*;
            n += 1;
        }
        facts.items.len = n;

        const less = &self.l.less;
        n = 0;
        for (less.items) |f| {
            if (self.inMemory(f.left) or self.inMemory(f.right)) continue;
            less.items[n] = f;
            n += 1;
        }
        less.items.len = n;
        const last = &self.last;
        if (last.local == none) return;
        if (self.addressed[last.local] or self.inMemory(last.less.left) or self.inMemory(last.less.right)) last.local = none;
    }

    /// Makes a comparison a constant when the facts tell its result. Else it is kept for the branch that tests it.
    fn decide(self: *Prop, dst: mir.Place, rv: *mir.Rvalue) !void {
        const c = rv.compare;
        self.last = .{};
        const t = self.body.operandType(c.left).?;
        if (!isInt(t) or t.size() != 8) return;
        const l, const r = .{ asCopy(c.left), asCopy(c.right) };
        // `a >= b` is `a < b` turned around, and `a > b` is `b < a`.
        const res: Test = switch (c.cond) {
            .lt, .ult => .{ .less = .{ .left = l, .right = r, .unsigned = c.cond == .ult }, .holds = true },
            .ge, .uge => .{ .less = .{ .left = l, .right = r, .unsigned = c.cond == .uge }, .holds = false },
            .gt, .ugt => .{ .less = .{ .left = r, .right = l, .unsigned = c.cond == .ugt }, .holds = true },
            .le, .ule => .{ .less = .{ .left = r, .right = l, .unsigned = c.cond == .ule }, .holds = false },
            .eq, .ne => return,
        };
        if (try self.isLess(res.less)) {
            const bool_t = self.body.placeType(dst).?;
            rv.* = .{ .use = .{ .constant = .{ .type = bool_t, .bits = @intFromBool(res.holds) } } };
            self.decided = true;
            return;
        }
        if (dst.proj.len != 0) return;
        self.last = res;
        self.last.local = dst.local;
        self.l.known.items[dst.local] = self.visit;
        self.knowOperand(l);
        self.knowOperand(r);
    }

    fn isLess(self: *Prop, q: Less) !bool {
        for (self.l.less.items) |f| {
            if (!sameOperand(f.left, q.left) or !sameOperand(f.right, q.right)) continue;
            if (f.unsigned == q.unsigned) return true;
            // `0 <= a < b` as signed numbers holds for the unsigned ones too.
            if (q.unsigned and try self.notNegative(q.left)) return true;
        }
        return false;
    }

    /// What the edge from block `b` to `succ` tells about the comparison that `b` ends with.
    fn edgeTo(self: *const Prop, b: BlockId, succ: BlockId) ?Less {
        if (self.last.local == none) return null;
        const s = switch (self.body.blocks.items[b].term.?.kind) {
            .switch_ => |s| s,
            else => return null,
        };
        if (s.cases.len != 1 or s.cases[0].target == s.otherwise) return null;
        const p = switch (s.discr) {
            .copy, .move => |p| p,
            .constant => return null,
        };
        if (p.proj.len != 0 or p.local != self.last.local) return null;
        const val = (s.cases[0].value != 0) == (succ == s.cases[0].target);
        return if (val == self.last.holds) self.last.less else null;
    }

    /// Whether an operand can never be a negative number: a constant, or a local that is only made from such numbers in
    /// ways that keep them so.
    fn notNegative(self: *Prop, op: mir.Operand) !bool {
        if (!self.has_not_neg) try self.findNotNegative();
        return self.isNotNegative(op);
    }

    fn isNotNegative(self: *const Prop, op: mir.Operand) bool {
        return switch (op) {
            .constant => |c| @as(i64, @bitCast(c.bits)) >= 0,
            .copy, .move => |p| p.proj.len == 0 and self.l.not_neg.items[p.local],
        };
    }

    fn findNotNegative(self: *Prop) !void {
        self.has_not_neg = true;
        const body = self.body;
        const list = &self.l.not_neg;
        try list.resize(self.alloc, body.locals.items.len);
        const first = body.firstFree();
        for (list.items, body.locals.items, 0..) |*n, local, x| {
            n.* = x >= first and !self.addressed[x] and local.type.size() == 8 and local.type.kind() == .int;
        }
        // Every local starts as a candidate, and a write that can make it negative takes it out.
        var changed = true;
        while (changed) {
            changed = false;
            for (body.blocks.items) |*b| {
                for (b.stmts.items) |*s| {
                    const p, const ok = switch (s.kind) {
                        .assign => |*a| .{ a.place, self.keepsNotNegative(a.place, &a.rvalue) },
                        .intrinsic => |x| .{ x.dest orelse continue, false },
                        else => continue,
                    };
                    if (ok or mir_opt.hasDeref(p) or !list.items[p.local]) continue;
                    list.items[p.local] = false;
                    changed = true;
                }
                if (b.term.?.kind != .call) continue;
                const p = b.term.?.kind.call.dest orelse continue;
                if (mir_opt.hasDeref(p) or !list.items[p.local]) continue;
                list.items[p.local] = false;
                changed = true;
            }
        }
    }

    fn keepsNotNegative(self: *const Prop, dst: mir.Place, rv: *const mir.Rvalue) bool {
        return switch (rv.*) {
            // What was in the register before (`var i int = undef`).
            .undef => false,
            .use => |op| self.isNotNegative(op),
            .binop => |b| switch (b.op) {
                // These panic when the result does not fit.
                .add, .imul => self.isNotNegative(b.left) and self.isNotNegative(b.right),
                .idiv => self.isNotNegative(b.left) and self.isNotNegative(b.right),
                .and_ => self.isNotNegative(b.left) or self.isNotNegative(b.right),
                // The result has the sign of the left operand.
                .imod => self.isNotNegative(b.left),
                .wadd => self.body.locals.items[dst.local].flags.counter and self.isNotNegative(b.left) and self.isNotNegative(b.right),
                else => false,
            },
            else => false,
        };
    }

    /// Adds the fact of an assignment. A move gives none, since its source is not read again.
    fn learn(self: *Prop, dst: mir.Place, rv: mir.Rvalue) !void {
        if (rv == .borrow) return self.learnAddr(dst, rv.borrow.place);
        const op, const cast = switch (rv) {
            .use => |op| .{ op, false },
            .cast => |c| if (c.op == .bitcast) .{ c.operand, true } else return,
            else => return,
        };
        const r = self.rangeOf(dst) orelse return;
        if (r.size == 0 or r.size > max_size) return;
        var fact: Fact = .{ .dst = dst.local, .off = r.off, .size = r.size, .type = r.type, .src = op, .cast = cast };
        switch (op) {
            .move => return,
            .constant => |c| {
                // A constant that an instruction can hold. A larger one is better read from the register.
                const val: i64 = @bitCast(c.bits);
                if (cast or r.type.kind() == .float or val < std.math.minInt(i16) or val > std.math.maxInt(i16)) return;
            },
            .copy => |p| {
                const src = self.rangeOf(p) orelse return;
                if (src.size != r.size or p.local == dst.local) return;
                // A field that is not whole registers takes more than a read of a register.
                if (p.proj.len != 0 and (src.off % 8 != 0 or src.size % 8 != 0)) return;
                fact.src_local = p.local;
                fact.src_off = src.off;
            },
        }
        try self.addFact(&fact);
    }

    /// Adds the fact of `dst = &src` where `src` is a part of what a pointer in a local points at.
    fn learnAddr(self: *Prop, dst: mir.Place, src: mir.Place) !void {
        if (dst.proj.len != 0 or dst.local == src.local or src.proj.len == 0 or src.proj[0] != .deref) return;
        for (src.proj[1..]) |proj| {
            if (proj != .field) return;
        }
        const t = self.body.locals.items[dst.local].type;
        const child = t.getRefLikeChild() orelse return;
        if (t.size() != 8 or self.body.placeType(src).? != child) return;
        try self.addFact(&.{ .dst = dst.local, .off = 0, .size = 8, .type = t, .src = .{ .copy = src }, .src_local = src.local, .addr = true });
    }

    fn addFact(self: *Prop, fact: *const Fact) !void {
        const facts = &self.l.facts;
        if (facts.items.len == max_facts) _ = facts.orderedRemove(0);
        try facts.append(self.alloc, fact.*);
        self.know(fact);
    }
};

// ------------------------------------------------------------------------------------------------- removeDead

/// Turns the writes of locals that nothing reads into `undef`, which makes no code. A write that can panic stays. A local
/// that is left without a read or a write loses its storage markers too.
pub fn removeDead(alloc: std.mem.Allocator, body: *mir.Body, l: *Lists) !void {
    const nl = body.locals.items.len;
    const addressed = l.addressed.items;
    try l.reads.resize(alloc, nl);
    try l.writes.resize(alloc, nl);
    @memset(l.reads.items, 0);
    @memset(l.writes.items, 0);
    var uses: Uses = .{ .alloc = alloc, .freed = &l.freed, .reads = l.reads.items, .writes = l.writes.items };
    for (l.reads.items, body.locals.items) |*n, local| {
        if (isMainResult(body, local)) n.* += 1;
    }
    try removeOverwritten(alloc, body, l, &uses);
    const first = body.firstFree();
    // Backward, so that the reads of a removed write are gone when their own writes are looked at. Another round is only
    // for a write that comes after the read in the blocks, as in a loop.
    var again = true;
    while (again) {
        again = false;
        l.freed.items.len = 0;
        var bi = body.blocks.items.len;
        while (bi > 0) {
            bi -= 1;
            const stmts = body.blocks.items[bi].stmts.items;
            var si = stmts.len;
            while (si > 0) {
                si -= 1;
                if (stmts[si].kind != .assign) continue;
                const a = &stmts[si].kind.assign;
                const x = a.place.local;
                if (x < first or uses.reads[x] != 0 or addressed[x] or a.rvalue == .undef) continue;
                if (mir_opt.hasDeref(a.place) or !isPure(a.rvalue)) continue;
                uses.step = std.math.maxInt(u32);
                try mir_opt.stmtPlaces(&stmts[si], &uses);
                uses.step = 1;
                a.rvalue = .{ .undef = body.placeType(a.place).? };
            }
        }
        for (l.freed.items) |x| {
            if (uses.writes[x] != 0) again = true;
        }
    }
    dropUnused(body, &uses, addressed);
}

/// Removes the markers and the `undef` writes of the locals that nothing uses. The later steps take less time then.
fn dropUnused(body: *mir.Body, uses: *const Uses, addressed: []const bool) void {
    for (body.blocks.items) |*b| {
        const marks = b.marks.items;
        const stmts = b.stmts.items;
        var mi: usize = 0;
        var mn: usize = 0;
        var n: u32 = 0;
        for (0..stmts.len + 1) |si| {
            while (mi < marks.len and marks[mi].at <= si) : (mi += 1) {
                const m = marks[mi];
                if (uses.unused(m.local) and !addressed[m.local]) continue;
                marks[mn] = .{ .at = n, .local = m.local, .live = m.live };
                mn += 1;
            }
            if (si == stmts.len) break;
            const s = &stmts[si];
            if (s.kind == .assign and s.kind.assign.rvalue == .undef) {
                const x = s.kind.assign.place.local;
                if (uses.unused(x) and !addressed[x]) continue;
            }
            if (n != si) stmts[n] = s.*;
            n += 1;
        }
        b.marks.items.len = mn;
        b.stmts.items.len = n;
    }
}

/// Removes the writes in a block that no path reads before the storage of the local ends or the local is written again.
/// The copy of a test block leaves such writes: its last value was only for the test (`mir_flow.thread`). Counts the
/// reads and the writes that stay.
fn removeOverwritten(alloc: std.mem.Allocator, body: *mir.Body, l: *Lists, uses: *Uses) !void {
    const first = body.firstFree();
    const addressed = l.addressed.items;
    try l.ended.resize(alloc, body.locals.items.len);
    @memset(l.ended.items, none);
    uses.ended = l.ended.items;
    for (body.blocks.items, 0..) |*b, bi| {
        if (b.dead) continue;
        uses.block = @intCast(bi);
        // The markers at the start of the only block that follows.
        if (b.term.?.kind == .goto) {
            for (body.blocks.items[b.term.?.kind.goto].marks.items) |m| {
                if (m.at != 0) break;
                uses.end(m.local);
            }
        }
        try mir_opt.termPlaces(&b.term.?, uses);
        const marks = b.marks.items;
        var mi = marks.len;
        var si = b.stmts.items.len;
        while (true) {
            while (mi > 0 and marks[mi - 1].at >= si) : (mi -= 1) uses.end(marks[mi - 1].local);
            if (si == 0) break;
            si -= 1;
            const s = &b.stmts.items[si];
            if (s.kind == .assign) {
                const a = &s.kind.assign;
                const x = a.place.local;
                if (a.rvalue == .undef) continue;
                if (a.place.proj.len == 0 and x >= first and !addressed[x]) {
                    if (uses.ended[x] == uses.block and isPure(a.rvalue)) {
                        a.rvalue = .{ .undef = body.placeType(a.place).? };
                        continue;
                    }
                    uses.end(x);
                }
            }
            try mir_opt.stmtPlaces(s, uses);
        }
    }
}

/// Counts the reads and the writes of each local, and follows which values are still read, going backward.
const Uses = struct {
    alloc: std.mem.Allocator,
    freed: *std.ArrayList(LocalId),
    reads: []u32,
    /// The writes without the `undef` ones, and without the ones through a pointer.
    writes: []u32,
    /// `ended[x]` is the number of the block when the value of `x` is not read after the place that the walk is at.
    ended: []u32 = &.{},
    block: u32 = 0,
    /// What a use adds to a count: 1, or -1 (it wraps) for a statement that goes.
    step: u32 = 1,

    pub fn use(self: *Uses, p: *mir.Place, kind: anytype) !void {
        for (p.proj) |proj| {
            if (proj == .index) try self.read(proj.index);
        }
        if (kind != .write or mir_opt.hasDeref(p.*)) return self.read(p.local);
        self.writes[p.local] +%= self.step;
        // The other parts of the local keep their values.
        if (p.proj.len != 0) self.ended[p.local] = none;
    }

    fn read(self: *Uses, x: LocalId) !void {
        self.reads[x] +%= self.step;
        if (self.reads[x] == 0) try self.freed.append(self.alloc, x);
        self.ended[x] = none;
    }

    fn end(self: *Uses, x: LocalId) void {
        self.ended[x] = self.block;
    }

    fn unused(self: *const Uses, x: LocalId) bool {
        return self.reads[x] == 0 and self.writes[x] == 0;
    }
};

/// Whether making a value does nothing else: it cannot panic, allocate or run script code.
fn isPure(rv: mir.Rvalue) bool {
    return switch (rv) {
        .use, .offset, .compare, .borrow, .string, .func_ptr, .undef => true,
        // It panics in a spawned thread.
        .global_addr => |g| !bc_emit.isMainGlobal(g.sym),
        .binop => |b| switch (b.op) {
            .wadd, .wsub, .and_, .or_, .xor, .fadd, .fsub, .fmul, .fdiv => true,
            else => false,
        },
        .unop => |u| u.op != .neg,
        .cast => |c| switch (c.op) {
            .trunc, .zext, .sext, .i2f, .bitcast => true,
            else => false,
        },
        .aggregate => |a| a.box == null,
        else => false,
    };
}
