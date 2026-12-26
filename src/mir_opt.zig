//! MIR passes that run on a lowered body before the bytecode is generated (step 2 of
//! `docs/specs/2026-12-14-mid-ir-plan.md`).
//!
//! `forwardAddrs` replaces a place behind a pointer with the local it points at. When a local `p` only ever holds the
//! address of one local `x` (`p = &x`, `p = &&x`, `p = raw &x`, or a copy or `bitcast` of such a local), the place
//! `p.*.f` becomes `x.f`: the generator reads a register field of `x` instead of loading through the pointer. An
//! inlined `&x` argument is the common case. When such places were the only reads of `p`, the writes of `p` are removed
//! too, and so on along the copies.

const std = @import("std");
const cy = @import("cyber.zig");
const mir = cy.mir;
const mir_flow = @import("mir_flow.zig");
const LocalId = mir.LocalId;

const none = std.math.maxInt(u32);
/// The local holds addresses of more than one local, or has a write that is not an address. It is left alone.
const conflict = none - 1;

/// The working lists, kept from one body to the next (`mir_bc.Cache`).
pub const Lists = struct {
    addr: std.ArrayList(LocalId) = .empty,
    reads: std.ArrayList(u32) = .empty,
    /// The copies of a whole local to a whole local (`forwardAddrs`).
    copies: std.ArrayList(*mir.Stmt) = .empty,
    /// The writes of an address or a copy that may become dead.
    defs: std.ArrayList(*mir.Stmt) = .empty,
    sites: std.ArrayList(Site) = .empty,
    target: std.ArrayList(u32) = .empty,
    words: std.ArrayList(usize) = .empty,
    pred_start: std.ArrayList(u32) = .empty,
    preds: std.ArrayList(mir.BlockId) = .empty,
    fill: std.ArrayList(u32) = .empty,
    queue: std.ArrayList(mir.BlockId) = .empty,
    queued: std.ArrayList(bool) = .empty,
    /// `dropIdleMarks`: the writes and the other reads of each local.
    mark_writes: std.ArrayList(u32) = .empty,
    mark_reads: std.ArrayList(u32) = .empty,

    pub fn deinit(self: *Lists, alloc: std.mem.Allocator) void {
        self.addr.deinit(alloc);
        self.reads.deinit(alloc);
        self.copies.deinit(alloc);
        self.defs.deinit(alloc);
        self.sites.deinit(alloc);
        self.target.deinit(alloc);
        self.words.deinit(alloc);
        self.pred_start.deinit(alloc);
        self.preds.deinit(alloc);
        self.fill.deinit(alloc);
        self.queue.deinit(alloc);
        self.queued.deinit(alloc);
        self.mark_writes.deinit(alloc);
        self.mark_reads.deinit(alloc);
    }
};

/// Keeps only the check of a shared mark of a borrow (`borrow_mark`) and removes its ends when nothing that runs while it
/// lives can see it. Only a check of a write (`borrow_check`) or an exclusive mark looks at a shared mark, and only
/// a call or a drop runs other code that could do so. The common case is a borrow argument of a call that was inlined
/// (`xs[i].get()`): its mark and end are a few loads apart.
/// Pushing the mark also checks it against the exclusive marks that are there (`for xs |&&r|` up the stack), so the mark
/// stays as a check that records nothing (`MarkFlags.check_only`). Without an exclusive mark that is one branch.
/// The mark's local must be written by the mark alone and read by its ends alone. From the mark, every path must reach
/// an end or a panic through statements and jumps that look at no mark.
pub fn dropIdleMarks(alloc: std.mem.Allocator, body: *mir.Body, l: *Lists) !void {
    const blocks = body.blocks.items;
    var any = false;
    for (blocks) |*block| {
        for (block.stmts.items) |*stmt| {
            if (stmt.kind == .intrinsic and isIdleCandidate(stmt.kind.intrinsic)) any = true;
        }
    }
    if (!any) return;
    const nl = body.locals.items.len;
    const writes = try take(u32, alloc, &l.mark_writes, nl);
    @memset(writes, 0);
    const reads = try take(u32, alloc, &l.mark_reads, nl);
    @memset(reads, 0);
    var counter: UseCounter = .{ .writes = writes, .reads = reads };
    for (blocks) |*block| {
        for (block.stmts.items) |*stmt| {
            if (endOf(stmt) != null) continue;
            try stmtPlaces(stmt, &counter);
        }
        if (block.term) |*t| {
            if (dropOf(t) == null) try termPlaces(t, &counter);
        }
    }
    const queued = try take(bool, alloc, &l.queued, blocks.len);
    var changed = false;
    for (blocks, 0..) |*block, b| {
        for (block.stmts.items, 0..) |*stmt, si| {
            if (stmt.kind != .intrinsic or !isIdleCandidate(stmt.kind.intrinsic)) continue;
            const dest = stmt.kind.intrinsic.dest orelse continue;
            if (dest.proj.len != 0 or writes[dest.local] != 1 or reads[dest.local] != 0) continue;
            @memset(queued, false);
            if (!try idleFrom(alloc, body, l, queued, @intCast(b), si + 1, dest.local)) continue;
            // The operand lists are in the body's arena.
            const flags = &@constCast(stmt.kind.intrinsic.args)[2].constant.bits;
            var f: mir.MarkFlags = @bitCast(@as(u16, @truncate(flags.*)));
            f.check_only = true;
            flags.* = @as(u16, @bitCast(f));
            changed = true;
            for (blocks) |*other| {
                for (other.stmts.items) |*end| {
                    if (endOf(end) == dest.local) end.kind = .{ .nop = "" };
                }
                if (other.term) |*t| {
                    if (dropOf(t) == dest.local) t.kind = .{ .goto = t.kind.drop.next };
                }
            }
        }
    }
    // A drop that became a jump has no cancel edge.
    if (changed) try body.buildSuccs();
}

/// A shared mark with flags that can be changed (`dropIdleMarks`).
fn isIdleCandidate(x: anytype) bool {
    return x.kind == .borrow_mark and isSharedMark(x) and
        !@as(mir.MarkFlags, @bitCast(@as(u16, @truncate(x.args[2].constant.bits)))).check_only;
}

fn isSharedMark(x: anytype) bool {
    return switch (x.kind) {
        .borrow_mark_dyn => true,
        .borrow_mark => x.args.len == 3 and x.args[2] == .constant and !@as(mir.MarkFlags, @bitCast(@as(u16, @truncate(x.args[2].constant.bits)))).ex,
        else => false,
    };
}

/// The local that a `drop` terminator ends, when it is a whole local. The `@deinit` of a mark ends it.
fn dropOf(t: *const mir.Terminator) ?LocalId {
    if (t.kind != .drop) return null;
    const d = t.kind.drop;
    if (d.place.proj.len != 0 or d.optional) return null;
    return d.place.local;
}

/// The local of the mark that `stmt` ends, when it is a `borrow_end` of a local (or of its `id` field).
fn endOf(stmt: *const mir.Stmt) ?LocalId {
    if (stmt.kind != .intrinsic) return null;
    const x = stmt.kind.intrinsic;
    if (x.kind != .borrow_end or x.args.len != 1) return null;
    return switch (x.args[0]) {
        .copy, .move => |p| if (hasDeref(p)) null else p.local,
        .constant => null,
    };
}

const UseCounter = struct {
    writes: []u32,
    reads: []u32,

    pub fn use(self: *UseCounter, place: *mir.Place, kind: UseKind) !void {
        if (kind == .write and place.proj.len == 0) {
            self.writes[place.local] += 1;
        } else {
            // A write of a part counts as a read: the local is not the mark's alone.
            self.reads[place.local] += 1;
        }
    }
};

/// Whether block `b` only traps, maybe after jumps through empty blocks: what leads to it does not return.
fn noReturn(blocks: []const mir.Block, b: mir.BlockId) bool {
    var cur = b;
    for (0..8) |_| {
        const block = &blocks[cur];
        for (block.stmts.items) |stmt| {
            if (stmt.kind != .nop) return false;
        }
        const term = block.term orelse return false;
        switch (term.kind) {
            .unreachable_ => return true,
            .goto => |next| cur = next,
            else => return false,
        }
    }
    return false;
}

/// Whether every path from statement `start` of block `b` reaches an end of `local` or a panic without looking at a
/// mark (`dropIdleMarks`).
fn idleFrom(alloc: std.mem.Allocator, body: *mir.Body, l: *Lists, queued: []bool, b: mir.BlockId, start: usize, local: LocalId) !bool {
    const blocks = body.blocks.items;
    l.queue.items.len = 0;
    try l.queue.append(alloc, b);
    var first = true;
    while (l.queue.pop()) |cur| {
        const block = &blocks[cur];
        const from = if (first) start else 0;
        first = false;
        var ended = false;
        for (block.stmts.items[from..]) |*stmt| {
            if (endOf(stmt) == local) {
                ended = true;
                break;
            }
            if (stmt.kind != .intrinsic) continue;
            const x = stmt.kind.intrinsic;
            switch (x.kind) {
                .borrow_check => return false,
                .borrow_mark => if (!isSharedMark(x)) return false,
                else => {},
            }
        }
        if (ended) continue;
        const term = block.term orelse return false;
        if (dropOf(&term) == local) continue;
        switch (term.kind) {
            .goto, .switch_ => {},
            .panic, .unreachable_ => continue,
            // A call that does not return (`panic_oob`) ends the program's run of this path.
            .call => |c| if (mir_flow.neverReturns(c.callee) or noReturn(blocks, c.next)) continue else return false,
            else => return false,
        }
        for (body.succs(cur)) |succ| {
            // A path back to the mark would see it again.
            if (succ == b) return false;
            if (queued[succ]) continue;
            queued[succ] = true;
            try l.queue.append(alloc, succ);
        }
    }
    return true;
}

/// Replaces places behind a pointer to a local with places of that local (see the file comment). Needs the successors
/// of the body (`Body.buildSuccs`).
pub fn forwardAddrs(alloc: std.mem.Allocator, body: *mir.Body, l: *Lists) !void {
    if (!body.local_addrs) return;
    const nl = body.locals.items.len;
    const addr = try take(LocalId, alloc, &l.addr, nl);
    @memset(addr, none);
    const first = body.firstFree();
    for (0..first) |x| addr[x] = conflict;
    const reads = try take(u32, alloc, &l.reads, nl);
    @memset(reads, 0);
    const blocks = body.blocks.items;

    // One pass over the body collects what each local holds (`addr`): `none` while no write is seen, then the local
    // whose address every write gives, or `conflict`. The copies of a whole local are kept and visited again until
    // nothing changes, because a copy of a local that is still `none` gives nothing yet. The pass also collects the
    // reads of each local, the writes that may become dead, and the places `p.*...` that may be forwarded, with where
    // they are.
    var any = false;
    l.copies.items.len = 0;
    l.defs.items.len = 0;
    l.sites.items.len = 0;
    var visitor: Visitor = .{ .alloc = alloc, .l = l, .addr = addr, .reads = reads };
    for (blocks, 0..) |*block, b| {
        visitor.block = @intCast(b);
        for (block.stmts.items, 0..) |*stmt, si| {
            switch (stmt.kind) {
                .nop, .breakpoint => continue,
                else => {},
            }
            visitor.stmt = @intCast(si);
            try stmtPlaces(stmt, &visitor);
            const a = switch (stmt.kind) {
                .assign => |a| a,
                .intrinsic => |x| {
                    if (x.dest) |d| _ = writeOther(addr, d);
                    continue;
                },
                else => continue,
            };
            if (a.place.proj.len != 0) continue;
            switch (a.rvalue) {
                .borrow => |bw| if (bw.place.proj.len == 0) {
                    any = true;
                    _ = set(addr, a.place.local, bw.place.local);
                    try l.defs.append(alloc, stmt);
                } else {
                    _ = set(addr, a.place.local, conflict);
                },
                .use => |op| if (copyOf(op)) |_| {
                    try l.copies.append(alloc, stmt);
                } else {
                    _ = set(addr, a.place.local, conflict);
                },
                .cast => |c| if (c.op == .bitcast and copyOf(c.operand) != null) {
                    try l.copies.append(alloc, stmt);
                } else {
                    _ = set(addr, a.place.local, conflict);
                },
                else => _ = set(addr, a.place.local, conflict),
            }
        }
        visitor.stmt = term_site;
        try termPlaces(&block.term.?, &visitor);
    }
    if (!any or l.sites.items.len == 0) return;
    var changed = true;
    while (changed) {
        changed = false;
        for (l.copies.items) |stmt| {
            const a = stmt.kind.assign;
            const v = addr[copyOf(copySrc(a.rvalue)).?];
            if (v == none) continue;
            changed = set(addr, a.place.local, v) or changed;
        }
    }
    for (l.copies.items) |stmt| try l.defs.append(alloc, stmt);

    // `p.*` is made `x` only where the storage of the target `x` is live: every path to that point has started it and
    // not ended it. This is a forward must-analysis over `storage_live` · `storage_dead`, like `mir.verify`. It is
    // needed because a pointer can outlive its local in code that is not safe (`Ptr` of a local returned by an inlined
    // call).
    const target = try take(u32, alloc, &l.target, nl);
    @memset(target, none);
    var nt: u32 = 0;
    for (addr) |x| {
        if (x == none or x == conflict or target[x] != none) continue;
        target[x] = nt;
        nt += 1;
    }
    if (nt == 0) return;
    // Each set takes `wp` words: `outs`, `gen` and `kill` of each block, then `cur` and `entry`. The bits past `nt` are
    // not read. They are set in `entry` like in the other sets, so that they never change an `out`.
    const nb = blocks.len;
    const wp = (nt + @bitSizeOf(usize) - 1) / @bitSizeOf(usize);
    const words = try take(usize, alloc, &l.words, wp * (3 * nb + 2));
    const outs = words[0 .. nb * wp];
    const gen = words[nb * wp .. 2 * nb * wp];
    const kill = words[2 * nb * wp .. 3 * nb * wp];
    const cur_w = words[3 * nb * wp ..][0..wp];
    const entry = words[(3 * nb + 1) * wp ..][0..wp];
    @memset(outs, ~@as(usize, 0));
    @memset(words[nb * wp ..], 0);
    if (nt % @bitSizeOf(usize) != 0) entry[wp - 1] = ~@as(usize, 0) << @intCast(nt % @bitSizeOf(usize));
    for (0..first) |x| {
        if (target[x] != none) setBit(entry, target[x]);
    }
    for (blocks, 0..) |*block, b| {
        const g = gen[b * wp ..][0..wp];
        const k = kill[b * wp ..][0..wp];
        for (block.marks.items) |m| {
            const t = target[m.local];
            if (t == none) continue;
            if (m.live) {
                setBit(g, t);
                unsetBit(k, t);
            } else {
                setBit(k, t);
                unsetBit(g, t);
            }
        }
    }
    // The predecessors of each block, in one list.
    const pred_start = try take(u32, alloc, &l.pred_start, nb + 1);
    @memset(pred_start, 0);
    for (body.succ_list.items) |succ| pred_start[succ + 1] += 1;
    for (1..nb + 1) |i| pred_start[i] += pred_start[i - 1];
    const preds = try take(mir.BlockId, alloc, &l.preds, pred_start[nb]);
    const fill = try take(u32, alloc, &l.fill, nb);
    @memcpy(fill, pred_start[0..nb]);
    for (0..nb) |b| {
        for (body.succs(@intCast(b))) |succ| {
            preds[fill[succ]] = @intCast(b);
            fill[succ] += 1;
        }
    }
    const In = struct {
        /// What every path has live at the start of block `b`: the meet of its predecessors' `outs`.
        fn of(b: usize, cur: []usize, entry_: []const usize, outs_: []const usize, ps: []const mir.BlockId) void {
            const n = cur.len;
            if (b == mir.entry_block) @memcpy(cur, entry_) else @memset(cur, ~@as(usize, 0));
            for (ps) |p| {
                for (cur, outs_[p * n ..][0..n]) |*c, o| c.* &= o;
            }
        }
    };
    // A work list of the blocks to visit. It starts with all blocks by id. A block whose `out` changes puts its
    // successors back.
    const queue = try take(mir.BlockId, alloc, &l.queue, nb);
    const queued = try take(bool, alloc, &l.queued, nb);
    for (queue, 0..) |*q, b| q.* = @intCast(b);
    @memset(queued, true);
    var head: usize = 0;
    var len: usize = nb;
    while (len > 0) {
        const b = queue[head];
        head = if (head + 1 == nb) 0 else head + 1;
        len -= 1;
        queued[b] = false;
        In.of(b, cur_w, entry, outs, preds[pred_start[b]..pred_start[b + 1]]);
        var out_changed = false;
        for (cur_w, outs[b * wp ..][0..wp], gen[b * wp ..][0..wp], kill[b * wp ..][0..wp]) |c, *out, g, k| {
            const v = (c & ~k) | g;
            if (v != out.*) {
                out.* = v;
                out_changed = true;
            }
        }
        if (!out_changed) continue;
        for (body.succs(b)) |succ| {
            if (queued[succ]) continue;
            queued[succ] = true;
            queue[(head + len) % nb] = succ;
            len += 1;
        }
    }
    var cur: std.DynamicBitSetUnmanaged = .{ .bit_length = nt, .masks = cur_w.ptr };

    // `p.*.rest` → `x.rest`, where `p.*` has the type of `x` and the storage of `x` is live. The sites are in body
    // order, so the sites of a block are walked together with its storage markers.
    var rewrote = false;
    var i: usize = 0;
    const sites = l.sites.items;
    while (i < sites.len) {
        const b = sites[i].block;
        In.of(b, cur_w, entry, outs, preds[pred_start[b]..pred_start[b + 1]]);
        const marks = blocks[b].marks.items;
        var mi: usize = 0;
        while (i < sites.len and sites[i].block == b) : (i += 1) {
            const site = sites[i];
            // The markers before the statement, or all of them before the terminator.
            while (mi < marks.len and marks[mi].at <= site.stmt) : (mi += 1) {
                const t = target[marks[mi].local];
                if (t != none) cur.setValue(t, marks[mi].live);
            }
            const p = site.place;
            if (forward(body, addr, target, &cur, p.place)) {
                rewrote = true;
                reads[p.ptr] -= 1;
            }
        }
    }
    if (!rewrote) return;

    // A local that holds an address and that nothing reads any more needs no writes: they become `undef`, which makes
    // no code. Removing a write can leave its source unread, so this goes on until nothing changes.
    changed = true;
    while (changed) {
        changed = false;
        for (l.defs.items) |stmt| {
            const a = &stmt.kind.assign;
            if (a.rvalue == .undef) continue;
            const p = a.place.local;
            if (addr[p] == none or addr[p] == conflict or reads[p] != 0) continue;
            switch (a.rvalue) {
                .use => |op| unread(op, reads),
                .cast => |c| unread(c.operand, reads),
                else => {},
            }
            a.rvalue = .{ .undef = body.locals.items[p].type };
            changed = true;
        }
    }
}

/// The value of `stmt` in a `Site` whose place is in a terminator.
const term_site = std.math.maxInt(u32);

/// A place `p.*...` that may become `x...`.
const Site = struct {
    block: u32,
    /// The statement, or `term_site`.
    stmt: u32,
    place: struct { place: *mir.Place, ptr: LocalId },
};

/// Takes the places of the statements and terminators of the first pass of `forwardAddrs`.
const Visitor = struct {
    alloc: std.mem.Allocator,
    l: *Lists,
    addr: []LocalId,
    reads: []u32,
    block: u32 = 0,
    /// The statement, or `term_site`.
    stmt: u32 = 0,

    fn use(self: *Visitor, place: *mir.Place, kind: UseKind) !void {
        const p = place.*;
        const reads = self.reads;
        for (p.proj) |proj| {
            if (proj == .index) reads[proj.index] += 1;
        }
        switch (kind) {
            .borrow => {
                reads[p.local] += 1;
                if (!hasDeref(p)) _ = set(self.addr, p.local, conflict);
            },
            .write => {
                if (hasDeref(p)) {
                    reads[p.local] += 1;
                } else if (p.proj.len != 0) {
                    _ = set(self.addr, p.local, conflict);
                } else if (self.stmt == term_site) {
                    // A call's destination. `forwardAddrs` takes the one of an assignment or an intrinsic itself.
                    _ = set(self.addr, p.local, conflict);
                }
            },
            .read => reads[p.local] += 1,
        }
        if (p.proj.len != 0 and p.proj[0] == .deref) {
            try self.l.sites.append(self.alloc, .{ .block = self.block, .stmt = self.stmt, .place = .{ .place = place, .ptr = p.local } });
        }
    }
};

fn copySrc(rv: mir.Rvalue) mir.Operand {
    return switch (rv) {
        .use => |op| op,
        .cast => |c| c.operand,
        else => unreachable,
    };
}

fn setBit(words: []usize, i: usize) void {
    words[i / @bitSizeOf(usize)] |= @as(usize, 1) << @intCast(i % @bitSizeOf(usize));
}

fn unsetBit(words: []usize, i: usize) void {
    words[i / @bitSizeOf(usize)] &= ~(@as(usize, 1) << @intCast(i % @bitSizeOf(usize)));
}

/// Merges `v` into what `x` holds. Returns whether it changed.
fn set(addr: []LocalId, x: LocalId, v: LocalId) bool {
    const old = addr[x];
    const new = if (old == none) v else if (old == v) old else conflict;
    addr[x] = new;
    return new != old;
}

/// Records a write of `p` whose value is not an address. Returns whether that changed what the local holds.
fn writeOther(addr: []LocalId, p: mir.Place) bool {
    if (hasDeref(p)) return false;
    return set(addr, p.local, conflict);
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

fn copyOf(op: mir.Operand) ?LocalId {
    return switch (op) {
        .copy, .move => |p| if (p.proj.len == 0) p.local else null,
        .constant => null,
    };
}

pub fn hasDeref(p: mir.Place) bool {
    for (p.proj) |proj| {
        if (proj == .deref) return true;
    }
    return false;
}

fn take(comptime T: type, alloc: std.mem.Allocator, list: *std.ArrayList(T), n: usize) ![]T {
    list.items.len = 0;
    try list.ensureTotalCapacity(alloc, n);
    list.items.len = n;
    return list.items;
}

const UseKind = enum { read, write, borrow };

/// Calls `v.use(place, kind)` for each place of a statement. The destination of an assignment comes before its
/// operands, and the destination of an intrinsic after them. The place is passed by pointer so that a pass can change
/// it. That is allowed because the operand lists of a body are in its arena.
pub fn stmtPlaces(s: *mir.Stmt, v: anytype) !void {
    switch (s.kind) {
        .assign => |*a| {
            try v.use(&a.place, .write);
            switch (a.rvalue) {
                .use => |*o| try opPlace(o, v),
                .binop => |*b| {
                    try opPlace(&b.left, v);
                    try opPlace(&b.right, v);
                },
                .offset => |*o| {
                    try opPlace(&o.base, v);
                    try opPlace(&o.index, v);
                },
                .compare => |*c| {
                    try opPlace(&c.left, v);
                    try opPlace(&c.right, v);
                },
                .unop => |*u| try opPlace(&u.operand, v),
                .cast => |*c| try opPlace(&c.operand, v),
                .borrow => |*b| try v.use(&b.place, .borrow),
                .aggregate => |*ag| for (ag.operands) |*o| try opPlace(o, v),
                .closure => |*cl| for (cl.captures) |*o| try opPlace(o, v),
                .func_union => |*f| try opPlace(&f.operand, v),
                .lift => |*lf| try opPlace(&lf.operand, v),
                .trait_obj => |*t| try opPlace(&t.operand, v),
                .unwrap_addr => |*u| try opPlace(&u.operand, v),
                .string, .func_ptr, .global_addr, .undef => {},
            }
        },
        .retain => |*p| try v.use(p, .read),
        .intrinsic => |*x| {
            for (x.args) |*o| try opPlace(o, v);
            if (x.dest) |*d| try v.use(d, .write);
        },
        .nop, .breakpoint => {},
    }
}

/// Like `stmtPlaces` for a terminator: a call's callee operand, its arguments, then its destination.
pub fn termPlaces(t: *mir.Terminator, v: anytype) !void {
    switch (t.kind) {
        .goto, .return_, .return_gen, .yield_end, .cancel_return, .unreachable_, .panic => {},
        .switch_ => |*s| try opPlace(&s.discr, v),
        .drop => |*d| try v.use(&d.place, .read),
        .suspend_ => |*s| if (s.value) |*o| try opPlace(o, v),
        .call => |*c| {
            switch (c.callee) {
                .func => {},
                .ptr, .func_union, .extern_ptr, .gen_next, .gen_end, .fiber_resume => |*o| try opPlace(o, v),
                .trait => |*tr| try opPlace(&tr.recv, v),
            }
            for (c.args) |*o| try opPlace(o, v);
            if (c.dest) |*d| try v.use(d, .write);
        },
    }
}

pub fn opPlace(o: *const mir.Operand, v: anytype) !void {
    switch (o.*) {
        .copy, .move => |*p| try v.use(@constCast(p), .read),
        .constant => {},
    }
}
