//! Shortens the paths through a body before the bytecode is generated (step 2 of `docs/specs/2026-12-24-jit-plan.md`).
//!
//! - Merge. A block that only one `goto` leads to is appended to the block with that `goto`.
//! - Thread. A block `j` that ends with a test, and that several blocks lead to, is copied into a block `a` before it
//!   when `a` makes the value that is tested: `a` then goes straight to the side that the test picks. The result of an
//!   inlined `next` (`none` on one path, a value on the other), of `and` · `or` and of an `if` expression are tested
//!   right after the paths that make them meet.
//!
//! - Never. The way on after a call that does not return (`panic`) goes to one block that does nothing, so that it does
//!   not count as a way to the code after the call.
//!
//! A loop head is not copied: the number of backward jumps, each a checkpoint that uses fuel, stays the same.
//! A block that nothing leads to any more is emptied (`Block.dead`).

const std = @import("std");
const cy = @import("cyber.zig");
const mir = cy.mir;
const mir_opt = @import("mir_opt.zig");
const LocalId = mir.LocalId;
const BlockId = mir.BlockId;

/// The most statements in a test block that is copied.
const max_copy = 8;
/// The most rounds over the blocks. One more is needed only when a copy leaves a block with one way to it.
const max_rounds = 4;

/// The working lists, kept from one body to the next (`mir_bc.Cache`).
pub const Lists = struct {
    preds: std.ArrayList(u32) = .empty,
    reached: std.ArrayList(bool) = .empty,
    stack: std.ArrayList(BlockId) = .empty,
    pred_start: std.ArrayList(u32) = .empty,
    pred_list: std.ArrayList(BlockId) = .empty,

    pub fn deinit(self: *Lists, alloc: std.mem.Allocator) void {
        self.preds.deinit(alloc);
        self.reached.deinit(alloc);
        self.stack.deinit(alloc);
        self.pred_start.deinit(alloc);
        self.pred_list.deinit(alloc);
    }
};

/// Needs the successors of the body (`Body.buildSuccs`), and leaves them out of date when it returns true. `addressed`:
/// the locals whose address is taken.
pub fn simplify(alloc: std.mem.Allocator, body: *mir.Body, addressed: []const bool, l: *Lists) !bool {
    if (body.blocks.items.len < 2) return false;
    var any = try cutNever(body);
    if (any) {
        try sweep(alloc, body, l);
        try body.buildSuccs();
    }
    const nb = body.blocks.items.len;
    try l.preds.resize(alloc, nb);
    const preds = l.preds.items;
    @memset(preds, 0);
    // The entry keeps one more, so that it is never merged into a block.
    preds[mir.entry_block] = 1;
    for (body.succ_list.items) |s| preds[s] += 1;

    var f: Flow = .{ .body = body, .preds = preds, .addressed = addressed };
    // Whether an edge went away. Else every block that is not `dead` is still reached.
    var cut = false;
    for (0..max_rounds) |_| {
        // Whether some block may have lost a way to it, so that another round can find more.
        var changed = false;
        for (0..nb) |b| {
            if (body.blocks.items[b].dead) continue;
            while (true) {
                if (try f.merge(@intCast(b))) {
                    any = true;
                } else if (f.fold(@intCast(b))) {
                    changed = true;
                } else break;
            }
        }
        for (0..nb) |b| {
            if (body.blocks.items[b].dead) continue;
            // Each copy goes one test further along the path.
            for (0..max_rounds) |_| {
                if (!try f.thread(@intCast(b))) break;
                changed = true;
            }
        }
        if (!changed) break;
        cut = true;
    }
    if (try skipEmpty(alloc, body)) cut = true;
    if (cut) try sweep(alloc, body, l);
    return any or cut;
}

/// Sends the edges to a block that does nothing on to where it goes. Its `storage_dead` markers go to the start of
/// that block: what ends there is not used after it on any path. An edge to a loop head stays, since the generator
/// ends a loop best with a `goto` (`mir_bc.genHeadCopy`).
fn skipEmpty(alloc: std.mem.Allocator, body: *mir.Body) !bool {
    const blocks = body.blocks.items;
    var any = false;
    for (blocks, 0..) |*b, bi| {
        if (b.dead) continue;
        switch (b.term.?.kind) {
            .goto => |*t| while (try skipTo(alloc, blocks, bi, t.*)) |to| {
                t.* = to;
                any = true;
            },
            .switch_ => |*s| {
                for (s.cases) |*case| while (try skipTo(alloc, blocks, bi, case.target)) |to| {
                    @constCast(case).target = to;
                    any = true;
                };
                while (try skipTo(alloc, blocks, bi, s.otherwise)) |to| {
                    s.otherwise = to;
                    any = true;
                }
                const same = for (s.cases) |case| {
                    if (case.target != s.otherwise) break false;
                } else true;
                if (same) b.term.?.kind = .{ .goto = s.otherwise };
            },
            else => {},
        }
        // An empty pad would come after the pad that it goes to when another pad goes there too, and jump back.
        const cancel = switch (b.term.?.kind) {
            .call => |*c| &c.cancel,
            .drop => |*d| &d.cancel,
            .suspend_ => |*s| &s.cancel,
            else => continue,
        };
        if (cancel.* != .pad) continue;
        while (try skipTo(alloc, blocks, bi, cancel.pad)) |to| {
            cancel.* = .{ .pad = to };
            any = true;
        }
    }
    return any;
}

fn skipTo(alloc: std.mem.Allocator, blocks: []mir.Block, from: usize, b: BlockId) !?BlockId {
    const block = &blocks[b];
    if (block.term.?.kind != .goto or block.loop_head or b == from) return null;
    const to = block.term.?.kind.goto;
    if (to == b or to == from or blocks[to].loop_head) return null;
    for (block.stmts.items) |s| {
        // Trace builds keep the labels.
        if (s.kind != .assign or s.kind.assign.rvalue != .undef) return null;
    }
    for (block.marks.items) |m| if (m.live) return null;
    if (block.marks.items.len > 0) {
        const dead = try blocks[to].marks.addManyAt(alloc, 0, block.marks.items.len);
        for (dead, block.marks.items) |*d, m| d.* = .{ .at = 0, .local = m.local, .live = false };
        // They are moved once: later edges to the block find none.
        block.marks.items.len = 0;
    }
    return to;
}

/// Makes the body of a loop the first way on from the test in its head, and the exit the second. The first one is laid
/// out right after the test (`mir.layout`), so the exit comes after the loop, and the loop can end with a copy of the
/// test (`mir_bc.genHeadCopy`). `while` · `for` over an iterator leave by a `break` in an `if`, which comes first else.
/// Needs the successors of the body, and keeps them up to date.
pub fn exitsLast(alloc: std.mem.Allocator, body: *mir.Body, l: *Lists) !void {
    const blocks = body.blocks.items;
    const nb = blocks.len;
    const any = for (blocks) |*b| {
        if (!b.dead and b.loop_head and b.term.?.kind == .switch_) break true;
    } else false;
    if (!any) return;

    try l.pred_start.resize(alloc, nb + 1);
    const start = l.pred_start.items;
    @memset(start, 0);
    for (body.succ_list.items) |s| start[s + 1] += 1;
    for (1..nb + 1) |i| start[i] += start[i - 1];
    try l.pred_list.resize(alloc, body.succ_list.items.len);
    try l.preds.resize(alloc, nb);
    @memcpy(l.preds.items, start[0..nb]);
    for (0..nb) |b| {
        for (body.succs(@intCast(b))) |s| {
            l.pred_list.items[l.preds.items[s]] = @intCast(b);
            l.preds.items[s] += 1;
        }
    }

    try l.reached.resize(alloc, nb);
    const reached = l.reached.items;
    for (blocks, 0..) |*b, h| {
        if (b.dead or !b.loop_head or b.term.?.kind != .switch_) continue;
        const s = &b.term.?.kind.switch_;
        if (s.cases.len != 1 or s.cases[0].value > 1 or body.operandType(s.discr).?.kind() != .bool) continue;
        // The blocks of the loop are the ones that reach a jump back to its head without going through the head. The
        // lowering makes the head before the blocks of the loop and after the block that enters it, so the number of a
        // block tells which jumps go back.
        @memset(reached, false);
        reached[h] = true;
        l.stack.items.len = 0;
        for (l.pred_list.items[start[h]..start[h + 1]]) |p| {
            if (p > h and !reached[p]) {
                reached[p] = true;
                try l.stack.append(alloc, p);
            }
        }
        while (l.stack.pop()) |x| {
            for (l.pred_list.items[start[x]..start[x + 1]]) |p| {
                if (reached[p]) continue;
                reached[p] = true;
                try l.stack.append(alloc, p);
            }
        }
        const exit = s.cases[0].target;
        if (reached[exit] or !reached[s.otherwise]) continue;
        const cases = try body.dupe(mir.SwitchCase, &.{.{ .value = 1 - s.cases[0].value, .target = s.otherwise }});
        s.cases = cases;
        s.otherwise = exit;
        const succs = body.succ_list.items[body.succ_start.items[h]..body.succ_start.items[h + 1]];
        std.mem.swap(BlockId, &succs[0], &succs[1]);
    }
}

/// Empties the blocks that the entry does not reach.
pub fn sweep(alloc: std.mem.Allocator, body: *mir.Body, l: *Lists) !void {
    const blocks = body.blocks.items;
    try l.reached.resize(alloc, blocks.len);
    const reached = l.reached.items;
    @memset(reached, false);
    reached[mir.entry_block] = true;
    l.stack.items.len = 0;
    try l.stack.append(alloc, mir.entry_block);
    while (l.stack.pop()) |b| {
        var it = blocks[b].term.?.successors();
        while (it.next()) |s| {
            if (reached[s]) continue;
            reached[s] = true;
            try l.stack.append(alloc, s);
        }
    }
    for (blocks, reached) |*b, ok| {
        if (!ok) empty(b);
    }
}

/// Sends the calls that do not return to one block. Returns whether there is such a call. A block that only they led to
/// is not reached any more.
fn cutNever(body: *mir.Body) !bool {
    var trap: ?BlockId = null;
    for (0..body.blocks.items.len) |b| {
        const term = &body.blocks.items[b].term.?;
        if (term.kind != .call or !neverReturns(term.kind.call.callee)) continue;
        const next = &body.blocks.items[term.kind.call.next];
        // Already sent there.
        if (next.term.?.kind == .unreachable_ and next.stmts.items.len == 0) continue;
        if (trap == null) {
            const node = term.node;
            trap = try body.addBlock();
            body.terminate(trap.?, .unreachable_, node);
        }
        body.blocks.items[b].term.?.kind.call.next = trap.?;
    }
    return trap != null;
}

pub fn neverReturns(callee: mir.Callee) bool {
    return callee == .func and callee.func.sig.ret.kind() == .never;
}

const Flow = struct {
    body: *mir.Body,
    /// The number of edges to each block.
    preds: []u32,
    addressed: []const bool,

    fn merge(self: *Flow, a: BlockId) !bool {
        const blocks = self.body.blocks.items;
        const j = switch (blocks[a].term.?.kind) {
            .goto => |j| j,
            else => return false,
        };
        if (j == a or self.preds[j] != 1) return false;
        try self.append(a, j, false);
        blocks[a].term = blocks[j].term;
        self.preds[j] = 0;
        empty(&blocks[j]);
        return true;
    }

    /// Takes one edge to block `j` away. When it was the last one the block is dead, and so are its own edges.
    fn dropEdge(self: *Flow, j: BlockId) void {
        self.preds[j] -= 1;
        if (self.preds[j] > 0) return;
        const block = &self.body.blocks.items[j];
        const term = block.term.?;
        empty(block);
        var it = term.successors();
        while (it.next()) |s| self.dropEdge(s);
    }

    /// Replaces a test whose value the block makes by a `goto`.
    fn fold(self: *Flow, a: BlockId) bool {
        const blocks = self.body.blocks.items;
        const s = switch (blocks[a].term.?.kind) {
            .switch_ => |s| s,
            else => return false,
        };
        const val = self.valueOf(s.discr, &.{blocks[a].stmts.items}) orelse return false;
        const target = pick(s, val);
        self.preds[target] += 1;
        const term = blocks[a].term.?;
        blocks[a].term.?.kind = .{ .goto = target };
        var it = term.successors();
        while (it.next()) |succ| self.dropEdge(succ);
        return true;
    }

    fn thread(self: *Flow, a: BlockId) !bool {
        const blocks = self.body.blocks.items;
        const j = switch (blocks[a].term.?.kind) {
            .goto => |j| j,
            else => return false,
        };
        const block = &blocks[j];
        if (j == a or block.loop_head or self.preds[j] < 2 or block.stmts.items.len > max_copy) return false;
        const s = switch (block.term.?.kind) {
            .switch_ => |s| s,
            else => return false,
        };
        const val = self.valueOf(s.discr, &.{ blocks[a].stmts.items, block.stmts.items }) orelse return false;
        const target = pick(s, val);
        try self.append(a, j, true);
        blocks[a].term.?.kind = .{ .goto = target };
        self.preds[target] += 1;
        self.dropEdge(j);
        return true;
    }

    /// Appends the statements and the markers of block `j` to block `a`. With `clone` block `j` stays, so the copies
    /// get operand lists of their own: a later pass changes operands in place.
    fn append(self: *Flow, a: BlockId, j: BlockId, clone: bool) !void {
        const body = self.body;
        const dst = &body.blocks.items[a];
        const src = &body.blocks.items[j];
        const base: u32 = @intCast(dst.stmts.items.len);
        try dst.marks.ensureUnusedCapacity(body.gpa, src.marks.items.len);
        for (src.marks.items) |m| dst.marks.appendAssumeCapacity(.{ .at = base + m.at, .local = m.local, .live = m.live });
        try dst.stmts.ensureUnusedCapacity(body.gpa, src.stmts.items.len);
        for (src.stmts.items) |s| dst.stmts.appendAssumeCapacity(if (clone) try self.cloneStmt(s) else s);
    }

    fn cloneStmt(self: *Flow, stmt: mir.Stmt) !mir.Stmt {
        var res = stmt;
        switch (res.kind) {
            .assign => |*a| switch (a.rvalue) {
                .aggregate => |*ag| ag.operands = try self.body.dupe(mir.Operand, ag.operands),
                .closure => |*c| c.captures = try self.body.dupe(mir.Operand, c.captures),
                else => {},
            },
            .intrinsic => |*x| x.args = try self.body.dupe(mir.Operand, x.args),
            else => {},
        }
        return res;
    }

    /// The value that `op_` has after the statements of `lists`, when they tell. The statements are read backward from
    /// the end of the last list.
    fn valueOf(self: *Flow, op_: mir.Operand, lists: []const []const mir.Stmt) ?u64 {
        var op = op_;
        var n = lists.len;
        var i = lists[n - 1].len;
        while (true) {
            const x = switch (op) {
                .constant => |c| return maskBits(c.bits, c.type.size()),
                .copy, .move => |p| if (p.proj.len == 0) p.local else return null,
            };
            if (self.addressed[x]) return null;
            const stmt = while (true) {
                if (i == 0) {
                    n -= 1;
                    if (n == 0) return null;
                    i = lists[n - 1].len;
                    continue;
                }
                i -= 1;
                const stmt = &lists[n - 1][i];
                switch (stmt.kind) {
                    .assign => |a| if (a.place.local == x and !mir_opt.hasDeref(a.place)) break stmt,
                    .intrinsic => |in| if (in.dest) |d| {
                        if (d.local == x and !mir_opt.hasDeref(d)) return null;
                    },
                    else => {},
                }
            };
            const a = stmt.kind.assign;
            if (a.place.proj.len != 0) return null;
            var before: [2][]const mir.Stmt = undefined;
            @memcpy(before[0..n], lists[0..n]);
            before[n - 1] = before[n - 1][0..i];
            switch (a.rvalue) {
                .use => |src| op = src,
                .compare => |c| {
                    if (c.cond != .eq and c.cond != .ne) return null;
                    const t = self.body.operandType(c.left).?;
                    if (t.kind() == .float) return null;
                    const l = self.valueOf(c.left, before[0..n]) orelse return null;
                    const r = self.valueOf(c.right, before[0..n]) orelse return null;
                    return @intFromBool((l == r) == (c.cond == .eq));
                },
                .unop => |u| {
                    if (u.op != .lnot and u.op != .is_zero) return null;
                    if (self.body.operandType(u.operand).?.kind() == .float) return null;
                    const v = self.valueOf(u.operand, before[0..n]) orelse return null;
                    return @intFromBool(v == 0);
                },
                else => return null,
            }
        }
    }
};

/// Where a `switch_` goes for the value `val`.
fn pick(s: anytype, val: u64) BlockId {
    for (s.cases) |case| {
        if (case.value == val) return case.target;
    }
    return s.otherwise;
}

fn empty(block: *mir.Block) void {
    block.stmts.items.len = 0;
    block.marks.items.len = 0;
    block.term.?.kind = .unreachable_;
    block.dead = true;
}

/// The low `size` bytes of the bits of a constant.
fn maskBits(bits: u64, size: usize) u64 {
    if (size >= 8) return bits;
    return bits & ((@as(u64, 1) << @intCast(size * 8)) - 1);
}
