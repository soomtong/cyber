const std = @import("std");
const cy = @import("cyber.zig");
const ir = cy.ir;
const bt = cy.types.BuiltinTypes;
const sema_func = cy.sema_func;
const Argument = cy.sema_func.Argument;
const fmt = cy.fmt;
const v = fmt.v;
const ast = cy.ast;
const sema = cy.sema;
const sema_local = cy.sema_local;
const sema_expr = cy.sema_expr;
const sema_assign = cy.sema_assign;
const sema_access = cy.sema_access;
const sema_init = cy.sema_init;

/// An operand whose IR is built but that the enclosing expression has not consumed yet.
///
/// Analysis can add statements in the middle of an expression: a temporary for a method receiver, an `await`,
/// the branch of an `!` unwrap, the block of an `and`. Such a statement runs before the statement that holds
/// the expression. Without care it would run before the operands that were analyzed earlier, so
/// `say(1) + mk(2).get()` would call `mk(2)` first. `seqFlush` evaluates the pending operands into locals right
/// before such a statement is added, which keeps the order left to right.
pub const SeqEntry = struct {
    /// Where the consumer reads the operand's IR from. Rewritten to a read of the local.
    slot: **ir.Expr,
    orig: *ir.Expr,
    /// The consumer takes ownership of the value.
    owned: bool,
    node: *ast.Node,
    /// `ir.stmtBlockStack` length at registration. The local is declared in that block only.
    depth: usize,
    /// `Chunk.semaProcs` length at registration.
    proc_depth: usize,
    var_id: u32 = cy.NullId,
    decl: ?*ir.Stmt = null,
    /// What the operand reads, when it is a place: a call of a later operand can change it.
    root: PlaceRoot = .none,
    /// `ir.Buffer.call_count` and `borrow_roots` length at registration.
    calls: u32 = 0,
    borrows: u32 = 0,
    /// The operand is evaluated early only when a later operand can change the place it reads (`seqMayChange`).
    /// A local or a place is otherwise read where it is used.
    weak: bool = false,
    /// The `^Dyn[T]` receiver of a trait call (`seqPushPlaceValue`).
    receiver: bool = false,
    /// Held before a block that can change the place (`seqFlushBlock`): a managed value is copied.
    block: bool = false,
    /// The local holds a copy of a managed value that a later operand can replace. It is destructed with its block.
    copied: bool = false,
};

/// The place that an operand reads. Code generation reads a local, its fields and a place behind a borrow where the
/// consumer uses them, which is after the later operands. A call of a later operand that changes the place therefore
/// changes the operand (`x + bump(&x)`, `self.n + self.bump()`).
pub const PlaceRoot = union(enum) {
    none,
    /// A local or a field of a local. A call changes it through a borrow of the local: one that a later operand
    /// takes, or one that another local holds.
    local: u8,
    /// A place behind the borrow or the pointer that this local holds (`p.*`, `self.n`). A call changes it through
    /// that local, when a later operand reads or borrows it.
    behind: u8,
    /// A place behind a pointer that no local holds. Any call can change it.
    indirect,
};

fn placeRoot(expr: *ir.Expr) PlaceRoot {
    var cur = expr;
    var deref = false;
    while (true) {
        switch (cur.code) {
            .field => cur = cur.cast(.field).rec,
            .deref => {
                deref = true;
                cur = cur.cast(.deref).expr;
            },
            .local => {
                const id = cur.cast(.local).id;
                // The local itself is read, not a place behind it: a borrow of the local replaces the reference.
                if (cur == expr) return .{ .local = id };
                if (ir.isIndirectType(cur.type)) return .{ .behind = id };
                // A pointer in a field of the local (`x.p.*`).
                if (deref) return .indirect;
                return .{ .local = id };
            },
            else => return if (deref) .indirect else .none,
        }
    }
}

/// Whether an operand after `e` borrows the local `id`. With `reads`, reading the local, a borrow or a pointer, counts
/// too.
fn touchedSince(c: *cy.Chunk, e: *const SeqEntry, id: u8, reads: bool) bool {
    for (c.ir.borrow_roots.items[e.borrows..]) |b| {
        if (b.id == id and (reads or !b.read)) return true;
    }
    return false;
}

/// Whether a later operand can have changed the place that `e` reads (`PlaceRoot`). Only a call changes a place.
fn seqMayChange(c: *cy.Chunk, e: *const SeqEntry) bool {
    if (c.ir.call_count == e.calls) return false;
    switch (e.root) {
        .none => return false,
        .indirect => return true,
        .behind => |id| return touchedSince(c, e, id, true),
        .local => |id| {
            if (touchedSince(c, e, id, false)) return true;
            const local = &c.varStack.items[c.proc().varStart + id];
            return local.active_borrows > 0 or local.active_ex_borrows > 0;
        },
    }
}

/// Whether the operand `expr` does not have to be evaluated early, because nothing can affect it and it has no effect
/// itself.
fn seqOrderFree(expr: *ir.Expr) bool {
    return switch (expr.code) {
        .local, .captured, .const8, .const16, .const32, .const64, .truev, .falsev, .voidv, .undef,
        .func, .func_ptr, .string, .init_zero, .address_of => true,
        else => false,
    };
}

/// Registers the IR slot of an operand that is done. The caller pops with `seqPop` once the operands after it
/// are analyzed, on every path (`defer`).
pub fn seqPush(c: *cy.Chunk, slot: **ir.Expr, owned: bool, node: *ast.Node) !void {
    const expr = slot.*;
    // A moved local is read like a local, but the local is dead: until the consumer takes the value, nothing destructs
    // it. While it is pending, a cancel pad of a later operand's call destructs it (`semaCancelHoist`).
    const moved = owned and expr.code == .local and expr.cast(.local).moved;
    const weak = !moved and expr.code == .local;
    if (!moved and !weak and seqOrderFree(expr)) return;
    try seqPushEntry(c, slot, owned, weak, node);
}

fn seqPushEntry(c: *cy.Chunk, slot: **ir.Expr, owned: bool, weak: bool, node: *ast.Node) !void {
    const expr = slot.*;
    const type_ = expr.type;
    // A borrow stays tied to its owner. It is not held in another local.
    if (type_.kind() == .borrow or type_.kind() == .ex_borrow or type_.info.borrow_only) return;
    if (type_.kind() == .void or type_.kind() == .never) return;
    const moved = owned and expr.code == .local and expr.cast(.local).moved;
    try c.seq_pending.append(c.alloc, .{
        .slot = slot,
        .orig = expr,
        .owned = owned,
        .node = node,
        .depth = c.ir.stmtBlockStack.items.len,
        .proc_depth = c.semaProcs.items.len,
        .root = if (moved) .none else placeRoot(expr),
        .calls = c.ir.call_count,
        .borrows = @intCast(c.ir.borrow_roots.items.len),
        .weak = weak,
    });
    c.ir.seq_pending = c.seq_pending.items.len;
}

/// Registers an operand result. A place (a local, a field) is not registered: its consumer can take its address.
pub fn seqPushRes(c: *cy.Chunk, res: *sema.ExprResult, node: *ast.Node) !void {
    if (res.resType != .value or res.addressable) return;
    try seqPush(c, &res.ir, res.owned, node);
}

/// Registers the receiver of a trait call that is a place: it is evaluated early when a later operand can change it.
pub fn seqPushPlaceValue(c: *cy.Chunk, slot: **ir.Expr, node: *ast.Node) !void {
    if (placeRoot(slot.*) == .none) return;
    const len = c.seq_pending.items.len;
    try seqPushEntry(c, slot, false, true, node);
    if (c.seq_pending.items.len > len) c.seq_pending.items[len].receiver = slot.*.type.kind() == .ref_trait;
}

/// Registers an operand that the consumer reads by value (the left operand of a binary expression). A place is
/// registered too: it is evaluated early when a later operand can change it (`seqMayChange`).
pub fn seqPushValue(c: *cy.Chunk, res: *sema.ExprResult, node: *ast.Node) !void {
    switch (res.resType) {
        .value => if (!res.addressable) return seqPush(c, &res.ir, res.owned, node),
        .value_local, .value_field => {},
        else => return,
    }
    if (placeRoot(res.ir) == .none) return;
    try seqPushEntry(c, &res.ir, res.owned, true, node);
}

/// Resets the entry `e` when the local that was declared for it is gone. An overload candidate that does not match
/// discards the locals and statements of its attempt (`sema_func.matchRtOverload`), and a local that was declared for a
/// pending operand goes with them.
fn seqValidate(c: *cy.Chunk, e: *SeqEntry) void {
    if (e.var_id == cy.NullId) return;
    if (e.var_id < c.varStack.items.len) {
        const local = &c.varStack.items[e.var_id];
        if (@as(?*ir.Stmt, @ptrCast(local.inner.local.declIrStart)) == e.decl) return;
    }
    e.slot.* = e.orig;
    e.var_id = cy.NullId;
    e.decl = null;
}

/// Evaluates the pending operands into locals. Called before a statement or a statement block is added while operands
/// are pending (`ir.Buffer.seq_pending`).
pub fn seqFlush(c: *cy.Chunk) anyerror!void {
    return seqFlush2(c, false);
}

/// `seqFlush` before a statement block of an expression (a branch of `if`). The locals of the block get their ids after
/// those declared here, so a place that the block can change is held now. It cannot be held once the block is
/// analyzed.
pub fn seqFlushBlock(c: *cy.Chunk) anyerror!void {
    return seqFlush2(c, true);
}

/// Whether a weak operand is held before a block that is not known to change it: a value that costs nothing to
/// copy, or the receiver of a trait call. Another managed place is still read after the block.
fn seqHoldsForBlock(c: *cy.Chunk, e: *const SeqEntry) bool {
    if (e.root == .none) return false;
    // No operand can change a hidden local (the result of a branch, `f() ?else 0`).
    if (e.orig.code == .local and cy.sema_alias.isHiddenLocal(c, e.orig)) return false;
    return e.receiver or (!e.orig.type.isManaged() and !ir.isIndirectType(e.orig.type));
}

fn seqFlush2(c: *cy.Chunk, block: bool) anyerror!void {
    if (c.seq_flushing) return;
    c.seq_flushing = true;
    defer c.seq_flushing = false;

    const depth = c.ir.stmtBlockStack.items.len;
    var i: usize = 0;
    while (i < c.seq_pending.items.len) : (i += 1) {
        seqValidate(c, &c.seq_pending.items[i]);
        const e = &c.seq_pending.items[i];
        if (e.var_id != cy.NullId or e.depth != depth or e.proc_depth != c.semaProcs.items.len) continue;
        if (e.weak and !seqMayChange(c, e)) {
            if (!block or !seqHoldsForBlock(c, e)) continue;
            e.block = true;
        }
        if (!seqCanHold(c, e)) continue;
        try seqHold(c, i);
    }
}

/// Evaluates a place that a later operand can have changed (`seqMayChange`) into a local, since code generation would
/// read it after the later operands. The pending operands before it are evaluated first too, as `seqFlush` does, so
/// that they keep their order (`{inc(&n), n, inc(&n)}`). Called once the operands after those registered since `start`
/// are analyzed, before `seqPop`.
pub fn seqSettle(c: *cy.Chunk, start: usize) !void {
    if (c.seq_flushing) return;
    c.seq_flushing = true;
    defer c.seq_flushing = false;

    var last: ?usize = null;
    for (start..c.seq_pending.items.len) |i| {
        seqValidate(c, &c.seq_pending.items[i]);
        const e = &c.seq_pending.items[i];
        if (!seqPendingHere(c, e)) continue;
        if (seqMayChange(c, e) and seqCanHold(c, e)) last = i;
    }
    const end = last orelse return;
    for (0..end + 1) |i| {
        seqValidate(c, &c.seq_pending.items[i]);
        const e = &c.seq_pending.items[i];
        if (!seqPendingHere(c, e)) continue;
        if (i != end and e.weak and !seqMayChange(c, e)) continue;
        if (!seqCanHold(c, e)) continue;
        try seqHold(c, i);
    }
}

/// Whether the entry is not held yet and belongs to the current statement block and proc.
fn seqPendingHere(c: *cy.Chunk, e: *const SeqEntry) bool {
    return e.var_id == cy.NullId and e.depth == c.ir.stmtBlockStack.items.len and e.proc_depth == c.semaProcs.items.len;
}

/// Whether the operand is held as a copy (`seqHold`): a managed value that a later operand can replace. A `NoCopy`
/// value cannot be copied, so it is read where it is used.
fn seqCopies(c: *cy.Chunk, e: *const SeqEntry) bool {
    return !e.owned and e.orig.type.isManaged() and (e.block or seqMayChange(c, e));
}

fn seqCanHold(c: *cy.Chunk, e: *const SeqEntry) bool {
    return !seqCopies(c, e) or e.orig.type.is_copyable();
}

/// Evaluates the pending operand `idx` into a hidden local `_seq`. The consumer reads the local.
fn seqHold(c: *cy.Chunk, idx: usize) !void {
    // `sema_copy` and the declaration can grow `seq_pending`: the entry is read before and found again after.
    const e = c.seq_pending.items[idx];
    var init = sema.ExprResult.init2(e.orig);
    // A copy, since the read would point to the value that the later operand destructs.
    const copy = seqCopies(c, &e);
    if (!copy and e.owned and e.orig.code == .local and e.orig.cast(.local).moved) {
        // A branch result moved out of its hidden local (`sema_expr.takeHiddenResult`). That local is made alive again
        // until `seqPop` instead of declaring a second one, so that a list of branch results does not use up the
        // locals.
        const var_id = c.proc().varStart + e.orig.cast(.local).id;
        const local = &c.varStack.items[var_id];
        if (local.type == .dead and local.branch_result) {
            local.type = .local;
            const read = try c.ir.newExpr(.local, e.orig.type, e.node, .{ .id = local.inner.local.id });
            const entry = &c.seq_pending.items[idx];
            entry.slot.* = read;
            entry.decl = @ptrCast(local.inner.local.declIrStart);
            entry.var_id = @intCast(var_id);
            entry.copied = false;
            return;
        }
    }
    if (copy) {
        init.addressable = true;
        init = try sema_expr.sema_copy(c, init, e.node);
    }
    const temp = try sema_local.declareHiddenLocal(c, "_seq", e.orig.type, init, e.node);
    const local = &c.varStack.items[temp.id];
    const decl: *ir.Stmt = @ptrCast(local.inner.local.declIrStart);
    decl.cast(.declare_local).seq = true;
    if (copy) {
        local.lifetime = sema.Lifetime.initTemp();
    } else if (!(e.owned and e.orig.type.isManaged())) {
        // Nothing to destruct. An owned value stays alive until `seqPop`, so that a return in between
        // (the error branch of a later `!`) destructs it.
        local.type = .dead;
    }
    const read = try c.ir.newExpr(.local, e.orig.type, e.node, .{ .id = local.inner.local.id });
    const entry = &c.seq_pending.items[idx];
    // A returned borrow of the object is checked against where the reference was read.
    if (e.receiver) try c.alias_ptr_subst.append(c.alloc, .{ .local = read, .orig = e.orig });
    entry.slot.* = read;
    entry.decl = decl;
    entry.var_id = @intCast(temp.id);
    entry.copied = copy;
}

/// Appends to `out` the `scope` calls that a place or a borrow goes through, from the outermost: `m[k]` is a place in
/// what `@index_addr(&m, k)` returns, `m.get_or_put(k, v)` a borrow of what it returns. Each call finds the place in
/// memory of its receiver (the buffer of a map or a list), which moves when the receiver grows, shrinks or is cleared.
/// The calls below an unwrap or a union case are included (`xs[k].o.?.n`).
fn placeCalls(expr: *ir.Expr, out: *std.ArrayListUnmanaged(*ir.Call), alloc: std.mem.Allocator) !void {
    var cur = expr;
    while (true) {
        switch (cur.code) {
            .case => cur = cur.cast(.case).child,
            .unwrap_nz => cur = cur.cast(.unwrap_nz).option,
            .unwrap_addr => cur = cur.cast(.unwrap_addr).choice,
            .address_of => cur = cur.cast(.address_of).expr,
            .deref => cur = cur.cast(.deref).expr,
            .field => cur = cur.cast(.field).rec,
            .call => {
                const call = cur.cast(.call);
                if (call.func.sig.scope_param_idx != 0 or call.numArgs == 0) return;
                switch (call.args[0].type.kind()) {
                    .borrow, .ex_borrow => {},
                    else => return,
                }
                try out.append(alloc, call);
                cur = call.args[0];
            },
            else => return,
        }
    }
}

/// How a place or a borrow is reached through a pointer (`pointerHop`):
/// - `stored`: the pointer is in a global or a field (`R.v` of `R ^N`, `h.r.v`). Any call can replace it.
/// - `local`: the IR id of the local that holds the pointer (`p.v`). A call can replace it through a borrow of the
///   local.
pub const PointerHop = union(enum) {
    none,
    stored,
    local: u8,
};

pub fn pointerHop(expr: *ir.Expr) PointerHop {
    var cur = expr;
    while (true) {
        const ptr = switch (cur.code) {
            .address_of => {
                cur = cur.cast(.address_of).expr;
                continue;
            },
            .unwrap_nz => {
                cur = cur.cast(.unwrap_nz).option;
                continue;
            },
            .unwrap_addr => {
                cur = cur.cast(.unwrap_addr).choice;
                continue;
            },
            .case => {
                cur = cur.cast(.case).child;
                continue;
            },
            .call => {
                const call = cur.cast(.call);
                if (call.func.sig.scope_param_idx != 0 or call.numArgs == 0) return .none;
                cur = call.args[0];
                if (cur.type.kind() != .pointer) continue;
                return pointerHopOf(cur);
            },
            .field => cur.cast(.field).rec,
            .deref => cur.cast(.deref).expr,
            else => return .none,
        };
        if (ptr.type.kind() == .pointer) return pointerHopOf(ptr);
        cur = ptr;
    }
}

pub fn pointerHopOf(ptr: *ir.Expr) PointerHop {
    return if (ptr.code == .local) .{ .local = ptr.cast(.local).id } else .stored;
}

/// Whether the place `expr` of an assignment is found with a call or an unwrap (`xs[i].v`, `h.n.?.v`), which code
/// generation would run before the right side. False when the path starts at another value (`get().v`).
pub fn placeFoundEarly(expr: *ir.Expr) bool {
    var early = false;
    var cur = expr;
    while (true) {
        switch (cur.code) {
            .address_of => cur = cur.cast(.address_of).expr,
            .deref => cur = cur.cast(.deref).expr,
            .field => cur = cur.cast(.field).rec,
            .case => cur = cur.cast(.case).child,
            .unwrap_nz => {
                early = true;
                cur = cur.cast(.unwrap_nz).option;
            },
            .unwrap_addr => {
                early = true;
                cur = cur.cast(.unwrap_addr).choice;
            },
            .call => {
                const call = cur.cast(.call);
                if (call.func.sig.scope_param_idx != 0 or call.numArgs == 0) return false;
                early = true;
                cur = call.args[0];
            },
            .local, .global, .captured => return early,
            else => return false,
        }
    }
}

/// Whether the receiver `expr` of a call is a place that a `scope` call finds (`placeCalls`).
pub fn isPlaceThroughCall(c: *cy.Chunk, expr: *ir.Expr) !bool {
    var calls: std.ArrayListUnmanaged(*ir.Call) = .empty;
    defer calls.deinit(c.alloc);
    try placeCalls(expr, &calls, c.alloc);
    return calls.items.len > 0;
}

/// Registers the keys of a receiver that is a place in the memory of another value (`k` of `m[k].append(f())`) as
/// pending operands. The place itself is found when the call runs, after the arguments, since an argument can change
/// the value and move the place (`f` inserts into `m`). As pending operands, the keys are still evaluated before the
/// arguments, in the order of the source. `seqFlush` then evaluates them and the arguments into locals.
pub fn seqPushPlaceKeys(c: *cy.Chunk, expr: *ir.Expr, node: *ast.Node) !void {
    var calls: std.ArrayListUnmanaged(*ir.Call) = .empty;
    defer calls.deinit(c.alloc);
    try placeCalls(expr, &calls, c.alloc);
    // The innermost call is evaluated first.
    var i = calls.items.len;
    while (i > 0) {
        i -= 1;
        const call = calls.items[i];
        for (1..call.numArgs) |k| {
            const slot: **ir.Expr = @constCast(&call.args[k]);
            // The receiver is analyzed once for all the overload candidates: a candidate that does not match
            // leaves the slot as it was (`undoMoves`).
            if (c.move_undo_depth > 0) try c.slot_undo.append(c.alloc, .{ .slot = slot, .orig = slot.* });
            if (try seqPushHeldKey(c, slot, node)) continue;
            try seqPush(c, slot, slot.*.type.isManaged(), node);
        }
    }
}

/// Registers a managed key that the call that finds the place already holds in a hidden local (`seqHold`), and returns
/// whether `slot` is such a key. `seqPop` ended the local for the call to take. The local owns the key again until the
/// place is found, so that an early return or a cancel of the operands after it destructs the key.
fn seqPushHeldKey(c: *cy.Chunk, slot: **ir.Expr, node: *ast.Node) !bool {
    const expr = slot.*;
    if (expr.code != .local or !expr.type.isManaged()) return false;
    const var_id = c.proc().varStart + expr.cast(.local).id;
    if (var_id >= c.varStack.items.len) return false;
    const local = &c.varStack.items[var_id];
    if (local.type != .dead or !std.mem.eql(u8, local.name(), "_seq")) return false;
    local.type = .local;
    try c.seq_pending.append(c.alloc, .{
        .slot = slot,
        .orig = expr,
        .owned = true,
        .node = node,
        .depth = c.ir.stmtBlockStack.items.len,
        .proc_depth = c.semaProcs.items.len,
        .root = .none,
        .calls = c.ir.call_count,
        .borrows = @intCast(c.ir.borrow_roots.items.len),
        .weak = false,
        .var_id = @intCast(var_id),
        .decl = @ptrCast(local.inner.local.declIrStart),
    });
    c.ir.seq_pending = c.seq_pending.items.len;
    return true;
}

/// Evaluates the keys of a place in the memory of another value (`placeCalls`) into hidden locals, so that the place
/// can be found again later from the same keys. A key that is a local or a constant is read where it is used.
pub fn holdPlaceKeys(c: *cy.Chunk, expr: *ir.Expr, node: *ast.Node) !void {
    var calls: std.ArrayListUnmanaged(*ir.Call) = .empty;
    defer calls.deinit(c.alloc);
    try placeCalls(expr, &calls, c.alloc);
    var i = calls.items.len;
    while (i > 0) {
        i -= 1;
        const call = calls.items[i];
        for (1..call.numArgs) |k| {
            const slot: **ir.Expr = @constCast(&call.args[k]);
            const key = slot.*;
            // A managed key in a local is one that the call takes (`_seq`, a moved local). The place is found more than
            // once, so it would take the key twice. A `^T` or a function is not taken: the caller releases it
            // (`sema_func.ownOrManageArg`).
            const taken = key.type.isManaged() and !key.type.isObjectLike();
            if (seqOrderFree(key) and !(key.code == .local and taken)) continue;
            if (key.type.kind() == .borrow or key.type.kind() == .ex_borrow or key.type.info.borrow_only) continue;
            if (c.move_undo_depth > 0) try c.slot_undo.append(c.alloc, .{ .slot = slot, .orig = key });
            const held = try sema_local.declareHiddenLocal(c, "_key", key.type, sema.ExprResult.init2(key), node);
            c.varStack.items[held.id].lifetime = .initTemp();
            var read = try sema_expr.semaLocal(c, held.id, node);
            // Each use of the place takes its own copy of a key that the call takes.
            if (taken) read = try sema_expr.sema_copy(c, read, node);
            slot.* = read.ir;
        }
    }
}

/// Ends the registrations since `start`. The consumer now owns the values held for it.
pub fn seqPop(c: *cy.Chunk, start: usize) void {
    for (c.seq_pending.items[start..]) |*e| {
        seqValidate(c, e);
        if (e.var_id != cy.NullId and !e.copied) {
            c.varStack.items[e.var_id].type = .dead;
        }
    }
    c.seq_pending.items.len = start;
    c.ir.seq_pending = start;
}

/// Reports a borrow of the variable itself (`&n`, `&&n`, `*n`) of a local that the lambda captures as it is (a `^T`, a
/// `Func` or a borrow). The closure keeps its own copy of that value where no borrow can point to it, and a borrow of a
/// copy would change nothing. A shared borrow that a call makes itself (`apply(g)` of a `&OpaqueFunc` parameter) reads
/// a copy (`semaEnsureAddressable`). An exclusive one is always an error.
pub fn checkSharedCaptureBorrow(c: *cy.Chunk, expr: sema.ExprResult, node: *ast.Node) !void {
    if (expr.resType != .capturedLocal) return;
    const info = c.proc().captures.items[expr.ir.cast(.captured).idx];
    const name = c.varStack.items[info.parent_var_idx].name();
    return sema_local.reportSharedCaptureBorrow(c, name, info.val_t, node);
}

pub fn semaEnsureAddressable(c: *cy.Chunk, expr: sema.ExprResult, node: *ast.Node) !sema.ExprResult {
    if (expr.resType == .capturedLocal) {
        // The closure's copy of a `^T` or a borrow, read where a place is needed (`switch n:`): a copy of it in a
        // hidden local. An explicit borrow of it is an error before this (`checkSharedCaptureBorrow`).
        const copy = try semaOwn(c, expr, node);
        const tempv = try sema_local.declareHiddenLocal(c, "_temp", copy.type, copy, node);
        c.varStack.items[tempv.id].lifetime = sema.Lifetime.initTemp();
        return sema_expr.semaLocal(c, tempv.id, node);
    }
    if (!expr.addressable) {
        const tempv = try sema_local.declareHiddenLocal(c, "_temp", expr.type, expr, node);
        c.varStack.items[tempv.id].lifetime = sema.Lifetime.initTemp();
        const res = try sema_expr.semaLocal(c, tempv.id, node);
        try noteTempSrc(c, expr, res);
        return res;
    }
    return expr;
}

pub fn semaManage(c: *cy.Chunk, expr: sema.ExprResult, node: *ast.Node) !sema.ExprResult {
    if (!expr.type.isManaged()) {
        return expr;
    }
    if (!expr.owned) {
        return expr;
    }

    const tempv = try sema_local.declareHiddenLocal(c, "_temp", expr.type, expr, node);
    c.varStack.items[tempv.id].lifetime = .initTemp();
    const res = try sema_expr.semaLocal(c, tempv.id, node);
    try noteTempSrc(c, expr, res);
    return res;
}

/// Records the hidden local `res` that holds the result of a `scope` call `expr` (`Chunk.alias_temp_src`), a borrow read
/// out of one (`&rs(d).p[0]`, N-167), or a copy of another hidden local (the value of a branch expression,
/// `&(if (c) G.items() else ...)[0]`, N-50).
fn noteTempSrc(c: *cy.Chunk, expr: sema.ExprResult, res: sema.ExprResult) !void {
    if (!expr.type.info.borrow_only) return;
    switch (expr.ir.code) {
        .call, .call_trait, .local, .field, .deref, .unwrap_nz, .case => {
            try c.alias_temp_src.append(c.alloc, .{ .local = res.ir, .orig = expr.ir });
        },
        else => {},
    }
}

/// Whether `semaOwn` would copy a `NoCopy` value, which is an error. An overload that would take the value
/// (`append(arr AsSpan[T])` with `self.arr`) is not a match then, and another one can borrow it.
pub fn ownCopiesNoCopy(c: *cy.Chunk, expr: sema.ExprResult) bool {
    return !expr.owned and expr.type.info.no_copy and !canMoveImplicitly(c, expr) and expr.ir.code != .local;
}

pub fn semaOwn(c: *cy.Chunk, expr: sema.ExprResult, node: *ast.Node) !sema.ExprResult {
    if (expr.owned) {
        return expr;
    }
    if (expr.type.info.no_copy and canMoveImplicitly(c, expr)) {
        if (isPersistedMainLocal(c, expr.recParentLocal().?)) return reportCopyPersistedLocal(c, expr, node);
        return semaMove(c, expr, node);
    }
    if (expr.type.info.no_copy and expr.ir.code == .local) {
        if (expr.recParentLocal()) |id| {
            if (id < c.block().varStart and c.varStack.items[id].type == .local) return reportMoveAcross(c, id, node);
        }
    }
    return sema_expr.sema_copy(c, expr, node);
}

/// Whether a `NoCopy` value that would be copied moves instead: it does when it is read from a local or a member path
/// of one (`total(xs)`, `Box{v=s.xs}`). A later use of the local is an error that names this place. A value that `move`
/// could not take is left to the copy error. See `docs/decisions/project_last_use.md`.
fn canMoveImplicitly(c: *cy.Chunk, expr: sema.ExprResult) bool {
    var cur = expr.ir;
    while (cur.code == .field) {
        const rec = cur.cast(.field).rec;
        if (rec.type.kind() != .struct_t) return false;
        if (rec.type.cast(.struct_t).base.sym().has_decl("@deinit")) return false;
        cur = rec;
    }
    if (cur.code != .local) return false;
    const id = expr.recParentLocal() orelse return false;
    const local = c.varStack.items[id];
    if (local.type != .local or local.inner.local.hidden) return false;
    if (local.inner.local.id != cur.cast(.local).id) return false;
    if (local.inner.local.isParam and local.decl_t.isObjectLike()) return false;
    if (local.decl_t.info.borrow_only) return false;
    if (id < c.block().varStart and (cur != expr.ir or !(canMoveAcross(c, id) or sema_assign.movesIntoAssign(c, id)))) return false;
    if (cur == expr.ir and local.has_inactive_struct_fields) return false;
    return true;
}

/// Whether the local `id` is declared in the top level block of the REPL's main (`persist_main`). The next input reads
/// it again from a new main chunk, which does not know what the earlier inputs moved. A local of a nested block or of
/// a function ends with the input.
pub fn isPersistedMainLocal(c: *cy.Chunk, id: sema.LocalId) bool {
    if (!c.vm.config.persist_main) return false;
    const proc = c.proc();
    if (proc.func != null or id < proc.varStart) return false;
    const nested = proc.block_start + 1;
    return nested >= c.semaBlocks.items.len or id < c.semaBlocks.items[nested].varStart;
}

/// A `NoCopy` value read from a top level local of the REPL does not move without `move`: the local would be gone for
/// the later inputs without a word in the source. `move x` says so, and `semaUntrackMovedMainLocals` then forgets `x`.
fn reportCopyPersistedLocal(c: *cy.Chunk, expr: sema.ExprResult, node: *ast.Node) anyerror {
    const type_name = try c.sema.allocTypeName(expr.type);
    defer c.alloc.free(type_name);
    const name = c.varStack.items[expr.recParentLocal().?].name();
    if (expr.ir.code != .local) {
        return c.reportErrorFmt("Cannot copy `{}`, a `NoCopy` type. A member of the top level variable `{}` of the REPL does not move: later inputs read `{}`. Borrow it, or move the whole variable with `move {}`.", &.{v(type_name), v(name), v(name), v(name)}, node);
    }
    return c.reportErrorFmt("Cannot copy `{}`, a `NoCopy` type. The top level variable `{}` of the REPL does not move without `move`: later inputs read it. Write `move {}` to give it away (later inputs cannot use `{}` then), or borrow it.", &.{v(type_name), v(name), v(name), v(name)}, node);
}

/// Makes the REPL (`persist_main`) forget the top level locals that were moved (`ys := move xs`, also from a branch of
/// an `if` statement). Called at the end of the main block. The value of such a local has another owner, so the next
/// input would read a value that is freed or owned twice.
pub fn semaUntrackMovedMainLocals(c: *cy.Chunk) !void {
    const proc = c.proc();
    var id: usize = proc.varStart;
    while (id < c.varStack.items.len) : (id += 1) {
        const local = c.varStack.items[id];
        if (local.type != .dead or local.inner.local.hidden or local.inner.local.isParam) continue;
        // A local that was declared again under the name (a restored one can be) keeps the name.
        const entry = proc.var_cache_entries.get(local.name()) orelse continue;
        if (entry.type != .local or entry.data.local.varId != id) continue;
        const name = try c.semaRawString(local.name(), c.ast.null_node);
        const arg = sema_func.Argument.initPreResolved(c.ast.null_node, name);
        const call = try c.semaCallFunc2(c.sema.untrack_main_local_fn, &.{arg}, &.{}, c.ast.null_node);
        try sema_local.sema_discard(c, call, c.ast.null_node);
    }
}

/// Reports that the local `id` of an outer block cannot be moved at `node`. The message names the cause: an expression
/// that is checked in a block of its own and evaluates a part conditionally (`and`, `or`, `?else`, `!else`), the
/// condition of an `else` branch, or a block like a loop body.
fn reportMoveAcross(c: *cy.Chunk, id: sema.LocalId, node: *ast.Node) anyerror {
    const name = c.varStack.items[id].name();
    if (c.varStack.items[id].scope_block) {
        return c.reportErrorFmt("Cannot move `{}`: it is the scope of a `scope` block, which joins its fibers at the end of the block. Borrow it with `&&{}`.", &.{v(name), v(name)}, node);
    }
    // The block that does not take the move: the current one, or one between it and the block of the local.
    var b = &c.semaBlocks.items[moveBlock(c)];
    if (b.move_branch == .branch or b.move_branch == .plain) {
        var i = moveBlock(c);
        while (i > c.proc().block_start) {
            i -= 1;
            if (id >= c.semaBlocks.items[i].varStart) break;
            if (c.semaBlocks.items[i].move_branch == .none or c.semaBlocks.items[i].move_branch == .else_cond) {
                b = &c.semaBlocks.items[i];
                break;
            }
        }
    }
    const expr_name: ?[]const u8 = switch (b.node.type()) {
        .binExpr => switch (b.node.cast(.binExpr).op) {
            .and_op => "an `and` expression",
            .or_op => "an `or` expression",
            else => null,
        },
        .unwrap_or, .unwrap_or_block => "a `?else` expression",
        .opt_chain => "a `?.` chain",
        .unwrap_res_or, .unwrap_res_or_block => "a `!else` expression",
        else => null,
    };
    if (expr_name) |expr| {
        return c.reportErrorFmt("Cannot move `{}` inside {}: a part of the expression is evaluated conditionally. Borrow it with `&{}`, or move it to a variable in a statement before this one.", &.{v(name), v(expr), v(name)}, node);
    }
    if (b.type_of) {
        return c.reportErrorFmt("Cannot move `{}` inside `type.of`: its expression is only checked, never evaluated. Borrow it with `&{}`, or leave out `move`.", &.{v(name), v(name)}, node);
    }
    if (b.move_branch == .else_cond) {
        return c.reportErrorFmt("Cannot move `{}` in the condition of an `else` branch: the condition is evaluated conditionally. Move it inside the branch, or borrow it with `&{}`.", &.{v(name), v(name)}, node);
    }
    return c.reportErrorFmt("Cannot move `{}` here: it is declared outside this block. A branch of an `if` or `switch`, a `begin:` block, a `try` statement, a `scope` block and a loop body can move an outer variable, this block cannot. Borrow it with `&{}`.", &.{v(name), v(name)}, node);
}

/// Whether the local `id` of an outer block can be moved from the current block: every block up to the one of the
/// local is a branch of an `if`, `if` unwrap or `switch` statement, a `begin:` block or a block of a loop. A loop
/// takes the move only where the body then leaves the loop (`checkLoopMoves`, `semaBreak`).
fn canMoveAcross(c: *cy.Chunk, id: sema.LocalId) bool {
    // The `Scope` of a `scope` block stays where it is: the block joins its fibers at the end.
    if (c.varStack.items[id].scope_block) return false;
    var i = moveBlock(c);
    if (id >= c.semaBlocks.items[i].varStart) return true;
    const kind = c.semaBlocks.items[i].move_branch;
    if (kind != .branch and kind != .plain) return false;
    while (i > c.proc().block_start) {
        i -= 1;
        const b = c.semaBlocks.items[i];
        if (id >= b.varStart) return true;
        if (b.move_branch == .none or b.move_branch == .else_cond) return false;
    }
    return false;
}

/// The block that a move at this point is a move in: the current one, or the block of the `if` statement while its
/// first condition is checked.
fn moveBlock(c: *cy.Chunk) usize {
    return moveBlockFrom(c, c.semaBlocks.items.len - 1);
}

/// The block that a move in the block `idx` is a move in (`moveBlock`). An expression that joins the moves of its
/// branches (`if` expression, `switch` expression) passes on the moves of the locals declared before this block. The
/// locals declared from there on are dead, like after a statement of the block.
pub fn moveBlockFrom(c: *cy.Chunk, idx: usize) usize {
    var i = idx;
    // The left operand of an `and` in the condition is two such blocks deep.
    while (c.semaBlocks.items[i].move_branch == .if_cond) i -= 1;
    return i;
}

pub fn semaLift(c: *cy.Chunk, expr: sema.ExprResult, node: *ast.Node) !sema.ExprResult {
    if (expr.type.info.borrow_only) {
        const name = try c.sema.allocTypeName(expr.type);
        defer c.alloc.free(name);
        if (expr.type.kind() == .borrow) {
            return c.reportErrorFmt("Cannot lift the borrow type `{}`.", &.{v(name)}, node);
        } else {
            return c.reportErrorFmt("Cannot lift the borrow container type `{}`.", &.{v(name)}, node);
        }
    }

    const own_expr = try semaOwn(c, expr, node);
    const ref_t = try sema.getRefType(c, expr.type);
    const loc = try c.ir.newExpr(.lift, ref_t, node, .{
        .child = own_expr.ir,
    });
    if (cy.types.boxMarkedByRef(expr.type)) {
        // The box is marked with `^Func`, and a release that finds its destructor by that mark needs it (N-109).
        try c.ir.reach(try sema.getDeinitObjFunc(c, ref_t, node));
    }
    return sema.ExprResult.initOwned(loc);
}

fn semaLiftToObject(c: *cy.Chunk, expr: sema.ExprResult, node: *ast.Node) !sema.ExprResult {
    const lift = try semaLift(c, expr, node);
    const loc = try c.ir.newExpr(.bitcast, c.sema.object_t, node, .{
        .expr = lift.ir,
    });

    // Ensure `deinitObject` for child type.
    if (lift.type.kind() == .pointer and !cy.types.boxMarkedByRef(lift.type.getRefLikeChild().?)) {
        _ = try sema.getDeinitObjFunc(c, lift.type.getRefLikeChild().?);
    } else {
        _ = try sema.getDeinitObjFunc(c, lift.type);
    }
    return sema.ExprResult.init(loc, c.sema.object_t);
}

/// `move child` of the value `res` read from a local or a member of one.
pub fn semaMove(c: *cy.Chunk, res_: sema.ExprResult, child: *ast.Node) !sema.ExprResult {
    var res = res_;
    const field_access = try sema_access.build_move_access_path(c, res, child);

    // Can only move if the owner was declared in the same block. The whole value can also move from a branch of an `if`
    // statement in that block (`semaIfStmt` destructs it at the end of the other branches).
    // The first condition of an `if` statement moves like a statement of the block of the `if` statement (`moveBlock`).
    const outer_local = c.temp_access_path.var_id < c.block().varStart;
    if (outer_local and field_access) {
        return c.reportError("Only a member of a variable that is declared in the same block can be moved.", child);
    }
    // An assignment to the local that is being checked gives it a value again: no branch or loop sees the move.
    const into_assign = !field_access and sema_assign.movesIntoAssign(c, c.temp_access_path.var_id);
    const cross = !into_assign and c.temp_access_path.var_id < c.semaBlocks.items[moveBlock(c)].varStart;
    if (outer_local and !into_assign and !canMoveAcross(c, c.temp_access_path.var_id)) {
        return reportMoveAcross(c, c.temp_access_path.var_id, child);
    }

    const local = &c.varStack.items[c.temp_access_path.var_id];
    if (local.inner.local.isParam and local.decl_t.isObjectLike()) {
        return c.reportError("Cannot move a reference parameter.", child);
    }
    if (res.type.isManaged() and (local.active_borrows > 0 or local.active_ex_borrows > 0)) {
        // The new owner can free what the borrow points to.
        return c.reportErrorFmt("Cannot move `{}` while a borrow of it is alive.", &.{v(local.name())}, child);
    }
    if (res.type.isManaged() and c.call_arg_borrows.items.len > 0) {
        const moved_field = if (field_access) cy.sema_borrow.borrowField(c, res) else sema.borrow_field_whole;
        if (cy.sema_borrow.heldBorrowOf(c, c.temp_access_path.var_id, moved_field)) |h| {
            return c.reportErrorFmt("Cannot move `{}`: `{}` is borrowed earlier in the same call or expression, and the borrow is alive until it ends. Clone it, or move it in a statement of its own.", &.{v(c.nodeString(child)), v(cy.sema_borrow.heldBorrowName(c, h))}, child);
        }
    }

    if (!field_access) {
        // move owner.
        if (local.has_inactive_struct_fields) {
            return c.reportError("Cannot move a partially moved value.", child);
        }
        if (c.move_undo_depth > 0) {
            try c.move_undo.append(c.alloc, .{
                .id = c.temp_access_path.var_id,
                .site = c.moved_sites.get(c.temp_access_path.var_id),
                .has_site = true,
            });
        }
        local.type = .dead;
        try c.moved_sites.put(c.alloc, c.temp_access_path.var_id, child);
        if (cross) try c.branch_moves.append(c.alloc, c.temp_access_path.var_id);
        if (res.ir.code == .local) {
            res.ir.cast(.local).moved = true;
        }
        // A value like a call result, not a read of a local: the local is dead.
        return sema.ExprResult.initOwned(res.ir);
    }

    // move member.
    const state_res = try c.proc().var_active_struct_fields.getOrPut(c.alloc, c.temp_access_path.var_id);
    if (!state_res.found_existing) {
        const fields = try c.ir.allocArray(bool, local.decl_t.cast(.struct_t).field_state_len);
        @memset(fields, true);
        state_res.value_ptr.* = fields;
        local.has_inactive_struct_fields = true;
    }
    const start = c.temp_access_path.struct_field_offset;
    if (c.move_undo_depth > 0) {
        try c.move_undo.append(c.alloc, .{
            .id = c.temp_access_path.var_id,
            .member = true,
            .new_state = !state_res.found_existing,
            .offset = @intCast(start),
            .len = @intCast(c.temp_access_path.state_len),
        });
    }
    @memset(state_res.value_ptr.*[start..start + c.temp_access_path.state_len], false);

    res.owned = true;
    return res;
}

/// A move made while an overload candidate is matched (`Chunk.move_undo`).
pub const MoveUndo = struct {
    id: sema.LocalId,
    /// The site that `Chunk.moved_sites` had for the local before the move, when `has_site`.
    site: ?*ast.Node = null,
    has_site: bool = false,
    /// Not a move: an assignment gave the moved local a value (`reviveLocal`).
    revive: bool = false,
    /// With `revive`: the local had no value since its `undef` declaration (`sema.Local.undef_init`).
    undef_init: bool = false,
    /// The move of a member: the range of the member state, and whether the move created the state of the local.
    member: bool = false,
    new_state: bool = false,
    offset: u32 = 0,
    len: u32 = 0,
};

/// Records that the local `id` is about to be made dead by a move that `semaMove` does not make.
pub fn noteMove(c: *cy.Chunk, id: sema.LocalId) !void {
    if (c.move_undo_depth == 0) return;
    if (c.varStack.items[id].type != .local) return;
    try c.move_undo.append(c.alloc, .{ .id = id });
}

/// The state of the move analysis when the matching of an overload candidate began (`beginUndo`).
pub const UndoMark = struct {
    /// The length of `Chunk.move_undo`.
    undo: usize,
    /// Where the copy of `Chunk.branch_moves` starts in `Chunk.move_undo_branch_moves`, and its length.
    branch_moves: usize,
    branch_moves_len: usize,
    break_moves: usize,
    moved_breaks: usize,
    try_exits: usize,
    try_moves: usize,
    slots: usize,
};

pub const SlotUndo = struct {
    slot: **ir.Expr,
    orig: *ir.Expr,
};

/// Starts the recording of moves for an overload candidate. `endUndo` ends it, whether the candidate matched or not.
pub fn beginUndo(c: *cy.Chunk) !UndoMark {
    const mark = UndoMark{
        .undo = c.move_undo.items.len,
        .branch_moves = c.move_undo_branch_moves.items.len,
        .branch_moves_len = c.branch_moves.items.len,
        .break_moves = c.break_moves.items.len,
        .moved_breaks = c.moved_breaks.items.len,
        .try_exits = c.try_exits.items.len,
        .try_moves = c.try_moves.items.len,
        .slots = c.slot_undo.items.len,
    };
    try c.move_undo_branch_moves.appendSlice(c.alloc, c.branch_moves.items);
    c.move_undo_depth += 1;
    return mark;
}

pub fn endUndo(c: *cy.Chunk, mark: UndoMark) void {
    c.move_undo_branch_moves.items.len = mark.branch_moves;
    c.move_undo_depth -= 1;
    if (c.move_undo_depth == 0) {
        c.move_undo.clearRetainingCapacity();
        c.slot_undo.clearRetainingCapacity();
    }
}

/// Takes back the moves made since `mark`: an overload candidate did not match, and the next one checks the
/// arguments again. The locals from `var_start` on are discarded by the caller.
///
/// `Chunk.branch_moves` is put back from the copy and not entry by entry: an `if` expression, a `switch` expression
/// or an assignment inside an argument takes entries out again (`joinBranchMoves`, `reviveLocal`), so the entries
/// that the arguments added are not the ones at the end. The notes of a failing `!` and of a `break` in an argument
/// point into the statements that the caller discards.
pub fn undoMoves(c: *cy.Chunk, mark: UndoMark, var_start: usize) void {
    const start = mark.undo;
    c.branch_moves.clearRetainingCapacity();
    c.branch_moves.appendSliceAssumeCapacity(
        c.move_undo_branch_moves.items[mark.branch_moves..mark.branch_moves + mark.branch_moves_len]);
    c.break_moves.items.len = @min(c.break_moves.items.len, mark.break_moves);
    c.moved_breaks.items.len = @min(c.moved_breaks.items.len, mark.moved_breaks);
    c.try_exits.items.len = @min(c.try_exits.items.len, mark.try_exits);
    c.try_moves.items.len = @min(c.try_moves.items.len, mark.try_moves);
    var si = c.slot_undo.items.len;
    while (si > mark.slots) {
        si -= 1;
        const u = c.slot_undo.items[si];
        u.slot.* = u.orig;
    }
    c.slot_undo.items.len = mark.slots;
    var i = c.move_undo.items.len;
    while (i > start) {
        i -= 1;
        const undo = c.move_undo.items[i];
        if (undo.id >= var_start) continue;
        const local = &c.varStack.items[undo.id];
        if (undo.member) {
            if (c.proc().var_active_struct_fields.get(undo.id)) |fields| {
                @memset(fields[undo.offset..undo.offset + undo.len], true);
            }
            if (undo.new_state) {
                _ = c.proc().var_active_struct_fields.remove(undo.id);
                local.has_inactive_struct_fields = false;
            }
            continue;
        }
        local.type = if (undo.revive) .dead else .local;
        if (undo.revive) local.undef_init = undo.undef_init;
        if (undo.has_site) {
            if (undo.site) |site| {
                c.moved_sites.putAssumeCapacity(undo.id, site);
            } else {
                _ = c.moved_sites.remove(undo.id);
            }
        }
    }
    c.move_undo.items.len = start;
}

/// A place (a global, a field of one, the target of a pointer) that a method call takes out for an exclusive borrow
/// of its receiver (`takeGlobal`). `ptr` is a hidden local with the address of `place`, found after the arguments
/// (`finishGlobalTake`). `local` is the hidden local that the receiver borrows.
pub const GlobalTake = struct {
    place: sema.ExprResult,
    ptr: sema.LocalId = cy.NullId,
    /// The address of a place in the memory of another value (`G[k]`, `holdPlaceKeys`), found again each time it is
    /// used, since the arguments and the call can change that value. `ptr` is not used then.
    place_addr: ?*ir.Expr = null,
    /// Whether the place is in the memory of another value.
    through_call: bool,
    /// The borrows that the statement wrote before the receiver (`Chunk.alias_created`).
    created: usize,
    local: sema.LocalId,
    type: *cy.Type,
    /// The receiver node, for the error of an argument that reads the place.
    rec: *ast.Node,
    /// Whether the value of the place moved into `local` (`finishGlobalTake`).
    done: bool = false,
    /// The mark of the place while the call runs code of the program (`sema_alias.markTaken`).
    mark: ?sema.LocalId = null,
    /// The call can run code of the program, and the place is not marked, so the place is checked after the call.
    check: bool = false,
};

pub fn isIdentChar(ch: u8) bool {
    return std.ascii.isAlphanumeric(ch) or ch == '_';
}

/// The path of a receiver: `s.xs` of `s.xs`, `g` of `(g)`, `p` of `p.*`, `xs` of `xs[0].ys`.
fn placePath(src: []const u8) []const u8 {
    var start: usize = 0;
    while (start < src.len and (src[start] == '(' or src[start] == ' ')) start += 1;
    var end = start;
    while (end < src.len) {
        if (isIdentChar(src[end])) {
            end += 1;
        } else if (src[end] == '.' and end + 1 < src.len and isIdentChar(src[end + 1])) {
            end += 1;
        } else break;
    }
    return src[start..end];
}

/// Whether the code `src` reads the place `path` (`g`, `s.xs`), a part of it (`s.xs.len`), or a value that holds it
/// (`s`). A different field (`s.n`) does not read it. A method call on a parent (`s.sum()`) can read it.
/// The text of a string literal is skipped; an interpolation `%{...}` inside a string is code and is searched.
fn mentionsPlace(src: []const u8, path: []const u8) bool {
    if (path.len == 0) return false;
    var quote: u8 = 0;
    var interp_depth: u32 = 0;
    var i: usize = 0;
    while (i < src.len) : (i += 1) {
        const ch = src[i];
        if (quote != 0 and interp_depth == 0) {
            if (ch == '\\') {
                i += 1;
            } else if (ch == '%' and i + 1 < src.len and src[i + 1] == '{') {
                interp_depth = 1;
                i += 1;
            } else if (ch == quote) {
                quote = 0;
            }
            continue;
        }
        if (interp_depth > 0) {
            if (ch == '{') interp_depth += 1;
            if (ch == '}') {
                interp_depth -= 1;
                continue;
            }
        } else if (ch == '\'' or ch == '"') {
            quote = ch;
            continue;
        }
        if (!isIdentChar(ch)) continue;
        // The start of a name chain (`a.b.c`). A chain after `.` is a field of another value.
        const chain_start = i;
        var end = i;
        while (end < src.len) {
            if (isIdentChar(src[end])) {
                end += 1;
            } else if (src[end] == '.' and end + 1 < src.len and isIdentChar(src[end + 1])) {
                end += 1;
            } else break;
        }
        i = end - 1;
        if (chain_start > 0 and src[chain_start - 1] == '.') continue;
        var chain = src[chain_start..end];
        if (end < src.len and src[end] == '(') {
            // The last name is a method. It can read every part of its receiver.
            const dot = std.mem.lastIndexOfScalar(u8, chain, '.') orelse continue;
            chain = chain[0..dot];
        }
        var chain_it = std.mem.splitScalar(u8, chain, '.');
        var path_it = std.mem.splitScalar(u8, path, '.');
        while (true) {
            const chain_part = chain_it.next() orelse return true;
            const path_part = path_it.next() orelse return true;
            if (!std.mem.eql(u8, chain_part, path_part)) break;
        }
    }
    return false;
}

test "mentionsPlace" {
    try std.testing.expect(mentionsPlace("g.span()", "g"));
    try std.testing.expect(mentionsPlace("g", "g"));
    try std.testing.expect(!mentionsPlace("'a'.concat('1')", "a"));
    try std.testing.expect(mentionsPlace("'n %{a.len()}'", "a"));
    try std.testing.expect(!mentionsPlace("x.a + ab", "a"));
    try std.testing.expect(!mentionsPlace("'it\\'s a'", "a"));
    try std.testing.expect(!mentionsPlace("st.n", "st.xs"));
    try std.testing.expect(mentionsPlace("st", "st.xs"));
    try std.testing.expect(mentionsPlace("st.xs[1..]", "st.xs"));
    try std.testing.expect(mentionsPlace("st.view()", "st.xs"));
    try std.testing.expect(!mentionsPlace("st.other.span()", "st.xs"));
    try std.testing.expect(!mentionsPlace("view()", "view"));
}

test "placePath" {
    try std.testing.expectEqualStrings("g", placePath("(g)"));
    try std.testing.expectEqualStrings("s.xs", placePath("s.xs"));
    try std.testing.expectEqualStrings("p", placePath("p.*"));
    try std.testing.expectEqualStrings("xs", placePath("xs[0].ys"));
}

/// Take-and-restore: prepares `place` as the receiver of a method call (`g.append(v)`, `g += v`, `s.xs.append(v)`). A
/// global cannot be borrowed exclusively, because a function could reach it through the global while it holds the
/// borrow. Instead, the value of the place moves into a hidden local for the call, and the place holds an empty value
/// meanwhile. `restoreGlobal` moves the value back right after the call. This is done only for a type that has an empty
/// value: a list (`@init_sequence`: `Slice`, `Array`) or a map (`@init_record`). Returns the hidden local, or null for
/// another type.
///
/// The value moves after the arguments are evaluated (`finishGlobalTake`), so an argument reads the place as it
/// was, and an argument that leaves the call (`f()!`) leaves the place as it was. Until then the hidden local holds
/// the empty value.
pub fn takeGlobal(c: *cy.Chunk, place: sema.ExprResult, node: *ast.Node) !?sema.ExprResult {
    const var_t = place.type;
    // The global gets an empty value while the call has it: `{}` of a list (`@init_sequence`) or a map (`@init_record`).
    const init_seq = try c.accessResolvedSym(var_t, "@init_sequence", node);
    const init_rec = if (init_seq == null) try c.accessResolvedSym(var_t, "@init_record", node) else null;
    const init_sym = init_seq orelse init_rec orelse return null;
    if (init_sym.type != .func) return null;
    // A place in the memory of another value (`G[k]` of a global map) moves when the value grows or shrinks: an
    // argument or the call can do that (`G[k].append(f())`, where `f` inserts into `G`). The keys are evaluated
    // once, and the place is found again where it is used.
    const through_call = try isPlaceThroughCall(c, place.ir);
    if (through_call) try holdPlaceKeys(c, place.ir, node);
    const empty = if (init_seq) |seq|
        try sema_init.sema_init_seq2(c, seq, &.{}, node)
    else
        (try sema_init.sema_init_record_empty(c, init_rec.?, node)) orelse return null;
    const taken = try sema_local.declareHiddenLocal(c, "_global", var_t, empty, node);
    c.global_take = .{ .place = place, .through_call = through_call,
        .created = c.alias_created.items.len, .local = taken.id, .type = var_t, .rec = node };
    return try sema_expr.semaLocal(c, taken.id, node);
}

/// Whether the argument `expr` is known not to read a global: a local, a part of one, a constant, or a borrow of a
/// local.
fn argReadsNoGlobal(expr: *ir.Expr) bool {
    return switch (expr.code) {
        .local, .captured, .const8, .const16, .const32, .const64, .truev, .falsev, .voidv, .undef,
        .func, .func_ptr, .string, .init_zero => true,
        .address_of => argReadsNoGlobal(expr.cast(.address_of).expr),
        .field => argReadsNoGlobal(expr.cast(.field).rec),
        .retain => argReadsNoGlobal(expr.cast(.retain).expr),
        .unwrap_nz => argReadsNoGlobal(expr.cast(.unwrap_nz).option),
        .unwrap_addr => addrOfLocal(expr.cast(.unwrap_addr).choice),
        .deref => addrOfLocal(expr.cast(.deref).expr),
        .bitcast => argReadsNoGlobal(expr.cast(.bitcast).expr),
        .cast => argReadsNoGlobal(expr.cast(.cast).expr),
        else => false,
    };
}

/// Whether `expr` is the address of a local or of a part of one. A pointer or a borrow that a local holds can
/// point to a global.
fn addrOfLocal(expr: *ir.Expr) bool {
    return switch (expr.code) {
        .local => switch (expr.type.kind()) {
            .pointer, .borrow, .ex_borrow => false,
            else => !expr.type.info.borrow_only,
        },
        .address_of => argReadsNoGlobal(expr.cast(.address_of).expr),
        .unwrap_addr => addrOfLocal(expr.cast(.unwrap_addr).choice),
        .bitcast => addrOfLocal(expr.cast(.bitcast).expr),
        else => false,
    };
}

/// Registers a place argument (`g[0]`) that is not part of a local as a pending operand. The call reads such an
/// argument inside the call, and while a call holds a taken place (`takeGlobal`), the place is empty there. As a
/// pending operand it is read into a local by `finishGlobalTake` before the value moves (`g.append(g[0])`). Only for a
/// value that needs no copy and no destructor. A borrow cannot be held in a local (`seqPush`).
pub fn seqPushTakeArg(c: *cy.Chunk, slot: **ir.Expr, node: *ast.Node) !void {
    const take = c.global_take orelse return;
    if (take.done) return;
    if (argReadsNoGlobal(slot.*)) return;
    if (slot.*.type.isManaged()) return;
    try seqPush(c, slot, false, node);
}

/// Moves the value of the taken place (`takeGlobal`) into the hidden local. Called when the arguments of the call are
/// matched, while they are still pending operands: the statements here evaluate them into locals first (`seqFlush`).
/// Then the value of the place and the empty value of the hidden local change places.
/// `args` and `nodes` are the arguments after the receiver. An argument that cannot be held in a local (a borrow, a
/// place of a managed value) is evaluated inside the call, where the place is empty. It is an error for such an
/// argument to read the place.
/// `script`: the call can run code of the program, which could change the place while it is empty (N-149).
pub fn finishGlobalTake(c: *cy.Chunk, args: []const *ir.Expr, nodes: []const *ast.Node, script: bool) !void {
    var take = c.global_take orelse return;
    if (take.done) return;
    const node = take.rec;
    // The place is found after the arguments. When an argument replaces a reference on the way to the place
    // (`R.m[k] = f()`, where `f` assigns `R`), the value goes to the new object (N-133).
    // The value leaves the global for the call, so a call or a loop up the stack must not borrow it.
    try cy.sema_alias.checkWriteAfter(c, take.place.ir, node, take.created);
    const ptr_t = try sema.getPtrType(c, take.type);
    const addr = try sema_expr.semaAddressOf(c, take.place, ptr_t, node);
    if (take.through_call) {
        take.place_addr = addr.ir;
    } else {
        // The address is taken once, so the call and the way back use the same place.
        take.ptr = (try sema_local.declareHiddenLocal(c, "_place", ptr_t, addr, node)).id;
    }
    // Like `_temp` in `semaAssignToGlobal`: a local gets the value without a copy, and the place gets a new value
    // without a release.
    const read = try c.ir.newExpr(.deref, take.type, node, .{ .expr = try takeAddr(c, take, node) });
    const swap = try sema_local.declareHiddenLocal(c, "_swap", take.type, sema.ExprResult.init(read, take.type), node);
    _ = try c.ir.pushStmt(.set_deref, node, .{
        .ptr = try takeAddr(c, take, node),
        .right = (try sema_expr.semaLocal(c, take.local, node)).ir,
    });
    _ = try c.ir.pushStmt(.set_local, node, .{
        .id = c.varStack.items[take.local].inner.local.id,
        .right = (try sema_expr.semaLocal(c, swap.id, node)).ir,
    });
    c.varStack.items[swap.id].type = .dead;
    if (script) {
        // A mark of a place in the memory of another value (`G[k]`) would mark all of that value, which the call can
        // change.
        if (!take.through_call) take.mark = try cy.sema_alias.markTaken(c, take.place.ir, node);
        take.check = take.mark == null;
    }
    take.done = true;
    c.global_take = take;

    const path = placePath(c.nodeString(node));
    for (args, nodes) |arg, arg_n| {
        if (argReadsNoGlobal(arg)) continue;
        if (mentionsPlace(c.nodeString(arg_n), path)) {
            return c.reportErrorFmt("The method takes `{}` out while it runs, so this argument cannot read `{}`. Read it into a local first.", &.{v(c.nodeString(node)), v(path)}, arg_n);
        }
    }
}

/// Whether `expr` may run code of the program, which could change a global. A call of a builtin function
/// (`k.concat('!')`, `xs.len()`) runs no code of the program, unless the function is an instance of a template: an
/// instance can call a method of its type argument (`<`, `==`, a hash). A call that suspends a fiber or resumes one
/// runs code of the program (`#[runs_script]`).
pub fn mayRunScript(c: *cy.Chunk, expr: *ir.Expr) bool {
    return switch (expr.code) {
        .local, .captured, .global, .const8, .const16, .const32, .const64, .truev, .falsev, .voidv, .undef,
        .func, .func_ptr, .string, .init_zero => false,
        .address_of => mayRunScript(c, expr.cast(.address_of).expr),
        .deref => mayRunScript(c, expr.cast(.deref).expr),
        .field => mayRunScript(c, expr.cast(.field).rec),
        .retain => mayRunScript(c, expr.cast(.retain).expr),
        .bitcast => mayRunScript(c, expr.cast(.bitcast).expr),
        .cast => mayRunScript(c, expr.cast(.cast).expr),
        inline .sext, .zext, .f2i, .i2f, .fabs, .fneg, .neg, .not => |code| mayRunScript(c, expr.cast(code).expr),
        .cmp => mayRunScript(c, expr.cast(.cmp).left) or mayRunScript(c, expr.cast(.cmp).right),
        inline .fadd, .fsub, .fmod, .fmul, .fdiv, .asr, .lsr, .lsl, .xor, .or_op, .and_op, .add, .sub, .imul, .mul, .idiv,
        .div, .imod, .mod => |code| mayRunScript(c, expr.cast(code).left) or mayRunScript(c, expr.cast(code).right),
        .call => {
            const call = expr.cast(.call);
            const func = call.func;
            if (func.type == .userLambda or func.instance != null) return true;
            const decl = func.decl orelse return true;
            if (!c.compiler.chunks.items[decl.src()].is_builtin) return true;
            if (cy.sema_call.funcRunsScript(func) or cy.sema_call.instanceRunsScript(func)) return true;
            for (call.args[0..call.numArgs]) |arg| {
                if (mayRunScript(c, arg)) return true;
            }
            return false;
        },
        else => true,
    };
}

/// Reports an argument that can run code of the program when the receiver `rec` is a borrow that a call on a taken
/// global returned (`G.get_or_put(k, v)`, `restoreGlobal`). The borrow points into the memory of the global from before
/// the arguments. An argument that calls a function could change the global and move that memory
/// (`G.get_or_put(k, v).append(f())`).
pub fn checkGlobalTakeResArgs(c: *cy.Chunk, rec: *ir.Expr, args: []const *ir.Expr, nodes: []const *ast.Node) !void {
    var cur = rec;
    while (true) {
        switch (cur.code) {
            .address_of => cur = cur.cast(.address_of).expr,
            .deref => cur = cur.cast(.deref).expr,
            .field => cur = cur.cast(.field).rec,
            else => break,
        }
    }
    if (cur.code != .local) return;
    if (!cy.sema_borrow.borrowsIntoGlobalBuffer(c, cur)) return;
    for (args, nodes[1..]) |arg, arg_n| {
        if (!mayRunScript(c, arg)) continue;
        return c.reportErrorFmt("`{}` borrows into a list or a map that a global holds, but this argument can run code that changes the global and moves what the borrow points to. Read the argument into a local first.", &.{v(c.nodeString(nodes[0]))}, arg_n);
    }
}

/// The address of the place that `take` took.
fn takeAddr(c: *cy.Chunk, take: GlobalTake, node: *ast.Node) !*ir.Expr {
    if (take.place_addr) |addr| return addr;
    return (try sema_expr.semaLocal(c, take.ptr, node)).ir;
}

/// Runs the call `res` that took a place (`takeGlobal`) and moves the value back. The result of the call is kept in a
/// hidden local, so the place holds its value again when the result is used.
pub fn restoreGlobal(c: *cy.Chunk, take: GlobalTake, res: sema.ExprResult, node: *ast.Node) !sema.ExprResult {
    if (!take.done) {
        // The hidden local would hold the empty value, and the call would change that.
        return c.reportError("This call cannot change a global in place. Change a local and assign it to the global.", node);
    }
    var out: sema.ExprResult = undefined;
    if (res.resType == .ct_value) {
        out = res;
    } else if (res.type.id() == bt.Void or res.type.id() == bt.Never) {
        _ = try c.ir.pushStmt(.discard, node, .{ .expr = res.ir });
        out = sema.ExprResult.initVoid(c.sema.void_t);
    } else {
        const tmp = try sema_local.declareHiddenLocal(c, "_res", res.type, res, node);
        c.varStack.items[tmp.id].lifetime = .initTemp();
        if (res.type.info.borrow_only) {
            try c.global_take_res.append(c.alloc, @ptrCast(c.varStack.items[tmp.id].inner.local.declIrStart));
        }
        out = try sema_expr.semaLocal(c, tmp.id, node);
    }
    if (take.check) try checkTakenEmpty(c, take, node);
    // Destruct the empty value, then move the taken value back.
    const read = try c.ir.newExpr(.deref, take.type, node, .{ .expr = try takeAddr(c, take, node) });
    const cur = try sema_local.declareHiddenLocal(c, "_temp", take.type, sema.ExprResult.init(read, take.type), node);
    try sema_local.semaDestructLocal(c, &c.varStack.items[cur.id], node);
    c.varStack.items[cur.id].type = .dead;
    const taken = try sema_expr.semaLocal(c, take.local, node);
    _ = try c.ir.pushStmt(.set_deref, node, .{ .ptr = try takeAddr(c, take, node), .right = taken.ir });
    c.varStack.items[take.local].type = .dead;
    if (take.mark) |id| {
        if (c.varStack.items[id].type == .local) {
            try sema_local.semaDestructLocal(c, &c.varStack.items[id], node);
            c.varStack.items[id].type = .dead;
        }
    }
    return out;
}

/// Panics when the place that `take` left empty holds elements after the call: they would be lost. Only for a builtin
/// list or map: a `len` of a type of the program can mean something else.
fn checkTakenEmpty(c: *cy.Chunk, take: GlobalTake, node: *ast.Node) !void {
    if (!take.type.sym().head.getRootChunk().is_builtin) return;
    const sym = (try c.accessResolvedSym(take.type, "len", node)) orelse (try c.accessResolvedSym(take.type, "size", node)) orelse return;
    if (sym.type != .func) return;
    const place = try c.ir.newExpr(.deref, take.type, node, .{ .expr = try takeAddr(c, take, node) });
    var rec = sema.ExprResult.init(place, take.type);
    rec.addressable = true;
    const borrow_t = try sema.getBorrowType(c, take.type);
    const arg = try sema_expr.semaAddressOf(c, rec, borrow_t, node);
    const n = try cy.sema_call.semaCallFuncSym1(c, sym.cast(.func), node, arg, node);
    if (n.type.id() != bt.I64) return;
    const what = try cy.sema_lit.semaString(c, c.nodeString(take.rec), node);
    const args = try c.ir.allocArray(*ir.Expr, 2);
    args[0] = n.ir;
    args[1] = what.ir;
    const call = try cy.sema_call.sema_call_ir(c, c.sema.taken_check_fn, args, node);
    _ = try c.ir.pushStmt(.discard, node, .{ .expr = call.ir });
}
