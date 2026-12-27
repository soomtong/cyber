//! `elideStrCopies`: removes a `copy_str` and the `dtor_str`s that end its copy when the copy only stands in for the
//! string it was made from (step 2 of stage 2 of `docs/specs/2026-12-25-perf-next-plan.md`).
//!
//! `y = copy_str(&x)` retains the buffer of `x`, and each path from it later ends `y` with `dtor_str(&y)`. When `x`
//! keeps the same value until then, `y` can read `x` instead: the copy and its ends are removed and every place of `y`
//! becomes a place of `x`. The common case is an inlined `str` parameter (`key` of `Map.contains`), whose argument is a
//! copy of a local of the caller.
//!
//! The pair is removed when all of these hold:
//! - `y` is a whole local that the copy alone writes and that no operand reads whole, or the start of a chain
//!   `z = copy y` of such locals that only hands the copy on (`ownerOf`). Only fields and addresses of the last one are
//!   read.
//! - Every address of `x` and of `y` is a shared or raw borrow of the whole local into a local that holds nothing else
//!   and whose own address is not taken, and that only goes to `copy_str`, `dtor_str`, `cmp_str`, `str_len`,
//!   `str_byte` or `str_order`, or that a call takes as a shared borrow argument. Then nothing but the body's own
//!   statements can change `x`, and a callee only reads it.
//! - The body ends `x` with a `dtor_str` somewhere, so `x` owns a reference and is not a bit copy of another string.
//! - No path from the copy leaves the body, suspends or comes back to the copy before the end. A `panic` or an
//!   `unreachable` ends a path, since nothing runs after it.
//!
//! and one of these:
//! - Read: on every path to a `dtor_str` of the owner, no statement writes `x`, reads it whole, ends it, or marks its
//!   storage. Then the owner reads `x`.
//! - Move: no operand reads `x` whole, no place under it is used and no call takes its address, and on every path no
//!   statement uses `x` until its `dtor_str`. No path from the start, or from after such a `dtor_str`, reaches one
//!   without the copy. Then `y = move x`.
//! - Load: the copy reads a string behind a pointer, and on every path to a `dtor_str` of the owner nothing writes
//!   through a pointer, ends another string, calls or drops. Then `y` is a bit copy of that string.

const std = @import("std");
const cy = @import("cyber.zig");
const mir = cy.mir;
const mir_opt = @import("mir_opt.zig");
const LocalId = mir.LocalId;
const BlockId = mir.BlockId;

const none = std.math.maxInt(u32);
/// The local is written with something other than the address of one whole local.
const conflict = none - 1;

/// The most rounds of `elideStrCopies`. A round removes the pairs that share no local, and a copy of a copy needs the
/// next round, so a chain of inlined parameters takes one round for each link. A round only follows one that put off a
/// copy because a pair of it shared a local, or that removed a pair while a `load` walk failed: the walk stops at every
/// `dtor_str`, and the one in its way may be gone now.
const max_rounds = 8;

/// The working lists, kept from one body to the next (`mir_bc.Cache`).
pub const Lists = struct {
    /// For each local: the local whose whole address it holds, `none` or `conflict`.
    addr: std.ArrayList(LocalId) = .empty,
    /// For each local that holds an address: whether that address is a raw one (`Ptr[T]`), which a call is not given.
    raw: std.ArrayList(bool) = .empty,
    info: std.ArrayList(Info) = .empty,
    /// The `dtor_str` statements by the local they end, sorted by that local.
    dtors: std.ArrayList(Dtor) = .empty,
    /// What a round renames: `y` to `x`, or `none`.
    rename: std.ArrayList(LocalId) = .empty,
    /// The locals of a pair removed in this round.
    touched: std.ArrayList(bool) = .empty,
    /// The blocks that a walk of `onlyReads` entered at their start.
    entered: std.ArrayList(bool) = .empty,
    stack: std.ArrayList(BlockId) = .empty,
    /// The ends of `x` that a walk of `move_x` got to.
    found: std.ArrayList(Site) = .empty,
    /// For each local: the whole local that `z = copy o` or `z = move o` writes it with, `none` or `conflict`.
    from: std.ArrayList(LocalId) = .empty,
    /// For each local: how many of its whole reads give it to a local that nothing else mentions (`moveFromAlias`).
    dead_reads: std.ArrayList(u32) = .empty,
    /// The locals that an alias was folded into in this round.
    target: std.ArrayList(bool) = .empty,
    /// For each local, the blocks that use it (`buildUseBlocks`): `use_blocks[use_start[x]..use_start[x + 1]]`.
    use_start: std.ArrayList(u32) = .empty,
    use_blocks: std.ArrayList(BlockId) = .empty,
    use_pairs: std.ArrayList(UsePair) = .empty,
    /// For each local: the last block that `buildUseBlocks` listed it for, then where its next block goes.
    use_stamp: std.ArrayList(u32) = .empty,

    pub fn deinit(self: *Lists, alloc: std.mem.Allocator) void {
        self.addr.deinit(alloc);
        self.raw.deinit(alloc);
        self.info.deinit(alloc);
        self.dtors.deinit(alloc);
        self.rename.deinit(alloc);
        self.touched.deinit(alloc);
        self.entered.deinit(alloc);
        self.stack.deinit(alloc);
        self.found.deinit(alloc);
        self.from.deinit(alloc);
        self.dead_reads.deinit(alloc);
        self.target.deinit(alloc);
        self.use_start.deinit(alloc);
        self.use_blocks.deinit(alloc);
        self.use_pairs.deinit(alloc);
        self.use_stamp.deinit(alloc);
    }
};

const UsePair = struct {
    local: LocalId,
    block: BlockId,
};

const Info = struct {
    /// The statements that write the local or a place under it.
    writes: u32 = 0,
    /// The operands that read the whole local, and the `retain`s and `drop`s of it.
    reads: u32 = 0,
    /// An address of the local goes somewhere other than the uses that the file comment lists.
    escaped: bool = false,
    /// The places of the local, its addresses included.
    mentions: u32 = 0,
    /// A place under the local (`x.ptr`) is read or written. A pointer into its buffer can then outlive a move of it.
    projected: bool = false,
    /// An address of the local goes to a call, which may return a borrow of it (`scope`).
    called: bool = false,
    /// The whole local that `z = copy x` or `z = move x` hands the local to, when that is its only whole read; `none`
    /// or `conflict`.
    to: LocalId = none,
};

const Dtor = struct {
    local: LocalId,
    stmt: *mir.Stmt,

    fn less(_: void, a: Dtor, b: Dtor) bool {
        return a.local < b.local;
    }
};

/// Removes the `copy_str` · `dtor_str` pairs of the file comment. Needs the successors of the body (`Body.buildSuccs`).
pub fn elideStrCopies(alloc: std.mem.Allocator, body: *mir.Body, l: *Lists) !void {
    if (!body.local_addrs or !hasStrCopy(body)) return;
    var round: u32 = 0;
    while (round < max_rounds) : (round += 1) {
        if (!try elideRound(alloc, body, l)) return;
    }
}

/// Whether the body has a `copy_str`, or a bit copy of a managed local into another (`z = copy o`, the parameter of an
/// inlined function that the caller lends), which the alias fold of `elideRound` takes. Most bodies have neither, and
/// a round costs a pass over the body.
fn hasStrCopy(body: *const mir.Body) bool {
    for (body.blocks.items) |*block| {
        if (block.dead) continue;
        for (block.stmts.items) |s| {
            if (s.kind == .intrinsic and s.kind.intrinsic.kind == .copy_str) return true;
            if (s.kind != .assign) continue;
            const a = s.kind.assign;
            if (a.place.proj.len != 0 or a.rvalue != .use or a.rvalue.use != .copy) continue;
            const src = a.rvalue.use.copy;
            if (src.proj.len == 0 and body.locals.items[a.place.local].type.isManaged()) return true;
        }
    }
    return false;
}

fn take(comptime T: type, alloc: std.mem.Allocator, list: *std.ArrayList(T), n: usize, init: T) ![]T {
    try list.resize(alloc, n);
    @memset(list.items, init);
    return list.items;
}

const Ctx = enum {
    /// An argument of a `str` intrinsic that only reads the string.
    reads,
    /// The argument of a `dtor_str`.
    dtor,
    /// An argument of a call.
    call_arg,
    other,
};

const Scan = struct {
    alloc: std.mem.Allocator,
    l: *Lists,
    addr: []LocalId,
    raw: []bool,
    info: []Info,
    /// For each local that holds an address: whether a use of it is not one that the file comment lists.
    bad: []bool,

    fn operand(self: *Scan, o: mir.Operand, ctx: Ctx) void {
        const p = switch (o) {
            .copy, .move => |p| p,
            .constant => return,
        };
        if (p.proj.len != 0) {
            self.under(p);
            return;
        }
        self.info[p.local].reads += 1;
        const a = p.local;
        if (self.addr[a] >= conflict) return;
        switch (ctx) {
            .reads, .dtor => {},
            .call_arg => if (self.raw[a]) {
                self.bad[a] = true;
            } else {
                self.info[self.addr[a]].called = true;
            },
            .other => self.bad[a] = true,
        }
    }

    /// A place under a local: a field of it is only read, but a place behind an address that a local holds is reached
    /// some other way than the uses that the file comment lists.
    fn under(self: *Scan, p: mir.Place) void {
        if (self.addr[p.local] < conflict) self.bad[p.local] = true;
        for (p.proj) |proj| {
            if (proj == .index and self.addr[proj.index] < conflict) self.bad[proj.index] = true;
        }
    }

    fn write(self: *Scan, p: mir.Place) void {
        self.info[p.local].writes += 1;
        if (p.proj.len != 0) self.under(p);
    }

    fn rvalue(self: *Scan, rv: mir.Rvalue) void {
        switch (rv) {
            .use => |o| self.operand(o, .other),
            .binop => |b| {
                self.operand(b.left, .other);
                self.operand(b.right, .other);
            },
            .offset => |o| {
                self.operand(o.base, .other);
                self.operand(o.index, .other);
            },
            .compare => |c| {
                self.operand(c.left, .other);
                self.operand(c.right, .other);
            },
            .unop => |u| self.operand(u.operand, .other),
            .cast => |c| self.operand(c.operand, .other),
            .borrow => |b| if (b.place.proj.len != 0) self.under(b.place),
            .aggregate => |ag| for (ag.operands) |o| self.operand(o, .other),
            .closure => |cl| for (cl.captures) |o| self.operand(o, .other),
            .func_union => |f| self.operand(f.operand, .other),
            .lift => |lf| self.operand(lf.operand, .other),
            .trait_obj => |t| self.operand(t.operand, .other),
            .unwrap_addr => |u| self.operand(u.operand, .other),
            .string, .func_ptr, .global_addr, .undef => {},
        }
    }

    fn stmt(self: *Scan, s: *mir.Stmt) !void {
        try mir_opt.stmtPlaces(s, self);
        switch (s.kind) {
            .assign => |a| {
                self.write(a.place);
                self.rvalue(a.rvalue);
                if (a.place.proj.len == 0 and a.rvalue == .use) switch (a.rvalue.use) {
                    .copy, .move => |p| if (p.proj.len == 0) {
                        const info = &self.info[p.local];
                        info.to = if (info.to == none) a.place.local else conflict;
                        const from = &self.l.from.items[a.place.local];
                        from.* = if (from.* == none) p.local else conflict;
                    },
                    .constant => {},
                };
            },
            .retain => |p| {
                if (p.proj.len == 0) self.info[p.local].reads += 1 else self.under(p);
            },
            .intrinsic => |x| {
                const ctx: Ctx = switch (x.kind) {
                    .copy_str, .cmp_str, .str_len, .str_byte, .str_order => .reads,
                    .dtor_str => .dtor,
                    else => .other,
                };
                for (x.args) |o| self.operand(o, ctx);
                if (x.kind == .dtor_str) {
                    if (addrOperand(x.args[0], self.addr)) |target| {
                        try self.l.dtors.append(self.alloc, .{ .local = target, .stmt = s });
                    }
                }
                if (x.dest) |d| self.write(d);
            },
            .nop, .breakpoint => {},
        }
    }

    /// Counts the places of each local (`Info.mentions`), for `mir_opt.stmtPlaces`.
    pub fn use(self: *Scan, p: *mir.Place, _: anytype) !void {
        self.info[p.local].mentions += 1;
        if (p.proj.len != 0) self.info[p.local].projected = true;
        for (p.proj) |proj| {
            if (proj == .index) self.info[proj.index].mentions += 1;
        }
    }

    fn term(self: *Scan, t: *mir.Terminator) !void {
        try mir_opt.termPlaces(t, self);
        switch (t.kind) {
            .goto, .return_, .return_gen, .yield_end, .cancel_return, .unreachable_, .panic => {},
            .switch_ => |s| self.operand(s.discr, .other),
            .drop => |d| {
                if (d.place.proj.len == 0) self.info[d.place.local].reads += 1 else self.under(d.place);
            },
            .suspend_ => |s| if (s.value) |o| self.operand(o, .other),
            .call => |c| {
                switch (c.callee) {
                    .func => {},
                    .ptr, .func_union, .extern_ptr, .gen_next, .gen_end, .fiber_resume => |o| self.operand(o, .other),
                    .trait => |tr| self.operand(tr.recv, .other),
                }
                for (c.args) |o| self.operand(o, .call_arg);
                if (c.dest) |d| self.write(d);
            },
        }
    }
};

/// Local `d` is written with something other than an address of a whole local. An address it held before is no longer
/// followed, so that local escapes.
fn holdsOther(addr: []LocalId, info: []Info, d: LocalId) void {
    if (addr[d] < conflict) info[addr[d]].escaped = true;
    addr[d] = conflict;
}

/// The local whose whole address the operand holds.
fn addrOperand(o: mir.Operand, addr: []const LocalId) ?LocalId {
    const p = switch (o) {
        .copy, .move => |p| p,
        .constant => return null,
    };
    if (p.proj.len != 0 or addr[p.local] >= conflict) return null;
    return addr[p.local];
}

/// One round: finds what each local holds and how it is used, then removes the pairs that share no local. Returns
/// whether it removed one and put off a copy that the next round can take (see `max_rounds`).
fn elideRound(alloc: std.mem.Allocator, body: *mir.Body, l: *Lists) !bool {
    const nl = body.locals.items.len;
    const first = body.firstFree();
    const blocks = body.blocks.items;
    const addr = try take(LocalId, alloc, &l.addr, nl, none);
    for (0..first) |x| addr[x] = conflict;
    const raw = try take(bool, alloc, &l.raw, nl, false);
    const info = try take(Info, alloc, &l.info, nl, .{});

    // What each local holds. An exclusive borrow, a borrow of a place under a local, or an address that goes where it
    // is not followed (a field, a parameter, a local that is also written with something else) lets the local change
    // or be read some other way.
    for (blocks) |*block| {
        if (block.dead) continue;
        for (block.stmts.items) |*s| {
            switch (s.kind) {
                .assign => |a| {
                    const d = a.place.local;
                    if (a.rvalue == .borrow) {
                        const bw = a.rvalue.borrow;
                        if (bw.kind == .exclusive or bw.place.proj.len != 0) {
                            info[bw.place.local].escaped = true;
                        } else if (a.place.proj.len == 0 and (addr[d] == none or addr[d] == bw.place.local)) {
                            addr[d] = bw.place.local;
                            raw[d] = raw[d] or bw.kind == .raw;
                            continue;
                        } else {
                            info[bw.place.local].escaped = true;
                        }
                    }
                    if (a.place.proj.len == 0) holdsOther(addr, info, d);
                },
                .intrinsic => |x| if (x.dest) |d| {
                    if (d.proj.len == 0) holdsOther(addr, info, d.local);
                },
                else => {},
            }
        }
        if (block.term) |t| switch (t.kind) {
            .call => |c| if (c.dest) |d| {
                if (d.proj.len == 0) holdsOther(addr, info, d.local);
            },
            else => {},
        };
    }

    // How each local is used.
    l.dtors.items.len = 0;
    _ = try take(LocalId, alloc, &l.from, nl, none);
    const bad = try take(bool, alloc, &l.touched, nl, false);
    var scan: Scan = .{ .alloc = alloc, .l = l, .addr = addr, .raw = raw, .info = info, .bad = bad };
    for (blocks) |*block| {
        if (block.dead) continue;
        for (block.stmts.items) |*s| try scan.stmt(s);
        if (block.term) |*t| try scan.term(t);
    }
    for (addr, bad) |target, b| {
        if (target < conflict and b) info[target].escaped = true;
    }
    // A local that holds an address and whose own address is taken (`pp = &p` after `p = &x`), or that escapes, lets
    // `x` be reached as `pp.*.*`, which the uses above do not follow.
    for (addr) |target| {
        if (target < conflict and addr[target] < conflict) info[addr[target]].escaped = true;
    }
    for (addr, 0..) |target, a| {
        if (target < conflict and info[a].escaped) info[target].escaped = true;
    }
    std.sort.pdq(Dtor, l.dtors.items, {}, Dtor.less);
    const from = l.from.items;
    const dead_reads = try take(u32, alloc, &l.dead_reads, nl, 0);
    for (from, 0..) |o, z| {
        if (o < conflict and info[z].writes == 1 and info[z].mentions == 1) dead_reads[o] += 1;
    }

    // The pairs. `touched` is reused from `bad`, which is not needed any more.
    const touched = bad;
    @memset(touched, false);
    const rename = try take(LocalId, alloc, &l.rename, nl, none);
    var any = false;
    var put_off = false;
    for (blocks, 0..) |*block, bi| {
        if (block.dead) continue;
        for (block.stmts.items, 0..) |*s, si| {
            if (s.kind != .intrinsic) continue;
            const x_ = s.kind.intrinsic;
            if (x_.kind != .copy_str) continue;
            const dest = x_.dest orelse continue;
            if (dest.proj.len != 0) continue;
            const y = dest.local;
            if (touched[y]) {
                put_off = true;
                continue;
            }
            const at: Site = .{ .b = @intCast(bi), .si = @intCast(si) };
            // The local that ends the copy: `y`, or the end of a chain `z = copy y` that only hands it on.
            const owner = ownerOf(body, info, l.dtors.items, touched, y, first, &put_off);
            if (addrOperand(x_.args[0], addr)) |x| {
                if (touched[x]) {
                    put_off = true;
                    continue;
                }
                if (x == y or info[x].escaped) continue;
                // `x` owns its reference: the body ends it. A bit copy of another string that does not own one could
                // lose its buffer when the owner is ended.
                if (dtorsOf(l.dtors.items, x).len == 0) {
                    const r = from[x];
                    if (r < conflict and touched[r]) {
                        put_off = true;
                        continue;
                    }
                    if (!try moveFromAlias(alloc, body, l, info, dead_reads, at, x_.args[0], x, r, y, first)) continue;
                    s.kind = .{ .assign = .{ .place = dest, .rvalue = .{ .use = .{ .move = .of(x) } } } };
                    for (l.found.items) |f| body.blocks.items[f.b].stmts.items[f.si].kind = .{ .nop = "dtor_str elided" };
                    touched[r] = true;
                    touched[x] = true;
                    touched[y] = true;
                    any = true;
                    continue;
                }
                if (body.locals.items[y].type != body.locals.items[x].type) continue;
                if (owner != none and try walk(alloc, body, l, at, .read_x, x, owner)) {
                    // `y` reads `x`, and the chain after it holds bit copies of `x`.
                    s.kind = .{ .nop = "copy_str elided" };
                    for (dtorsOf(l.dtors.items, owner)) |d| d.stmt.kind = .{ .nop = "dtor_str elided" };
                    rename[y] = x;
                    markChain(info, touched, y, owner);
                } else if (info[x].reads == 0 and !info[x].projected and !info[x].called and
                    try walk(alloc, body, l, at, .move_x, x, y) and
                    !try reachesWithout(alloc, body, l, at))
                {
                    // `x` is not used again before it ends, so `y` takes its reference. Nothing else can point into
                    // its buffer after `y` ends the reference: `x` has no bit copy (`z = copy x`, as a chain of
                    // `read_x` makes), no field read (`x.ptr` of a view) and no address given to a call (which could
                    // return a `scope` borrow of it).
                    s.kind = .{ .assign = .{ .place = dest, .rvalue = .{ .use = .{ .move = .of(x) } } } };
                    for (l.found.items) |f| body.blocks.items[f.b].stmts.items[f.si].kind = .{ .nop = "dtor_str elided" };
                } else continue;
                touched[x] = true;
            } else {
                // A string behind a pointer, which nothing writes or ends while `y` lives: `y` is a bit copy of it.
                const p = switch (x_.args[0]) {
                    .copy, .move => |p| p,
                    .constant => continue,
                };
                if (p.proj.len != 0) continue;
                const src = try body.place(p.local, &.{.deref});
                if (body.placeType(src) != body.locals.items[y].type) continue;
                if (owner == none) continue;
                if (!try walk(alloc, body, l, at, .load, none, owner)) {
                    put_off = true;
                    continue;
                }
                s.kind = .{ .assign = .{ .place = dest, .rvalue = .{ .use = .{ .copy = src } } } };
                for (dtorsOf(l.dtors.items, owner)) |d| d.stmt.kind = .{ .nop = "dtor_str elided" };
                markChain(info, touched, y, owner);
            }
            touched[y] = true;
            any = true;
        }
    }
    // Bit copies that only stand in for their source (`z = copy o`): the parameters of an inlined function that the
    // caller lends (`EQ(self._keys[slot], key)`). `z` reads `o` instead.
    // Several aliases can read the same `o`, but one that is folded is not itself read by another.
    const target = try take(bool, alloc, &l.target, nl, false);
    var use_built = false;
    for (from, 0..) |o, z_| {
        const z: LocalId = @intCast(z_);
        if (o >= conflict or target[z] or rename[o] != none) continue;
        if (!aliasOf(body, info, l.dtors.items, o, z, first) or info[o].escaped) continue;
        // A call that takes the address of `z` can return a pointer into it (`@index_addr`, a `scope` return), which
        // would reach `o` after the fold.
        if (info[z].called) continue;
        // A pair of this round changed `z` or `o`: the next round sees the body as it is now.
        if (touched[z] or touched[o]) {
            put_off = true;
            continue;
        }
        if (!use_built) {
            try buildUseBlocks(alloc, body, addr, l);
            use_built = true;
        }
        const zb = l.use_blocks.items[l.use_start.items[z]..l.use_start.items[z + 1]];
        const w = foldableAlias(body, addr, zb, z, o) orelse continue;
        // Only a `nop` here: the use lists of `buildUseBlocks` have to stay a superset of the uses.
        w.kind = .{ .nop = "alias folded" };
        // A borrow of `z` becomes one of `o`, which `mir_prop` does not list as addressed. It is safe since every use of
        // `z` comes after the write of `o` that it copied.
        rename[z] = o;
        touched[z] = true;
        target[o] = true;
        any = true;
    }
    if (!any) return false;

    var renamer: Renamer = .{ .rename = rename };
    for (blocks) |*block| {
        if (block.dead) continue;
        for (block.stmts.items) |*s| try mir_opt.stmtPlaces(s, &renamer);
        if (block.term) |*t| try mir_opt.termPlaces(t, &renamer);
    }
    return put_off;
}

fn dtorsOf(dtors: []const Dtor, local: LocalId) []const Dtor {
    var lo: usize = 0;
    var hi: usize = dtors.len;
    while (lo < hi) {
        const mid = lo + (hi - lo) / 2;
        if (dtors[mid].local < local) lo = mid + 1 else hi = mid;
    }
    var end = lo;
    while (end < dtors.len and dtors[end].local == local) end += 1;
    return dtors[lo..end];
}

const Renamer = struct {
    rename: []const LocalId,

    pub fn use(self: *Renamer, p: *mir.Place, _: anytype) !void {
        const to = self.rename[p.local];
        if (to != none) p.local = to;
    }
};

/// Whether `y` is a local of the body that one statement writes.
fn ownLocal(body: *const mir.Body, info: []const Info, y: LocalId, first: LocalId) bool {
    if (y < first) return false;
    const ly = body.locals.items[y];
    if (ly.kind != .user and ly.kind != .temp) return false;
    // The result of a main block is read after it (`mir_prop.isMainResult`).
    if (body.kind == .main and std.mem.eql(u8, ly.name, "_main_res")) return false;
    return info[y].writes == 1;
}

/// The local that holds the copy written to `y` until it is ended, or `none`: `y` itself when no operand reads it
/// whole, or the end of a chain `z = copy y` where each link is only written and handed on. The holder is only read
/// (its address goes to reads), so a bit copy that owns nothing can stand in for it. A holder can also give its bits to
/// one alias that it outlives (`aliasOf`).
fn ownerOf(body: *const mir.Body, info: []const Info, dtors: []const Dtor, touched: []const bool, y: LocalId,
    first: LocalId, put_off: *bool) LocalId {
    var o = y;
    var steps: u32 = 0;
    while (steps < 4) : (steps += 1) {
        if (touched[o]) {
            put_off.* = true;
            return none;
        }
        if (!ownLocal(body, info, o, first)) return none;
        const i = info[o];
        if (i.reads == 0) return if (i.escaped) none else o;
        if (i.reads == 1 and !i.escaped and aliasOf(body, info, dtors, o, i.to, first)) return o;
        // A link: written once, read once as a whole by `z = copy o`, and nothing else.
        if (i.reads != 1 or i.mentions != 2 or i.to >= conflict) return none;
        if (body.locals.items[i.to].type != body.locals.items[o].type) return none;
        o = i.to;
    }
    return none;
}

/// Whether `y = copy_str(&x)` can take the reference of `r` instead, where `x` is a bit alias of `r` (`aliasOf`): the
/// parameter of an inlined function that the caller lends, whose argument is a temporary that the caller ends after the
/// call (`res += self[i..found]` gives the slice to `append`, which stores a copy). Neither `r` nor `x` is used again
/// before `r` ends, so `y = move x` and the ends of `r` that the walk finds go.
fn moveFromAlias(alloc: std.mem.Allocator, body: *mir.Body, l: *Lists, info: []const Info, dead_reads: []const u32,
    at: Site, arg: mir.Operand, x: LocalId, r: LocalId, y: LocalId, first: LocalId) !bool {
    if (r >= conflict or r == y) return false;
    if (!ownLocal(body, info, r, first) or !aliasOf(body, info, l.dtors.items, r, x, first)) return false;
    const ir_ = info[r];
    // Other whole reads of `r` only write locals that nothing reads (an inlined parameter whose uses were propagated
    // to `r`, `mir_prop.propagate`).
    if (ir_.reads != 1 + dead_reads[r] or ir_.projected or ir_.called or ir_.escaped) return false;
    if (info[x].projected or info[x].called) return false;
    if (dtorsOf(l.dtors.items, r).len == 0) return false;
    // `x` is written and borrowed once, and that address goes to this copy alone, so `x` is not read after it.
    if (info[x].mentions != 2) return false;
    const a = switch (arg) {
        .copy, .move => |p| p.local,
        .constant => return false,
    };
    if (info[a].mentions != 2) return false;
    if (!try walk(alloc, body, l, at, .move_x, r, y)) return false;
    return !try reachesWithout(alloc, body, l, at);
}

/// For each local, the blocks whose statements or terminator have a place that `placeUses` counts for it, in block
/// order. Built after the pairs of a round and before its folds: a fold only turns a statement into a `nop`, so the
/// lists stay a superset of the blocks that use a local.
fn buildUseBlocks(alloc: std.mem.Allocator, body: *mir.Body, addr: []const LocalId, l: *Lists) !void {
    const nl = addr.len;
    const stamp = try take(u32, alloc, &l.use_stamp, nl, none);
    l.use_pairs.items.len = 0;
    var c: UseCollect = .{ .alloc = alloc, .addr = addr, .stamp = stamp, .pairs = &l.use_pairs, .b = 0 };
    for (body.blocks.items, 0..) |*block, bi| {
        if (block.dead) continue;
        c.b = @intCast(bi);
        for (block.stmts.items) |*s| try mir_opt.stmtPlaces(s, &c);
        if (block.term) |*t| try mir_opt.termPlaces(t, &c);
    }
    // Sorted by local with a counting sort, so the blocks of each local stay in order.
    const start = try take(u32, alloc, &l.use_start, nl + 1, 0);
    for (l.use_pairs.items) |u| start[u.local + 1] += 1;
    for (1..nl + 1) |x| start[x] += start[x - 1];
    try l.use_blocks.resize(alloc, l.use_pairs.items.len);
    @memcpy(stamp, start[0..nl]);
    for (l.use_pairs.items) |u| {
        l.use_blocks.items[stamp[u.local]] = u.block;
        stamp[u.local] += 1;
    }
}

const UseCollect = struct {
    alloc: std.mem.Allocator,
    addr: []const LocalId,
    stamp: []u32,
    pairs: *std.ArrayList(UsePair),
    b: BlockId,

    fn add(self: *UseCollect, x: LocalId) !void {
        if (x >= conflict or self.stamp[x] == self.b) return;
        self.stamp[x] = self.b;
        try self.pairs.append(self.alloc, .{ .local = x, .block = self.b });
    }

    /// Lists every local that `placeUses` can find in the place.
    pub fn use(self: *UseCollect, p: *mir.Place, _: anytype) !void {
        try self.add(p.local);
        try self.add(self.addr[p.local]);
        for (p.proj) |proj| {
            if (proj != .index) continue;
            try self.add(proj.index);
            try self.add(self.addr[proj.index]);
        }
    }
};

/// The statement `z = copy o` when `z` can read `o` instead: `z` and every local that holds its address are used only in
/// the block of that statement and after it, and nothing writes or ends `o` there before the last use of `z`. `zb` are
/// the blocks that use `z` (`buildUseBlocks`); `z` is not used in the others.
fn foldableAlias(body: *mir.Body, addr: []const LocalId, zb: []const BlockId, z: LocalId, o: LocalId) ?*mir.Stmt {
    var write: ?*mir.Stmt = null;
    var write_b: usize = 0;
    for (zb) |bi| {
        const block = &body.blocks.items[bi];
        if (block.dead) continue;
        for (block.stmts.items) |*s| {
            if (s.kind != .assign) continue;
            const a = s.kind.assign;
            if (a.place.local != z or a.place.proj.len != 0 or a.rvalue != .use or !readsWhole(a.rvalue.use, o)) continue;
            write = s;
            write_b = bi;
        }
    }
    const w = write orelse return null;
    for (zb) |bi| {
        const block = &body.blocks.items[bi];
        if (block.dead) continue;
        var after = false;
        var changed = false;
        var wi: usize = 0;
        for (block.stmts.items, 0..) |*s, si| {
            if (s == w) {
                after = true;
                wi = si;
                continue;
            }
            // The storage of `o` ends here.
            if (after and storageEnds(block, o, wi, si)) changed = true;
            if (stmtUses(s.kind, addr, z)) {
                if (bi != write_b or !after or changed) return null;
                // `Renamer` does not rename an index of a place.
                if (indexUses(s.kind, z)) return null;
            }
            if (after and changesLocal(s.kind, addr, o)) changed = true;
        }
        if (after and storageEnds(block, o, wi, block.stmts.items.len)) changed = true;
        if (block.term) |*t| {
            var v: UseFinder = .{ .addr = addr, .x = z };
            mir_opt.termPlaces(t, &v) catch unreachable;
            if (v.found and (bi != write_b or changed)) return null;
            var iv: IndexFinder = .{ .x = z };
            mir_opt.termPlaces(t, &iv) catch unreachable;
            if (iv.found) return null;
        }
    }
    return w;
}

/// Whether a marker in `block` after the statement `from` and at or before `at` ends the storage of `o`.
fn storageEnds(block: *const mir.Block, o: LocalId, from: usize, at: usize) bool {
    for (block.marks.items) |m| {
        if (m.local == o and !m.live and m.at > from and m.at <= at) return true;
    }
    return false;
}

/// Whether the statement writes `o`, a place under it or behind an address of it, or ends it (`dtor_str`).
fn changesLocal(kind: mir.Stmt.Kind, addr: []const LocalId, o: LocalId) bool {
    var v: WriteFinder = .{ .addr = addr, .x = o };
    var s: mir.Stmt = .{ .kind = kind, .node = undefined };
    mir_opt.stmtPlaces(&s, &v) catch unreachable;
    if (v.found) return true;
    if (kind == .intrinsic and kind.intrinsic.kind == .dtor_str) {
        if (addrOperand(kind.intrinsic.args[0], addr)) |target| return target == o;
    }
    return false;
}

fn indexUses(kind: mir.Stmt.Kind, z: LocalId) bool {
    var v: IndexFinder = .{ .x = z };
    var s: mir.Stmt = .{ .kind = kind, .node = undefined };
    mir_opt.stmtPlaces(&s, &v) catch unreachable;
    return v.found;
}

const IndexFinder = struct {
    x: LocalId,
    found: bool = false,

    pub fn use(self: *IndexFinder, p: *mir.Place, _: anytype) !void {
        for (p.proj) |proj| {
            if (proj == .index and proj.index == self.x) self.found = true;
        }
    }
};

const WriteFinder = struct {
    addr: []const LocalId,
    x: LocalId,
    found: bool = false,

    pub fn use(self: *WriteFinder, p: *mir.Place, access: anytype) !void {
        if (access == .write and placeUses(p.*, self.addr, self.x)) self.found = true;
    }
};

/// Whether `z = copy o` only makes a bit copy `z` of `o` that is read while `o` holds its reference: the parameter of an
/// inlined function that the caller lends (`Type.lentByCaller`), whose argument is a temporary (`EQ(self._keys[slot],
/// key)`). `z` is written once, owns nothing (no `dtor_str` ends it) and is only read through fields and shared
/// borrows, so it cannot be read after `o` ends without a use after free in the source.
fn aliasOf(body: *const mir.Body, info: []const Info, dtors: []const Dtor, o: LocalId, z: LocalId, first: LocalId) bool {
    if (z >= conflict or z == o) return false;
    if (!ownLocal(body, info, z, first)) return false;
    const iz = info[z];
    if (iz.reads != 0 or iz.escaped) return false;
    if (body.locals.items[z].type != body.locals.items[o].type) return false;
    return dtorsOf(dtors, z).len == 0;
}

fn markChain(info: []const Info, touched: []bool, y: LocalId, owner: LocalId) void {
    var o = y;
    while (o != owner) : (o = info[o].to) touched[o] = true;
    touched[owner] = true;
}

const Site = struct {
    b: BlockId,
    si: u32,
};

const Mode = enum {
    /// Until `dtor_str(&y)`, nothing changes `x` (`y` reads `x` after).
    read_x,
    /// Until `dtor_str(&x)`, nothing uses `x`. The ends of `x` are collected in `Lists.found`.
    move_x,
    /// Until `dtor_str(&y)`, nothing writes memory or runs code.
    load,
};

/// Whether every path from the copy at `at` gets to its end (see `Mode`) without what the mode forbids, and without
/// leaving the body, suspending or coming back to the copy (see the file comment).
fn walk(alloc: std.mem.Allocator, body: *mir.Body, l: *Lists, at: Site, mode: Mode, x: LocalId, y: LocalId) !bool {
    const entered = try take(bool, alloc, &l.entered, body.blocks.items.len, false);
    l.stack.items.len = 0;
    l.found.items.len = 0;
    switch (try walkBlock(alloc, body, l, at.b, at.si + 1, at, mode, x, y)) {
        .ended => return true,
        .changed => return false,
        .goes_on => {},
    }
    try pushSuccs(alloc, body, l, at.b, entered);
    while (l.stack.pop()) |b| {
        switch (try walkBlock(alloc, body, l, b, 0, at, mode, x, y)) {
            .ended => {},
            .changed => return false,
            .goes_on => try pushSuccs(alloc, body, l, b, entered),
        }
    }
    return true;
}

/// Whether a path from the start of the body, or from after one of `Lists.found`, gets to one of them without the copy
/// at `at`. An end of `x` that such a path gets to cannot be removed: it ends a value that `y` did not take (a loop
/// can write `x` again after its end).
fn reachesWithout(alloc: std.mem.Allocator, body: *mir.Body, l: *Lists, at: Site) !bool {
    const entered = try take(bool, alloc, &l.entered, body.blocks.items.len, false);
    l.stack.items.len = 0;
    entered[mir.entry_block] = true;
    try l.stack.append(alloc, mir.entry_block);
    sources: for (l.found.items) |from| {
        const n = body.blocks.items[from.b].stmts.items.len;
        var i = from.si + 1;
        while (i < n) : (i += 1) {
            if (from.b == at.b and i == at.si) continue :sources;
            for (l.found.items) |f| {
                if (f.b == from.b and f.si == i) return true;
            }
        }
        try pushSuccs(alloc, body, l, from.b, entered);
    }
    blocks: while (l.stack.pop()) |b| {
        for (0..body.blocks.items[b].stmts.items.len) |i| {
            if (b == at.b and i == at.si) continue :blocks;
            for (l.found.items) |f| {
                if (f.b == b and f.si == i) return true;
            }
        }
        try pushSuccs(alloc, body, l, b, entered);
    }
    return false;
}

fn pushSuccs(alloc: std.mem.Allocator, body: *mir.Body, l: *Lists, b: BlockId, entered: []bool) !void {
    for (body.succs(b)) |next| {
        if (entered[next]) continue;
        entered[next] = true;
        try l.stack.append(alloc, next);
    }
}

const Walk = enum {
    /// The path gets to its end, or ends with nothing after it.
    ended,
    /// The path does what the mode forbids, leaves the body, suspends, or comes back to the copy.
    changed,
    /// The path goes on to the successors.
    goes_on,
};

/// Walks block `b` from statement `from`.
fn walkBlock(alloc: std.mem.Allocator, body: *const mir.Body, l: *Lists, b: BlockId, from: u32, at: Site, mode: Mode,
    x: LocalId, y: LocalId) !Walk {
    const addr = l.addr.items;
    const block = &body.blocks.items[b];
    const stmts = block.stmts.items;
    const end_local = if (mode == .move_x) x else y;
    var end: u32 = @intCast(stmts.len);
    var res: Walk = .goes_on;
    var i = from;
    while (i < stmts.len) : (i += 1) {
        if (b == at.b and i == at.si) return .changed;
        const s = &stmts[i];
        if (s.kind == .intrinsic and s.kind.intrinsic.kind == .dtor_str) {
            if (addrOperand(s.kind.intrinsic.args[0], addr)) |target| {
                if (target == end_local) {
                    if (mode == .move_x) try l.found.append(alloc, .{ .b = b, .si = i });
                    end = i;
                    res = .ended;
                    break;
                }
            }
        }
        const bad = switch (mode) {
            .read_x => stmtChanges(s.kind, addr, x),
            .move_x => stmtUses(s.kind, addr, x),
            .load => stmtWrites(s.kind),
        };
        if (bad) return .changed;
    }
    // A storage marker of `x` before the end.
    if (mode != .load) {
        for (block.marks.items) |m| {
            if (m.local == x and m.at >= from and m.at <= end) return .changed;
        }
    }
    if (res == .ended) return .ended;
    const t = block.term orelse return .changed;
    switch (t.kind) {
        .unreachable_, .panic => return .ended,
        .return_, .return_gen, .yield_end, .cancel_return, .suspend_ => return .changed,
        .goto => return .goes_on,
        .switch_ => |sw| return if (mode != .load and usesOperand(sw.discr, addr, x, mode)) .changed else .goes_on,
        .call => |c| {
            if (mode == .load) return .changed;
            switch (c.callee) {
                .func => {},
                .ptr, .func_union, .extern_ptr, .gen_next, .gen_end, .fiber_resume => |o| if (usesOperand(o, addr, x, mode)) return .changed,
                .trait => |tr| if (usesOperand(tr.recv, addr, x, mode)) return .changed,
            }
            for (c.args) |o| if (usesOperand(o, addr, x, mode)) return .changed;
            if (c.dest) |d| if (d.local == x) return .changed;
            return .goes_on;
        },
        .drop => |d| return if (mode == .load or d.place.local == x) .changed else .goes_on,
    }
}

/// Whether the operand is one that the mode forbids: a whole read of `x`, and for `move_x` any read of it or of an
/// address of it.
fn usesOperand(o: mir.Operand, addr: []const LocalId, x: LocalId, mode: Mode) bool {
    const p = switch (o) {
        .copy, .move => |p| p,
        .constant => return false,
    };
    if (mode == .move_x) return placeUses(p, addr, x);
    return p.local == x and p.proj.len == 0;
}

/// Whether a place reads `x`, a place under it, or a local that holds its address.
fn placeUses(p: mir.Place, addr: []const LocalId, x: LocalId) bool {
    if (p.local == x or addr[p.local] == x) return true;
    for (p.proj) |proj| {
        if (proj == .index and (proj.index == x or addr[proj.index] == x)) return true;
    }
    return false;
}

fn readsWhole(o: mir.Operand, x: LocalId) bool {
    return switch (o) {
        .copy, .move => |p| p.local == x and p.proj.len == 0,
        .constant => false,
    };
}

fn rvalueReadsWhole(rv: mir.Rvalue, x: LocalId) bool {
    return switch (rv) {
        .use => |o| readsWhole(o, x),
        .binop => |b| readsWhole(b.left, x) or readsWhole(b.right, x),
        .offset => |o| readsWhole(o.base, x) or readsWhole(o.index, x),
        .compare => |c| readsWhole(c.left, x) or readsWhole(c.right, x),
        .unop => |u| readsWhole(u.operand, x),
        .cast => |c| readsWhole(c.operand, x),
        .borrow => false,
        .aggregate => |ag| for (ag.operands) |o| {
            if (readsWhole(o, x)) break true;
        } else false,
        .closure => |cl| for (cl.captures) |o| {
            if (readsWhole(o, x)) break true;
        } else false,
        .func_union => |f| readsWhole(f.operand, x),
        .lift => |lf| readsWhole(lf.operand, x),
        .trait_obj => |t| readsWhole(t.operand, x),
        .unwrap_addr => |u| readsWhole(u.operand, x),
        .string, .func_ptr, .global_addr, .undef => false,
    };
}

/// Whether the statement writes `x` or a place under it, reads it whole, or ends it.
fn stmtChanges(kind: mir.Stmt.Kind, addr: []const LocalId, x: LocalId) bool {
    switch (kind) {
        .assign => |a| return a.place.local == x or rvalueReadsWhole(a.rvalue, x),
        .retain, .nop, .breakpoint => return false,
        .intrinsic => |i| {
            if (i.dest) |d| if (d.local == x) return true;
            for (i.args) |o| if (readsWhole(o, x)) return true;
            if (i.kind == .dtor_str) {
                if (addrOperand(i.args[0], addr)) |target| return target == x;
            }
            return false;
        },
    }
}

/// Whether the statement uses `x` in any way: a place of it or under it, its address, or a local that holds its
/// address.
fn stmtUses(kind: mir.Stmt.Kind, addr: []const LocalId, x: LocalId) bool {
    // Taking the address of `x` into a local is not a use: the uses of that local are (and the `dtor_str` that ends
    // the walk takes one).
    if (kind == .assign and kind.assign.place.proj.len == 0 and kind.assign.rvalue == .borrow) {
        const bw = kind.assign.rvalue.borrow;
        if (bw.place.local == x and bw.place.proj.len == 0) return false;
    }
    var v: UseFinder = .{ .addr = addr, .x = x };
    // `stmtPlaces` takes a statement to change. The renamer is the only visitor that changes it.
    var s: mir.Stmt = .{ .kind = kind, .node = undefined };
    mir_opt.stmtPlaces(&s, &v) catch unreachable;
    return v.found;
}

const UseFinder = struct {
    addr: []const LocalId,
    x: LocalId,
    found: bool = false,

    pub fn use(self: *UseFinder, p: *mir.Place, _: anytype) !void {
        if (placeUses(p.*, self.addr, self.x)) self.found = true;
    }
};

/// Whether the statement may write memory that a pointer reaches, or free it: a write through a pointer, or an
/// intrinsic other than the reads of strings and `copy_str`. Every `dtor_str` but the end of `y` counts, since the
/// string it ends can be the one behind the pointer (`s := r.name; r.name = t` ends the old name through a bit copy).
fn stmtWrites(kind: mir.Stmt.Kind) bool {
    switch (kind) {
        .assign => |a| return mir_opt.hasDeref(a.place),
        .retain, .nop, .breakpoint => return false,
        .intrinsic => |i| return switch (i.kind) {
            .copy_str, .cmp_str, .str_len, .str_byte, .str_order => if (i.dest) |d| mir_opt.hasDeref(d) else false,
            else => true,
        },
    }
}
