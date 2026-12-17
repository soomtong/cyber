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
    }
};

/// See the file comment.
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

    // One pass over the body. What each local holds: `none` while no write is seen, then the local whose address
    // every write gives, or `conflict`. The copies of a whole local are kept and visited again until nothing
    // changes: a copy of a local that is still `none` gives nothing yet. Also the reads of each local, the writes
    // that may become dead, and the places `p.*...` that may be forwarded, with where they are.
    var any = false;
    l.copies.items.len = 0;
    l.defs.items.len = 0;
    l.sites.items.len = 0;
    var visitor: Visitor = .{ .alloc = alloc, .l = l, .addr = addr, .reads = reads };
    for (blocks, 0..) |*block, b| {
        visitor.block = @intCast(b);
        for (block.stmts.items, 0..) |*stmt, si| {
            switch (stmt.kind) {
                .storage_live, .storage_dead, .nop, .breakpoint => continue,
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
    if (nt == 0) return;
    // The sets are words, `wp` for each: `outs`, `gen` and `kill` of each block, then `cur` and `entry`. The bits
    // past `nt` are not read, and set in `entry` like in the rest so that they never change an `out`.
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
        for (block.stmts.items) |*stmt| {
            switch (stmt.kind) {
                .storage_live => |x| if (target[x] != none) {
                    setBit(g, target[x]);
                    unsetBit(k, target[x]);
                },
                .storage_dead => |x| if (target[x] != none) {
                    setBit(k, target[x]);
                    unsetBit(g, target[x]);
                },
                else => {},
            }
        }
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
    // A work list of the blocks to visit again, first all of them by id. A block whose `out` changes puts its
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
        var it = blocks[b].term.?.successors();
        while (it.next()) |succ| {
            if (queued[succ]) continue;
            queued[succ] = true;
            queue[(head + len) % nb] = succ;
            len += 1;
        }
    }
    var cur: std.DynamicBitSetUnmanaged = .{ .bit_length = nt, .masks = cur_w.ptr };

    // `p.*.rest` → `x.rest`, where `p.*` has the type of `x` and the storage of `x` is live. The sites are in body
    // order: each block's are walked with its storage.
    var rewrote = false;
    var i: usize = 0;
    const sites = l.sites.items;
    while (i < sites.len) {
        const b = sites[i].block;
        In.of(b, cur_w, entry, outs, preds[pred_start[b]..pred_start[b + 1]]);
        const stmts = blocks[b].stmts.items;
        var si: usize = 0;
        while (i < sites.len and sites[i].block == b) : (i += 1) {
            const site = sites[i];
            const end = @min(site.stmt, stmts.len);
            while (si < end) : (si += 1) {
                switch (stmts[si].kind) {
                    .storage_live => |x| if (target[x] != none) cur.set(target[x]),
                    .storage_dead => |x| if (target[x] != none) cur.unset(target[x]),
                    else => {},
                }
            }
            const p = site.place;
            if (forward(body, addr, target, &cur, p.place)) {
                rewrote = true;
                reads[p.ptr] -= 1;
            }
        }
    }
    if (!rewrote) return;

    // The writes of a local that holds an address and that nothing reads any more do nothing (`undef` makes no
    // code). Removing one can leave its source unread, so this goes on until nothing changes.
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

/// The statement index of a terminator's places in `Site`.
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
                    // A call's destination. An assignment's is taken by `forwardAddrs`, an intrinsic's here.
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

/// A write of `p` that is not an address.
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

fn hasDeref(p: mir.Place) bool {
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

/// Calls `v.use(place, kind)` for each place of a statement, by pointer so a pass can change it (the operand lists
/// of a body are in its arena, which it can change): the destination first, then the operands in order.
fn stmtPlaces(s: *mir.Stmt, v: anytype) !void {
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
        .storage_live, .storage_dead, .nop, .breakpoint => {},
    }
}

/// Like `stmtPlaces` for a terminator: a call's callee operand, its arguments, then its destination.
fn termPlaces(t: *mir.Terminator, v: anytype) !void {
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

fn opPlace(o: *const mir.Operand, v: anytype) !void {
    switch (o.*) {
        .copy, .move => |*p| try v.use(@constCast(p), .read),
        .constant => {},
    }
}
