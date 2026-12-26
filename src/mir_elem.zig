//! `elideElemRetains`: removes the `retain` of an element that a `for` loop copies out of a list, and the `drop`s that
//! end the copy (step 3 of stage 2 of `docs/specs/2026-12-25-perf-next-plan.md`, decision
//! `docs/decisions/project_rc_pairs_across_calls.md`).
//!
//! `for xs |x|` over a `[]T` of `^T`, `^Dyn[T]` or function values reads each element in the inlined `next`
//! (`y = copy p.*`), retains it, and ends the capture at the end of the body. The loop marks the buffer of the list
//! (`sema_alias.markLoopSlice`), and no element of it is replaced while the mark holds: the body cannot write the list,
//! and a write through another name panics. So the element keeps its reference until the mark ends, and a copy of it
//! that is only used before then needs no reference of its own.
//!
//! The copies are the locals that hold the value without a reference of their own: `y`, and each local of the body that
//! one statement writes, with `z = copy w`, `z = move w`, a bitcast of one, or a field of `w` (`w.@8`), where `w` is a
//! copy and `z` is not retained. The pair is removed when all of these hold:
//! - The capture is a copy, and the copies on its way back to `y` are not retained.
//! - `y` is retained once, in its block after the read: `retain y`, or `retain(t)` where `t` holds the object of `y`
//!   (`y.@8` of a `^Dyn[T]`) and only goes to that `retain`.
//! - A copy is only handed on as above, read in place, called (the callee of a function value or the receiver of a
//!   trait method), lent by a shared borrow, copied into a local that is retained, read or written through its pointer
//!   (`w.*.n`), or dropped. Nothing takes the reference: no argument by value, store, return, capture, exclusive or raw
//!   borrow, or release.
//! - Every drop of a copy ends what the retain added: it drops the whole copy, or the field that was retained.
//! - No copy is live where the mark ends (`borrow_end`, the address of the mark that a cancel pad gives to `@destruct`).
//!   So every use is made while the mark holds, also of a copy kept in a local of an outer block (`found = x` and a
//!   `break`).
//! - The mark records the borrow (it is not `check_only`), and the body does not suspend.
//!
//! Then the `retain` is removed and each `drop` of a copy becomes a `goto`.

const std = @import("std");
const cy = @import("cyber.zig");
const mir = cy.mir;
const mir_opt = @import("mir_opt.zig");
const LocalId = mir.LocalId;
const BlockId = mir.BlockId;

const none = std.math.maxInt(u32);
/// More than one statement writes the local, or it is written with something else.
const conflict = none - 1;
/// No field: the whole value.
const whole = none;

/// The working lists, kept from one body to the next (`mir_bc.Cache`).
pub const Lists = struct {
    info: std.ArrayList(Info) = .empty,
    /// The uses of the copies that the checks look at again: drops and the places of the marks.
    drops: std.ArrayList(DropSite) = .empty,
    mark_uses: std.ArrayList(MarkUse) = .empty,
    /// Membership of the copies of one element: 0 not known, 1 a copy, 2 not a copy.
    member: std.ArrayList(u8) = .empty,
    copies: std.ArrayList(LocalId) = .empty,
    chain: std.ArrayList(LocalId) = .empty,
    entered: std.ArrayList(bool) = .empty,
    stack: std.ArrayList(BlockId) = .empty,

    pub fn deinit(self: *Lists, alloc: std.mem.Allocator) void {
        self.info.deinit(alloc);
        self.drops.deinit(alloc);
        self.mark_uses.deinit(alloc);
        self.member.deinit(alloc);
        self.copies.deinit(alloc);
        self.chain.deinit(alloc);
        self.entered.deinit(alloc);
        self.stack.deinit(alloc);
    }
};

const Site = struct {
    b: BlockId,
    /// The statement, or the number of statements for the terminator.
    si: u32,

    fn eql(a: Site, b: Site) bool {
        return a.b == b.b and a.si == b.si;
    }
};

const Info = struct {
    /// The statements that write the whole local with a value (`undef` is not one).
    writes: u32 = 0,
    /// The statement that writes it, when there is one.
    site: Site = .{ .b = 0, .si = 0 },
    /// The local whose value, or whose field `field`, the one write copies; `none` or `conflict`.
    src: LocalId = none,
    field: u32 = whole,
    /// The one write reads the value behind a pointer (`y = copy p.*`).
    heap: bool = false,
    /// A capture names the local as its mark (`mir.Local.elem_mark`).
    mark: bool = false,
    /// The one write is a `borrow_mark` that records the borrow (not `check_only`).
    records: bool = false,
    /// The operands that read the whole local.
    reads: u32 = 0,
    /// The `retain`s of the value, of its field `retain_field` for `retain(t)`.
    retains: u32 = 0,
    retain_site: Site = .{ .b = 0, .si = 0 },
    retain_field: u32 = whole,
    /// A use of the local that a copy may not have.
    bad: bool = false,
};

const DropSite = struct {
    b: BlockId,
    local: LocalId,
    field: u32,
};

const MarkUse = struct {
    site: Site,
    mark: LocalId,
};

/// Removes the pairs of the file comment. Needs the successors of the body (`Body.buildSuccs`). Returns whether it
/// changed a terminator, which leaves the successors out of date.
pub fn elideElemRetains(alloc: std.mem.Allocator, body: *mir.Body, l: *Lists) !bool {
    if (body.kind == .generator) return false;
    const locals = body.locals.items;
    const any_capture = for (locals) |x| {
        if (x.elem_mark != mir.no_local) break true;
    } else false;
    if (!any_capture) return false;

    const nl = locals.len;
    const blocks = body.blocks.items;
    try l.info.resize(alloc, nl);
    const info = l.info.items;
    @memset(info, .{});
    l.drops.items.len = 0;
    l.mark_uses.items.len = 0;

    // The marks of the captures, whose uses are their ends.
    for (locals) |x| {
        if (x.elem_mark != mir.no_local and x.elem_mark < nl) info[x.elem_mark].mark = true;
    }

    // What writes each local.
    for (blocks, 0..) |*block, bi| {
        if (block.dead) continue;
        for (block.stmts.items, 0..) |*s, si| {
            const at: Site = .{ .b = @intCast(bi), .si = @intCast(si) };
            switch (s.kind) {
                .assign => |a| if (a.place.proj.len == 0) {
                    if (a.rvalue == .undef) continue;
                    const i = &info[a.place.local];
                    i.writes += 1;
                    i.site = at;
                    switch (a.rvalue) {
                        .use => |o| source(i, o),
                        .cast => |c| if (c.op == .bitcast) source(i, c.operand),
                        else => {},
                    }
                },
                .intrinsic => |x| if (x.dest) |d| if (d.proj.len == 0) {
                    const i = &info[d.local];
                    i.writes += 1;
                    i.site = at;
                    if (x.kind == .borrow_mark and x.args.len == 3 and x.args[2] == .constant) {
                        const flags: mir.MarkFlags = @bitCast(@as(u16, @truncate(x.args[2].constant.bits)));
                        i.records = !flags.check_only;
                    }
                },
                else => {},
            }
        }
        if (block.term) |t| switch (t.kind) {
            .call => |c| if (c.dest) |d| if (d.proj.len == 0) {
                info[d.local].writes += 1;
                info[d.local].site = .{ .b = @intCast(bi), .si = @intCast(block.stmts.items.len) };
            },
            // The marks of a fiber's stack do not cover what runs while it waits.
            .suspend_, .return_gen, .yield_end => return false,
            else => {},
        };
    }
    for (info) |*i| {
        if (i.writes != 1) {
            i.src = if (i.writes == 0) none else conflict;
            i.heap = false;
            i.records = false;
        }
    }

    // How each local is used.
    var scan: Scan = .{ .alloc = alloc, .l = l, .info = info };
    for (blocks, 0..) |*block, bi| {
        if (block.dead) continue;
        for (block.stmts.items, 0..) |*s, si| {
            scan.at = .{ .b = @intCast(bi), .si = @intCast(si) };
            try scan.stmt(s);
        }
        scan.at = .{ .b = @intCast(bi), .si = @intCast(block.stmts.items.len) };
        if (block.term) |*t| try scan.term(t);
    }

    // The pairs.
    try l.member.resize(alloc, nl);
    var changed = false;
    for (locals, 0..) |x, c| {
        if (x.elem_mark == mir.no_local or x.elem_mark >= nl) continue;
        if (try elideCapture(alloc, body, l, @intCast(c), x.elem_mark)) changed = true;
    }
    return changed;
}

/// Records what the one write of `i` copies: a whole local, a field of one, or the value behind a pointer.
fn source(i: *Info, o: mir.Operand) void {
    const p = switch (o) {
        .copy, .move => |p| p,
        .constant => return,
    };
    if (p.proj.len == 0) {
        i.src = p.local;
    } else if (p.proj.len == 1) switch (p.proj[0]) {
        .deref => i.heap = true,
        .field => |f| {
            i.src = p.local;
            i.field = f.offset;
        },
        else => {},
    };
}

/// Finds the copies of the element that `capture` holds, checks them, and removes the pair. Returns whether it did.
fn elideCapture(alloc: std.mem.Allocator, body: *mir.Body, l: *Lists, capture: LocalId, mark: LocalId) !bool {
    const info = l.info.items;
    const locals = body.locals.items;
    const first = body.firstFree();
    // The mark records the borrow until its ends.
    if (!info[mark].records) return false;

    // Back to the read of the element.
    var root = capture;
    var steps: u32 = 0;
    while (!info[root].heap) : (steps += 1) {
        if (steps > 16 or !ownLocal(locals, info, root, first) or info[root].retains != 0) return false;
        const src = info[root].src;
        if (src >= conflict or info[root].field != whole) return false;
        root = src;
    }
    const ri = info[root];
    if (!ownLocal(locals, info, root, first) or ri.retains != 1) return false;
    if (ri.retain_site.b != ri.site.b or ri.retain_site.si <= ri.site.si) return false;

    // The copies: the locals whose chain of writes goes back to `root` with no retained link.
    const member = l.member.items;
    @memset(member, 0);
    member[root] = 1;
    l.copies.items.len = 0;
    try l.copies.append(alloc, root);
    for (0..locals.len) |z| {
        switch (try memberOf(alloc, l, locals, info, @intCast(z), first)) {
            .copy, .not_copy => {},
            .fails => return false,
        }
    }
    if (member[capture] != 1) return false;
    for (l.copies.items) |z| {
        if (info[z].bad) return false;
    }

    // Each drop of a copy ends the reference that the retain added.
    var drops: u32 = 0;
    for (l.drops.items) |d| {
        if (member[d.local] != 1) continue;
        if (d.field != ri.retain_field) return false;
        drops += 1;
    }
    if (drops == 0) return false;
    if (!try balanced(alloc, body, l, ri.retain_site)) return false;

    // No copy is live where the mark ends.
    for (l.mark_uses.items) |u| {
        if (u.mark != mark or u.site.eql(info[mark].site)) continue;
        for (l.copies.items) |z| {
            if (try liveAfter(alloc, body, l, u.site, z)) return false;
        }
    }

    // The pair.
    const blocks = body.blocks.items;
    blocks[ri.retain_site.b].stmts.items[ri.retain_site.si].kind = .{ .nop = "retain elided" };
    for (l.drops.items) |d| {
        if (member[d.local] != 1) continue;
        const t = &blocks[d.b].term.?;
        const next = t.kind.drop.next;
        t.kind = .{ .goto = next };
    }
    // Its copies are taken, so no other capture removes their drops again.
    for (l.copies.items) |z| info[z].bad = true;
    return true;
}

/// Whether `z` is a local of the body that one statement writes.
fn ownLocal(locals: []const mir.Local, info: []const Info, z: LocalId, first: LocalId) bool {
    if (z < first) return false;
    const k = locals[z].kind;
    if (k != .user and k != .temp) return false;
    return info[z].writes == 1;
}

const Member = enum { copy, not_copy, fails };

/// Whether `z` holds a copy of the element (`Lists.member`). A copy that is retained holds its own reference and is
/// not one. A local that takes a copy and is not one of the body's own fails the pair, and so does a chain that does
/// not end: what it holds is not known, and a copy whose drop stayed would end a reference that was not added.
fn memberOf(alloc: std.mem.Allocator, l: *Lists, locals: []const mir.Local, info: []const Info, z: LocalId,
    first: LocalId) !Member {
    const member = l.member.items;
    // Up the chain of writes to a local that is known.
    l.chain.items.len = 0;
    var cur = z;
    while (member[cur] == 0) {
        const src = info[cur].src;
        if (src >= conflict or info[cur].heap) {
            member[cur] = 2;
            break;
        }
        if (l.chain.items.len > 32) return .fails;
        try l.chain.append(alloc, cur);
        cur = src;
    }
    // Down again: a link is a copy when its source is one and it is not retained.
    var copy = member[cur] == 1;
    var i = l.chain.items.len;
    while (i > 0) {
        i -= 1;
        const link = l.chain.items[i];
        if (member[link] != 0) {
            // A chain that comes back to itself.
            return .fails;
        }
        if (copy and info[link].retains == 0) {
            if (!ownLocal(locals, info, link, first)) return .fails;
            member[link] = 1;
            try l.copies.append(alloc, link);
        } else {
            member[link] = 2;
            copy = false;
        }
    }
    return if (member[z] == 1) .copy else .not_copy;
}

/// Whether no path from the retain at `at` runs two of the removed drops before it comes back to the retain or
/// returns. A copy that propagation put in place of a retained local (`d := x.own()`: `t = copy x; retain t;
/// d = copy x`, where `d` ends what `t` got) makes a path with two such drops: the retain of `t` would then be ended
/// twice. A path with none of them leaked the reference before (`is_zero` of a `?^T` that cannot be none), since the
/// uses that take it over (a move, a value argument, a store) are not allowed for a copy.
fn balanced(alloc: std.mem.Allocator, body: *mir.Body, l: *Lists, at: Site) !bool {
    const nb = body.blocks.items.len;
    // A state is a block and the number of drops so far (0 or 1).
    try l.entered.resize(alloc, nb * 2);
    const entered = l.entered.items;
    @memset(entered, false);
    l.stack.items.len = 0;
    switch (try balanceIn(body, l, at.b, at.si + 1, 0, at)) {
        .fails => return false,
        .ends => return true,
        .goes_on => |k| try pushStates(alloc, body, l, at.b, k, entered),
    }
    while (l.stack.pop()) |state| {
        const b = state / 2;
        switch (try balanceIn(body, l, b, 0, state % 2, at)) {
            .fails => return false,
            .ends => {},
            .goes_on => |k| try pushStates(alloc, body, l, b, k, entered),
        }
    }
    return true;
}

fn pushStates(alloc: std.mem.Allocator, body: *const mir.Body, l: *Lists, b: BlockId, k: u32, entered: []bool) !void {
    for (body.succs(b)) |next| {
        const state = next * 2 + k;
        if (entered[state]) continue;
        entered[state] = true;
        try l.stack.append(alloc, state);
    }
}

const Balance = union(enum) { fails, ends, goes_on: u32 };

/// Walks block `b` from statement `from` with `k` drops of copies so far.
fn balanceIn(body: *const mir.Body, l: *const Lists, b: BlockId, from: u32, k: u32, at: Site) !Balance {
    const block = &body.blocks.items[b];
    if (at.b == b and from <= at.si) return .ends;
    const t = block.term.?;
    switch (t.kind) {
        .drop => {
            // Only the drops that are removed count.
            const removed = for (l.drops.items) |d| {
                if (d.b == b and l.member.items[d.local] == 1) break true;
            } else false;
            if (!removed) return .{ .goes_on = k };
            if (k == 1) return .fails;
            return .{ .goes_on = 1 };
        },
        .return_, .cancel_return, .yield_end, .return_gen => return .ends,
        .panic, .unreachable_ => return .ends,
        else => return .{ .goes_on = k },
    }
}

/// Whether a path from after `at` uses `z` before its write.
fn liveAfter(alloc: std.mem.Allocator, body: *mir.Body, l: *Lists, at: Site, z: LocalId) !bool {
    const nb = body.blocks.items.len;
    try l.entered.resize(alloc, nb);
    const entered = l.entered.items;
    @memset(entered, false);
    l.stack.items.len = 0;
    switch (try liveIn(body, at.b, at.si + 1, z)) {
        .used => return true,
        .written => return false,
        .goes_on => try pushSuccs(alloc, body, l, at.b, entered),
    }
    while (l.stack.pop()) |b| {
        switch (try liveIn(body, b, 0, z)) {
            .used => return true,
            .written => {},
            .goes_on => try pushSuccs(alloc, body, l, b, entered),
        }
    }
    return false;
}

fn pushSuccs(alloc: std.mem.Allocator, body: *const mir.Body, l: *Lists, b: BlockId, entered: []bool) !void {
    for (body.succs(b)) |next| {
        if (entered[next]) continue;
        entered[next] = true;
        try l.stack.append(alloc, next);
    }
}

const Live = enum { used, written, goes_on };

/// Walks block `b` from statement `from`. A write of the whole local (its own, or `undef`) ends the path.
fn liveIn(body: *mir.Body, b: BlockId, from: u32, z: LocalId) !Live {
    const block = &body.blocks.items[b];
    const n: u32 = @intCast(block.stmts.items.len);
    var i = from;
    while (i <= n) : (i += 1) {
        var finder: Finder = .{ .z = z };
        if (i < n) {
            try mir_opt.stmtPlaces(&block.stmts.items[i], &finder);
        } else if (block.term) |*t| {
            try mir_opt.termPlaces(t, &finder);
        }
        if (finder.read) return .used;
        if (finder.written) return .written;
    }
    return .goes_on;
}

const Finder = struct {
    z: LocalId,
    read: bool = false,
    written: bool = false,

    pub fn use(self: *Finder, p: *mir.Place, kind: anytype) !void {
        for (p.proj) |proj| {
            if (proj == .index and proj.index == self.z) self.read = true;
        }
        if (p.local != self.z) return;
        if (kind == .write and p.proj.len == 0) self.written = true else self.read = true;
    }
};

/// Sorts the uses of each local (see `Info.bad` and the file comment).
const Scan = struct {
    alloc: std.mem.Allocator,
    l: *Lists,
    info: []Info,
    at: Site = .{ .b = 0, .si = 0 },

    const Ctx = enum {
        /// Writes a local that one statement writes from it: a copy or a retained local.
        hand_on,
        /// Calls the value (the callee of a function value, the receiver of a trait method).
        callee,
        /// Only reads the bits: a test (`is_zero`, a comparison) or an intrinsic that reads an address (`borrow_mark`).
        reads,
        other,
    };

    fn operand(self: *Scan, o: mir.Operand, ctx: Ctx) void {
        const p = switch (o) {
            .copy, .move => |p| p,
            .constant => return,
        };
        self.indexes(p);
        const i = &self.info[p.local];
        if (p.proj.len == 0) {
            i.reads += 1;
            switch (ctx) {
                .hand_on => {},
                .callee => if (o == .move) {
                    i.bad = true;
                },
                .reads => {},
                .other => i.bad = true,
            }
            return;
        }
        // Behind its pointer: the object, which keeps its own count.
        if (p.proj[0] == .deref) return;
        // A field of the value itself (`w.@8`) can only go where it is read.
        switch (ctx) {
            .hand_on, .reads => {},
            .callee, .other => i.bad = true,
        }
    }

    /// A local used as an index is not a copy.
    fn indexes(self: *Scan, p: mir.Place) void {
        for (p.proj) |proj| {
            if (proj == .index) self.info[proj.index].bad = true;
        }
    }

    /// A write to a place under a local: through its pointer is allowed.
    fn writeUnder(self: *Scan, p: mir.Place) void {
        self.indexes(p);
        if (p.proj.len != 0 and p.proj[0] != .deref) self.info[p.local].bad = true;
    }

    fn handsOn(self: *Scan, dest: mir.Place) Ctx {
        return if (dest.proj.len == 0 and self.info[dest.local].writes == 1) .hand_on else .other;
    }

    fn markUse(self: *Scan, local: LocalId) !void {
        if (self.info[local].mark) try self.l.mark_uses.append(self.alloc, .{ .site = self.at, .mark = local });
    }

    fn stmt(self: *Scan, s: *mir.Stmt) !void {
        var marks: MarkFinder = .{ .scan = self };
        try mir_opt.stmtPlaces(s, &marks);
        switch (s.kind) {
            .assign => |a| {
                self.writeUnder(a.place);
                switch (a.rvalue) {
                    .use => |o| self.operand(o, self.handsOn(a.place)),
                    .cast => |c| self.operand(c.operand, if (c.op == .bitcast) self.handsOn(a.place) else .other),
                    .borrow => |b| {
                        self.indexes(b.place);
                        // A shared borrow cannot replace the value. Behind the pointer is the object.
                        if (b.kind != .shared and (b.place.proj.len == 0 or b.place.proj[0] != .deref)) {
                            self.info[b.place.local].bad = true;
                        }
                    },
                    .binop => |b| {
                        self.operand(b.left, .other);
                        self.operand(b.right, .other);
                    },
                    .offset => |o| {
                        self.operand(o.base, .other);
                        self.operand(o.index, .other);
                    },
                    .compare => |c| {
                        self.operand(c.left, .reads);
                        self.operand(c.right, .reads);
                    },
                    .unop => |u| self.operand(u.operand, .reads),
                    .aggregate => |ag| for (ag.operands) |o| self.operand(o, .other),
                    .closure => |cl| for (cl.captures) |o| self.operand(o, .other),
                    .func_union => |f| self.operand(f.operand, .other),
                    .lift => |lf| self.operand(lf.operand, .other),
                    .trait_obj => |t| self.operand(t.operand, .other),
                    .unwrap_addr => |u| self.operand(u.operand, .other),
                    .string, .func_ptr, .global_addr, .undef => {},
                }
            },
            .retain => |p| {
                self.indexes(p);
                const i = &self.info[p.local];
                if (p.proj.len != 0) {
                    if (p.proj[0] != .deref) i.bad = true;
                    return;
                }
                i.retains += 1;
                i.retain_site = self.at;
                i.retain_field = whole;
            },
            .intrinsic => |x| {
                if (x.dest) |d| self.writeUnder(d);
                if (x.kind == .retain and x.args.len == 1) {
                    // `retain(t)` where `t` holds a field of the value and only goes here.
                    const t = switch (x.args[0]) {
                        .copy, .move => |p| if (p.proj.len == 0) p.local else null,
                        .constant => null,
                    };
                    if (t) |t_| {
                        const ti = &self.info[t_];
                        if (ti.writes == 1 and ti.src < conflict and ti.field != whole) {
                            ti.reads += 1;
                            // A second read of `t` makes it bad below.
                            if (ti.reads > 1) ti.bad = true;
                            const v = &self.info[ti.src];
                            v.retains += 1;
                            v.retain_site = self.at;
                            v.retain_field = ti.field;
                            return;
                        }
                    }
                }
                const ctx: Ctx = switch (x.kind) {
                    .borrow_mark, .borrow_mark_dyn, .borrow_check, .cmp_str, .str_len, .str_byte, .str_order,
                    .copy_str => .reads,
                    .dtor_str, .retain, .release_only, .free_object, .borrow_end => .other,
                };
                for (x.args) |o| self.operand(o, ctx);
            },
            .nop, .breakpoint => {},
        }
    }

    fn term(self: *Scan, t: *mir.Terminator) !void {
        var marks: MarkFinder = .{ .scan = self };
        try mir_opt.termPlaces(t, &marks);
        switch (t.kind) {
            .goto, .return_, .return_gen, .yield_end, .cancel_return, .unreachable_, .panic => {},
            .switch_ => |s| self.operand(s.discr, .other),
            .suspend_ => |s| if (s.value) |o| self.operand(o, .other),
            .drop => |d| {
                self.indexes(d.place);
                const p = d.place;
                const field: ?u32 = if (p.proj.len == 0)
                    whole
                else if (p.proj.len == 1 and p.proj[0] == .field)
                    p.proj[0].field.offset
                else
                    null;
                if (field == null or d.optional) {
                    if (p.proj.len == 0 or p.proj[0] != .deref) self.info[p.local].bad = true;
                    return;
                }
                try self.l.drops.append(self.alloc, .{ .b = self.at.b, .local = p.local, .field = field.? });
            },
            .call => |c| {
                switch (c.callee) {
                    .func => {},
                    .ptr, .func_union => |o| self.operand(o, .callee),
                    .trait => |tr| self.operand(tr.recv, .callee),
                    .extern_ptr, .gen_next, .gen_end, .fiber_resume => |o| self.operand(o, .other),
                }
                for (c.args) |o| self.operand(o, .other);
                if (c.dest) |d| self.writeUnder(d);
            },
        }
    }
};

/// Collects the places of the marks of captures (`Lists.mark_uses`).
const MarkFinder = struct {
    scan: *Scan,

    pub fn use(self: *MarkFinder, p: *mir.Place, _: anytype) !void {
        try self.scan.markUse(p.local);
    }
};
