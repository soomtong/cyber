//! MIR passes that run on a lowered body before the bytecode is generated (step 2 of
//! `docs/specs/2026-12-14-mid-ir-plan.md`).
//!
//! `forwardAddrs`: a local that only ever holds the address of one local `x` (`p = &x`, `p = &&x`, `p = raw &x`, or a
//! copy or `bitcast` of such a local) makes `p.*.f` the place `x.f`: the generator reads a register field of `x`
//! instead of loading through the pointer, like the tree generator's `addr_of_local_arg` for an inlined `&x`
//! argument. A local whose only reads were such places loses its writes, and so on along the copies.

const std = @import("std");
const cy = @import("cyber.zig");
const mir = cy.mir;
const LocalId = mir.LocalId;

const none = std.math.maxInt(u32);
/// More than one local, or a write that is not an address: the local is left alone.
const conflict = none - 1;

/// The working lists, kept from one body to the next (`mir_bc.Cache`).
pub const Lists = struct {
    addr: std.ArrayList(LocalId) = .empty,
    reads: std.ArrayList(u32) = .empty,
    target: std.ArrayList(u32) = .empty,
    words: std.ArrayList(usize) = .empty,
    sets: std.ArrayList(std.DynamicBitSetUnmanaged) = .empty,
    pred_start: std.ArrayList(u32) = .empty,
    preds: std.ArrayList(mir.BlockId) = .empty,
    fill: std.ArrayList(u32) = .empty,

    pub fn deinit(self: *Lists, alloc: std.mem.Allocator) void {
        self.addr.deinit(alloc);
        self.reads.deinit(alloc);
        self.target.deinit(alloc);
        self.words.deinit(alloc);
        self.sets.deinit(alloc);
        self.pred_start.deinit(alloc);
        self.preds.deinit(alloc);
        self.fill.deinit(alloc);
    }
};

/// See the file comment.
pub fn forwardAddrs(alloc: std.mem.Allocator, body: *mir.Body, l: *Lists) !void {
    const nl = body.locals.items.len;
    const addr = try take(LocalId, alloc, &l.addr, nl);
    @memset(addr, none);
    const first = body.firstFree();
    for (0..first) |x| addr[x] = conflict;

    // What each local holds: `none` while no write is seen, then the local whose address every write gives, or
    // `conflict`. A copy of a local that is still `none` gives nothing yet, so the writes are visited again until
    // nothing changes.
    var any = false;
    var changed = true;
    while (changed) {
        changed = false;
        for (body.blocks.items) |*block| {
            for (block.stmts.items) |*stmt| {
                var it: PlaceIter = .{ .stmt = stmt };
                while (it.next()) |use| {
                    if (use.kind == .borrow and !hasDeref(use.place.*)) changed = set(addr, use.place.local, conflict) or changed;
                }
                const a = switch (stmt.kind) {
                    .assign => |a| a,
                    .intrinsic => |x| {
                        if (x.dest) |d| changed = writeOther(addr, d) or changed;
                        continue;
                    },
                    else => continue,
                };
                if (hasDeref(a.place)) continue;
                if (a.place.proj.len != 0) {
                    changed = set(addr, a.place.local, conflict) or changed;
                    continue;
                }
                const v: LocalId = switch (a.rvalue) {
                    .borrow => |b| if (b.place.proj.len == 0) b.place.local else conflict,
                    .use => |op| copyAddr(addr, op),
                    .cast => |c| if (c.op == .bitcast) copyAddr(addr, c.operand) else conflict,
                    else => conflict,
                };
                if (v == none) continue;
                if (v != conflict) any = true;
                changed = set(addr, a.place.local, v) or changed;
            }
            const term = &block.term.?;
            var it: PlaceIter = .{ .term = term };
            while (it.next()) |use| {
                if (use.kind == .borrow and !hasDeref(use.place.*)) changed = set(addr, use.place.local, conflict) or changed;
                if (use.kind == .write) changed = writeOther(addr, use.place.*) or changed;
            }
        }
    }
    if (!any) return;

    // The storage of each target `x` that every path to a point has started and not ended there (a forward
    // must-analysis over `storage_live` · `storage_dead`, like `mir.verify`): `p.*` is only made `x` where `x` is
    // there. A pointer can outlive its local in code that is not safe (`Ptr` of a local returned by an inlined call).
    const target = try take(u32, alloc, &l.target, nl);
    @memset(target, none);
    var nt: u32 = 0;
    for (addr) |x| {
        if (x == none or x == conflict or target[x] != none) continue;
        target[x] = nt;
        nt += 1;
    }
    const blocks = body.blocks.items;
    const nb = blocks.len;
    const words_per = (nt + @bitSizeOf(usize) - 1) / @bitSizeOf(usize);
    const words = try take(usize, alloc, &l.words, words_per * (nb + 2));
    @memset(words, std.math.maxInt(usize));
    const sets = try take(std.DynamicBitSetUnmanaged, alloc, &l.sets, nb + 2);
    for (sets, 0..) |*set_, i| set_.* = .{ .bit_length = nt, .masks = words[i * words_per ..].ptr };
    const outs = sets[0..nb];
    var cur = sets[nb];
    var entry = sets[nb + 1];
    entry.setRangeValue(.{ .start = 0, .end = nt }, false);
    for (0..first) |x| {
        if (target[x] != none) entry.set(target[x]);
    }
    // The predecessors of each block, in one list.
    const pred_start = try take(u32, alloc, &l.pred_start, nb + 1);
    @memset(pred_start, 0);
    for (blocks) |*block| {
        var it = block.term.?.successors();
        while (it.next()) |succ| pred_start[succ + 1] += 1;
    }
    for (1..nb + 1) |i| pred_start[i] += pred_start[i - 1];
    const preds = try take(mir.BlockId, alloc, &l.preds, pred_start[nb]);
    const fill = try take(u32, alloc, &l.fill, nb);
    @memcpy(fill, pred_start[0..nb]);
    for (blocks, 0..) |*block, b| {
        var it = block.term.?.successors();
        while (it.next()) |succ| {
            preds[fill[succ]] = @intCast(b);
            fill[succ] += 1;
        }
    }
    const Live = struct {
        fn blockIn(b: usize, cur_: *std.DynamicBitSetUnmanaged, entry_: *const std.DynamicBitSetUnmanaged,
            outs_: []std.DynamicBitSetUnmanaged, ps: []const mir.BlockId) void {
            cur_.setRangeValue(.{ .start = 0, .end = cur_.bit_length }, true);
            if (b == mir.entry_block) cur_.setIntersection(entry_.*);
            for (ps) |p| cur_.setIntersection(outs_[p]);
        }
        fn apply(stmt: *const mir.Stmt, tgt: []const u32, cur_: *std.DynamicBitSetUnmanaged) void {
            switch (stmt.kind) {
                .storage_live => |x| if (tgt[x] != none) cur_.set(tgt[x]),
                .storage_dead => |x| if (tgt[x] != none) cur_.unset(tgt[x]),
                else => {},
            }
        }
    };
    changed = true;
    while (changed) {
        changed = false;
        for (blocks, 0..) |*block, b| {
            Live.blockIn(b, &cur, &entry, outs, preds[pred_start[b]..pred_start[b + 1]]);
            for (block.stmts.items) |*stmt| Live.apply(stmt, target, &cur);
            if (!cur.eql(outs[b])) {
                outs[b].setRangeValue(.{ .start = 0, .end = nt }, false);
                outs[b].setUnion(cur);
                changed = true;
            }
        }
    }

    // `p.*.rest` → `x.rest`, where `p.*` has the type of `x` and the storage of `x` is live.
    var rewrote = false;
    for (blocks, 0..) |*block, b| {
        Live.blockIn(b, &cur, &entry, outs, preds[pred_start[b]..pred_start[b + 1]]);
        for (block.stmts.items) |*stmt| {
            var it: PlaceIter = .{ .stmt = stmt };
            while (it.next()) |use| rewrote = forward(body, addr, target, &cur, use.place) or rewrote;
            Live.apply(stmt, target, &cur);
        }
        var it: PlaceIter = .{ .term = &block.term.? };
        while (it.next()) |use| rewrote = forward(body, addr, target, &cur, use.place) or rewrote;
    }
    if (!rewrote) return;

    // The writes of a local that holds an address and that nothing reads any more do nothing (`undef` makes no
    // code). Removing one can leave its source unread, so this goes on until nothing changes.
    const reads = try take(u32, alloc, &l.reads, nl);
    @memset(reads, 0);
    for (body.blocks.items) |*block| {
        for (block.stmts.items) |*stmt| countReads(stmt, null, reads);
        countReads(null, &block.term.?, reads);
    }
    changed = true;
    while (changed) {
        changed = false;
        for (body.blocks.items) |*block| {
            for (block.stmts.items) |*stmt| {
                const a = switch (stmt.kind) {
                    .assign => |*a| a,
                    else => continue,
                };
                if (a.place.proj.len != 0 or a.rvalue == .undef) continue;
                const p = a.place.local;
                if (addr[p] == none or addr[p] == conflict or reads[p] != 0) continue;
                switch (a.rvalue) {
                    .use => |op| unread(op, reads),
                    .cast => |c| unread(c.operand, reads),
                    .borrow => {},
                    else => continue,
                }
                a.rvalue = .{ .undef = body.locals.items[p].type };
                changed = true;
            }
        }
    }
}

/// Merges `v` into what `x` holds. Returns whether it changed.
fn set(addr: []LocalId, x: LocalId, v: LocalId) bool {
    const old = addr[x];
    const new = if (old == none) v else if (old == v) old else conflict;
    addr[x] = new;
    return new != old;
}

/// A write of `p` that is not an address.
fn writeOther(addr: []LocalId, p: mir.Place) bool {
    if (hasDeref(p)) return false;
    return set(addr, p.local, conflict);
}

/// The address a copy of the operand holds: `none` while its source is not known.
fn copyAddr(addr: []const LocalId, op: mir.Operand) LocalId {
    return switch (op) {
        .copy, .move => |p| if (p.proj.len == 0) addr[p.local] else conflict,
        .constant => conflict,
    };
}

fn forward(body: *const mir.Body, addr: []const LocalId, target: []const u32, live: *const std.DynamicBitSetUnmanaged,
    p: *mir.Place) bool {
    if (p.proj.len == 0 or p.proj[0] != .deref) return false;
    const x = addr[p.local];
    if (x == none or x == conflict) return false;
    if (!live.isSet(target[x])) return false;
    const ptr_t = body.locals.items[p.local].type;
    const child = ptr_t.getRefLikeChild() orelse return false;
    if (child != body.locals.items[x].type) return false;
    p.* = .{ .local = x, .proj = p.proj[1..] };
    return true;
}

fn unread(op: mir.Operand, reads: []u32) void {
    switch (op) {
        .copy, .move => |p| {
            if (p.proj.len == 0 and reads[p.local] > 0) reads[p.local] -= 1;
        },
        .constant => {},
    }
}

fn hasDeref(p: mir.Place) bool {
    for (p.proj) |proj| {
        if (proj == .deref) return true;
    }
    return false;
}

/// Counts the reads of each local: every place but a write of the whole local.
fn countReads(stmt: ?*mir.Stmt, term: ?*mir.Terminator, reads: []u32) void {
    var it: PlaceIter = .{ .stmt = stmt, .term = term };
    while (it.next()) |use| {
        const p = use.place.*;
        for (p.proj) |proj| {
            if (proj == .index) reads[proj.index] += 1;
        }
        if (use.kind == .write and p.proj.len == 0) continue;
        reads[p.local] += 1;
    }
}

fn take(comptime T: type, alloc: std.mem.Allocator, list: *std.ArrayList(T), n: usize) ![]T {
    list.items.len = 0;
    try list.ensureTotalCapacity(alloc, n);
    list.items.len = n;
    return list.items;
}

/// The places of a statement or a terminator, by pointer so a pass can change them. The operand lists of a body are
/// in its arena, which it can change.
const PlaceIter = struct {
    stmt: ?*mir.Stmt = null,
    term: ?*mir.Terminator = null,
    i: usize = 0,

    const Use = struct {
        place: *mir.Place,
        kind: enum { read, write, borrow },
    };

    fn next(self: *PlaceIter) ?Use {
        while (true) {
            const i = self.i;
            self.i += 1;
            const res = if (self.stmt) |s| stmtPlace(s, i) else termPlace(self.term.?, i);
            switch (res) {
                .done => return null,
                .skip => continue,
                .use => |u| return u,
            }
        }
    }

    const Res = union(enum) { done, skip, use: Use };

    fn op(o: *const mir.Operand) Res {
        return switch (o.*) {
            .copy => |*p| .{ .use = .{ .place = @constCast(p), .kind = .read } },
            .move => |*p| .{ .use = .{ .place = @constCast(p), .kind = .read } },
            .constant => .skip,
        };
    }

    fn ops(list: []const mir.Operand, i: usize) Res {
        if (i >= list.len) return .done;
        return op(&list[i]);
    }

    fn read(p: *mir.Place) Res {
        return .{ .use = .{ .place = p, .kind = .read } };
    }

    fn stmtPlace(s: *mir.Stmt, i: usize) Res {
        switch (s.kind) {
            .assign => |*a| {
                if (i == 0) return .{ .use = .{ .place = &a.place, .kind = .write } };
                const j = i - 1;
                return switch (a.rvalue) {
                    .use => |*o| if (j == 0) op(o) else .done,
                    .binop => |*b| switch (j) {
                        0 => op(&b.left),
                        1 => op(&b.right),
                        else => .done,
                    },
                    .offset => |*o| switch (j) {
                        0 => op(&o.base),
                        1 => op(&o.index),
                        else => .done,
                    },
                    .compare => |*c| switch (j) {
                        0 => op(&c.left),
                        1 => op(&c.right),
                        else => .done,
                    },
                    .unop => |*u| if (j == 0) op(&u.operand) else .done,
                    .cast => |*c| if (j == 0) op(&c.operand) else .done,
                    .borrow => |*b| if (j == 0) .{ .use = .{ .place = &b.place, .kind = .borrow } } else .done,
                    .aggregate => |*ag| ops(ag.operands, j),
                    .closure => |*cl| ops(cl.captures, j),
                    .func_union => |*f| if (j == 0) op(&f.operand) else .done,
                    .lift => |*lf| if (j == 0) op(&lf.operand) else .done,
                    .trait_obj => |*t| if (j == 0) op(&t.operand) else .done,
                    .unwrap_addr => |*u| if (j == 0) op(&u.operand) else .done,
                    .string, .func_ptr, .global_addr, .undef => .done,
                };
            },
            .retain => |*p| return if (i == 0) read(p) else .done,
            .intrinsic => |*x| {
                if (i < x.args.len) return op(&x.args[i]);
                if (i == x.args.len) {
                    if (x.dest) |*d| return .{ .use = .{ .place = d, .kind = .write } };
                }
                return .done;
            },
            .storage_live, .storage_dead, .nop, .breakpoint => return .done,
        }
    }

    fn termPlace(t: *mir.Terminator, i: usize) Res {
        switch (t.kind) {
            .goto, .return_, .return_gen, .yield_end, .cancel_return, .unreachable_, .panic => return .done,
            .switch_ => |*s| return if (i == 0) op(&s.discr) else .done,
            .drop => |*d| return if (i == 0) read(&d.place) else .done,
            .suspend_ => |*s| {
                if (i == 0) {
                    if (s.value) |*v| return op(v);
                }
                return .done;
            },
            .call => |*c| {
                // The callee's operand, the arguments, then the destination.
                var j = i;
                switch (c.callee) {
                    .func => {},
                    .ptr, .func_union, .extern_ptr, .gen_next, .gen_end, .fiber_resume => |*o| {
                        if (j == 0) return op(o);
                        j -= 1;
                    },
                    .trait => |*tr| {
                        if (j == 0) return op(&tr.recv);
                        j -= 1;
                    },
                }
                if (j < c.args.len) return op(&c.args[j]);
                if (j == c.args.len) {
                    if (c.dest) |*d| return .{ .use = .{ .place = d, .kind = .write } };
                }
                return .done;
            },
        }
    }
};
