const std = @import("std");
const cy = @import("cyber.zig");
const ir = cy.ir;
const fmt = cy.fmt;
const v = fmt.v;
const ast = cy.ast;
const Sym = cy.Sym;
const sema = cy.sema;
const sema_access = cy.sema_access;
const sema_move = cy.sema_move;
const sema_local = cy.sema_local;
const sema_expr = cy.sema_expr;

/// The local that owns the value an expression borrows from. Borrow locals are followed to their owner,
/// so `r := &a; x := r` and `&r.field` all resolve to `a`.
pub fn borrowOwner(c: *cy.Chunk, expr: sema.ExprResult) ?sema.LocalId {
    const parent = expr.recParentLocal() orelse return null;
    const owner = borrowOwnerOf(c, parent);
    // The hidden local of `g, n = &G, 1` ends with the statement: `g` has no owner, like `g = &G` (N-58).
    if (cy.sema_assign.isOwnerlessMultiTemp(c, owner)) return null;
    return owner;
}

/// Whether the borrow `expr` is read out of the borrow that `local` holds (`idi(r)`, `r[0..1]` for `r`), before the
/// local is given it (N-370).
pub fn derivesFromLocal(c: *cy.Chunk, expr: sema.ExprResult, local: sema.LocalId) bool {
    var cur = expr.recParentLocal() orelse return false;
    var n: usize = 0;
    while (n < 64) : (n += 1) {
        if (cur == local) return true;
        if (cur >= c.varStack.items.len) return false;
        cur = c.varStack.items[cur].parent_local;
        if (cur == cy.NullId) return false;
    }
    return false;
}

pub fn borrowOwnerOf(c: *cy.Chunk, local: sema.LocalId) sema.LocalId {
    var owner = local;
    while (c.varStack.items[owner].parent_local != cy.NullId) {
        owner = c.varStack.items[owner].parent_local;
    }
    return owner;
}

/// Returns the template instance whose declaration or body is being checked, or null. The resolve contexts are searched
/// first, from the innermost outward, and then the procs. A lambda in a body belongs to no instance, so the procs
/// around it are searched too.
pub fn bodyInstance(c: *cy.Chunk) ?*cy.Instance {
    var j = c.resolve_stack.items.len;
    while (j > 0) {
        j -= 1;
        const ctx = c.resolve_stack.items[j];
        switch (ctx.type) {
            .chunk => {},
            .func => if (cy.compiler.ownerInstance(ctx.data.func)) |inst| return inst,
            .sym => {
                var cur: ?*cy.Sym = ctx.data.sym;
                while (cur) |sym| : (cur = sym.parent) {
                    if (sym.instance()) |inst| return inst;
                }
            },
        }
    }
    var i = c.semaProcs.items.len;
    while (i > 0) {
        i -= 1;
        const func = c.semaProcs.items[i].func orelse continue;
        if (cy.compiler.ownerInstance(func)) |inst| return inst;
    }
    return null;
}

/// Returns the one of two borrow owners that goes out of scope first. A value that borrows from both (a borrow
/// container literal, a pinned closure) lives only as long as that owner. Of two locals of one block, the one declared
/// later goes first (a body local before a parameter).
pub fn shorterOwner(c: *cy.Chunk, cur: ?sema.LocalId, next: ?sema.LocalId) ?sema.LocalId {
    const b = next orelse return cur;
    const a = cur orelse return b;
    const la = c.varStack.items[a].lifetime;
    const lb = c.varStack.items[b].lifetime;
    if (la.kind == .temp) return a;
    if (lb.kind == .temp) return b;
    if (lb.kind == .block and (la.kind != .block or lb.block_depth > la.block_depth)) return b;
    if (lb.kind == .block and la.kind == .block and lb.block_depth == la.block_depth and b > a) return b;
    return a;
}

/// Checks that the value `expr` that a `scope` function returns borrows only from the `scope` parameter. The value is a
/// borrow or holds one (`?&T`, `!&T`, a borrow container). Every owner of the value counts:
/// - the owner of the result
/// - the other owners that the branches of the expression note from `pending_start` on (`if c: &p[0] else &y`)
/// - the loans of a returned local
pub fn checkReturnOwners(c: *cy.Chunk, expr: sema.ExprResult, pending_start: usize, node: *ast.Node) !void {
    if (!expr.type.info.borrow_only) return;
    const proc = c.proc();
    // The main block has no function, and a lambda whose return type is being inferred from this expression
    // (`fn() => borrow`) has no signature yet. Neither has a `scope` parameter to check against.
    const func = proc.func orelse return;
    if (!func.isResolved()) return;
    const idx = func.sig.scope_param_idx;
    if (idx == cy.NullU8) return;
    const param: sema.LocalId = @intCast(proc.varStart + idx);
    try cy.sema_alias.noteScopeReturn(c, func, param, expr.ir);

    if (borrowOwner(c, expr)) |owner| {
        if (!isScopeOwner(proc, owner, param)) return reportReturnOwner(c, param, node);
    } else if (isBorrowType(expr.type)) {
        return c.reportError("Cannot tell which value the returned borrow points into.", node);
    }
    // The value must not point into a local of the function. It does so when it is a borrow of a place in a local
    // (`&w.x`, also of a parameter that is passed by value), or when a local container holds such a borrow
    // (`h := H{b: &w.x}`, `placeStart`).
    if (pointsIntoFrame(c, expr) or hasPlaces(c, returnPlaceStart(c, expr))) return reportReturnOwner(c, param, node);
    // The loans of a local that the value copies or is read out of, and of the containers it was read through.
    if (copySource(c, expr)) |from| {
        var cur = from;
        var depth: usize = 0;
        while (cur < c.varStack.items.len and depth < 16) : (depth += 1) {
            for (c.borrow_loans.items) |loan| {
                if (loan.local != cur) continue;
                if (!isScopeOwner(proc, borrowOwnerOf(c, loan.owner), param)) return reportReturnOwner(c, param, node);
            }
            cur = c.varStack.items[cur].borrow_via;
        }
    }
    for (c.borrow_pending.items[pending_start..]) |p| {
        if (p.owner >= c.varStack.items.len) continue;
        if (p.place or !isScopeOwner(proc, borrowOwnerOf(c, p.owner), param)) return reportReturnOwner(c, param, node);
    }
    try cy.sema_alias.checkReturnHops(c, expr, pending_start, param, node);
}

/// Whether `owner` is the `scope` parameter `param`, or `self` of a default method, which views the receiver
/// (`sema.Proc.default_self`).
fn isScopeOwner(proc: *sema.Proc, owner: sema.LocalId, param: sema.LocalId) bool {
    return owner == param or (proc.default_self != cy.NullId and owner == proc.default_self);
}

/// `placeStart` for a returned value that is not a borrow of a place in a local (`pointsIntoFrame`). When a `scope`
/// call takes a local by value (`self[a..b]` of `scope Span`), its result points where the borrows of the local point.
fn returnPlaceStart(c: *cy.Chunk, expr: sema.ExprResult) ?sema.LocalId {
    const from = expr.recParentLocal() orelse return null;
    if (expr.resType == .value_local or copyOutOf(c, expr) != null or isBorrowLocal(c, from)) return placeStart(c, expr);
    return if (localPlaceFree(c, from)) null else from;
}

/// Whether the chain of `checkPlaces` from `start` has a local that a value can point into.
fn hasPlaces(c: *cy.Chunk, start: ?sema.LocalId) bool {
    var cur = start orelse return false;
    var depth: usize = 0;
    while (cur < c.varStack.items.len and depth < 16) : (depth += 1) {
        if (!isBorrowLocal(c, cur)) return true;
        cur = c.varStack.items[cur].borrow_via;
    }
    return false;
}

/// Returns the list, the map or the option that `expr` borrows a part of, when it is in the memory of a local: `rs` of
/// `&rs[0][1]` and `rs[0].span()`, `w.xs` of `&w.xs[0]`. The local frees that part when it goes out of scope (N-172).
/// Null when the container is behind a borrow, a pointer or a reference.
pub fn pointsIntoElems(c: *cy.Chunk, expr: *ir.Expr) ?*ir.Expr {
    var cur = expr;
    var container: ?*ir.Expr = null;
    // Outside of a `&`, a path reads a borrow that is stored in the container (`o.?` of `o ?&int`).
    var in_place = false;
    while (true) {
        switch (cur.code) {
            .field, .unwrap_nz, .deref, .local => if (!in_place) return null,
            else => {},
        }
        switch (cur.code) {
            .address_of => {
                in_place = true;
                cur = cur.cast(.address_of).expr;
            },
            .lift => cur = cur.cast(.lift).child,
            .field => {
                cur = cur.cast(.field).rec;
                switch (cur.type.kind()) {
                    .pointer, .borrow, .ex_borrow, .borrow_trait => return null,
                    else => {},
                }
            },
            .unwrap_nz => cur = cur.cast(.unwrap_nz).option,
            .deref => {
                const inner = cur.cast(.deref).expr;
                if (inner.code == .unwrap_addr) {
                    const choice = inner.cast(.unwrap_addr).choice;
                    if (choice.code != .address_of) return null;
                    cur = choice.cast(.address_of).expr;
                    container = cur;
                    continue;
                }
                if (inner.code != .call) return null;
                const call = inner.cast(.call);
                if (call.numArgs == 0 or call.args[0].code != .address_of or !cy.sema_alias.builtinIndex(c, call.func)) return null;
                cur = call.args[0].cast(.address_of).expr;
                // The elements of a span are not its own.
                if (cur.type.info.borrow_only) return null;
                container = cur;
            },
            .call => {
                // The result of a `scope` call borrows what its argument does (`rs[0].span()`).
                const call = cur.cast(.call);
                const idx = call.func.sig.scope_param_idx;
                if (idx == cy.NullU8 or idx >= call.numArgs) return null;
                cur = call.args[idx];
                in_place = false;
                if (!isBorrowType(cur.type)) return null;
            },
            .local => {
                if (container == null) return null;
                return switch (cur.type.kind()) {
                    .pointer, .borrow, .ex_borrow, .borrow_trait => null,
                    else => container,
                };
            },
            else => return null,
        }
    }
}

/// Whether `expr` is a borrow of a place in the memory of a local itself (`&w.x`, `&h` of a parameter `h H`), not
/// behind a borrow, a pointer or a reference that the local holds.
pub fn pointsIntoFrame(c: *cy.Chunk, expr: sema.ExprResult) bool {
    if (expr.resType == .value_local or copyOutOf(c, expr) != null) return false;
    var cur = expr.ir;
    while (true) {
        switch (cur.code) {
            .address_of => cur = cur.cast(.address_of).expr,
            .field => {
                cur = cur.cast(.field).rec;
                switch (cur.type.kind()) {
                    .pointer, .borrow, .ex_borrow => return false,
                    else => {},
                }
            },
            .call => {
                const call = cur.cast(.call);
                const idx = call.func.sig.scope_param_idx;
                if (idx == cy.NullU8 or idx >= call.numArgs) return false;
                cur = call.args[idx];
                // A `scope` argument that is passed by value (`self[a..b]` of `scope Span`) is a copy: the result
                // points where its borrows point.
                switch (cur.type.kind()) {
                    .borrow, .ex_borrow => {},
                    else => return false,
                }
            },
            .local => {
                const id = expr.recParentLocal() orelse return false;
                const local = c.varStack.items[id];
                if (local.type != .local or local.inner.local.id != cur.cast(.local).id) return false;
                return switch (local.decl_t.kind()) {
                    .pointer, .borrow, .ex_borrow => false,
                    else => !local.decl_t.isRefPointer(),
                };
            },
            else => return false,
        }
    }
}

fn reportReturnOwner(c: *cy.Chunk, param: sema.LocalId, node: *ast.Node) anyerror {
    var param_name = c.varStack.items[param].name();
    // The receiver of a default method, which its body names `self`.
    if (std.mem.eql(u8, param_name, "$self")) param_name = "self";
    return c.reportErrorFmt("The returned borrow must point to what the `scope` parameter `{}` borrows.", &.{v(param_name)}, node);
}

/// Notes the owner of a borrow that becomes a part of a value (a field of a literal, a branch of an `if` expression, a
/// capture), for the local that the value is bound to in this statement.
pub fn noteBorrowOwner(c: *cy.Chunk, owner: ?sema.LocalId, ex: bool) !void {
    const o = owner orelse return;
    try c.borrow_pending.append(c.alloc, .{ .owner = o, .ex = ex });
}

/// Notes that a part of the value borrows through `ref`, a reference other than the `scope` parameter
/// (`sema_alias.valueDeep`).
fn noteDeep(c: *cy.Chunk, ref: ?*ir.Expr) !void {
    const r = ref orelse return;
    try c.borrow_pending.append(c.alloc, .{ .owner = cy.NullId, .ex = false, .deep = r });
}

/// Returns the first reference other than the `scope` parameter that a part of the value borrows through, among the
/// parts that the statement notes from `start` on (`noteDeep`).
pub fn pendingDeep(c: *cy.Chunk, start: usize) ?*ir.Expr {
    for (c.borrow_pending.items[@min(start, c.borrow_pending.items.len)..]) |p| {
        if (p.deep) |ref| return ref;
    }
    return null;
}

/// `noteBorrowOwner` for the part `arg` of a value. A copy of a value that holds borrows (`h`, `h.b`) also notes the
/// other owners that it lends from. A part that can point into a local that holds borrows itself also notes that local
/// as a place (`BorrowOwner.place`).
pub fn noteBorrowValue(c: *cy.Chunk, arg: sema.ExprResult) !void {
    try noteBorrowOwner(c, borrowOwner(c, arg), arg.type.info.ex_borrow);
    try noteDeep(c, cy.sema_alias.valueDeep(c, arg));
    if (!valuePlaceFree(c, arg)) {
        const copy = arg.resType == .value_local or copyOutOf(c, arg) != null;
        try c.borrow_pending.append(c.alloc, .{
            .owner = arg.recParentLocal().?,
            .ex = false,
            .place = true,
            .place_copy = copy,
        });
    }
    if (copySource(c, arg)) |from| try noteCopyLoans(c, from);
}

/// `noteBorrowValue` for a copy of the local `local` (a capture of a pinned closure).
pub fn noteBorrowLocal(c: *cy.Chunk, local: sema.LocalId, node: *ast.Node) !void {
    const l = c.varStack.items[local];
    if (l.parent_local == cy.NullId) return;
    try noteBorrowOwner(c, borrowOwnerOf(c, local), l.decl_t.info.ex_borrow);
    if (l.borrow_deep) {
        // For a message, a read of the local.
        try noteDeep(c, try c.ir.newExpr(.local, l.decl_t, node, .{ .id = l.inner.local.id }));
    }
    if (!localPlaceFree(c, local)) {
        try c.borrow_pending.append(c.alloc, .{ .owner = local, .ex = false, .place = true, .place_copy = true });
    }
    try noteCopyLoans(c, local);
}

/// Notes the other owners that a copy read from `from` keeps borrowed (`copyBorrowLoans`).
fn noteCopyLoans(c: *cy.Chunk, from: sema.LocalId) !void {
    var cur = from;
    var depth: usize = 0;
    while (cur < c.varStack.items.len and depth < 16) : (depth += 1) {
        const len = c.borrow_loans.items.len;
        var i: usize = 0;
        while (i < len) : (i += 1) {
            const loan = c.borrow_loans.items[i];
            if (loan.local != cur) continue;
            try c.borrow_pending.append(c.alloc, .{ .owner = loan.owner, .ex = loan.ex });
        }
        cur = c.varStack.items[cur].borrow_via;
    }
}

/// Whether one of the parts of the value that the statement builds can point into a local that holds borrows itself
/// (`noteBorrowValue`).
fn pendingHasPlace(c: *cy.Chunk) bool {
    for (c.borrow_pending.items[c.borrow_pending_start..]) |p| {
        if (p.place) return true;
    }
    return false;
}

/// Returns the local that a copy of a borrow value is read out of: `h` of `h.b`, `h.inner.b`, `xs[i]` and `pp.*`. The
/// value is read from memory that the local reaches (also through a `scope` result such as `@index_addr`). So it points
/// where the borrows that are stored there point, not into the local. Null for any other value, such as:
/// - a borrow of a place (`&h.b`)
/// - a `scope` call that gives a borrow (`h.get()`, which can point into `h`)
/// - a copy of the whole local
pub fn copyOutOf(c: *cy.Chunk, expr: sema.ExprResult) ?sema.LocalId {
    if (expr.resType == .value_local or !expr.type.info.borrow_only) return null;
    switch (expr.ir.code) {
        .field, .deref => {},
        else => return null,
    }
    const from = expr.recParentLocal() orelse return null;
    var cur = expr.ir;
    while (true) {
        switch (cur.code) {
            .field => cur = cur.cast(.field).rec,
            .deref => cur = cur.cast(.deref).expr,
            .address_of => cur = cur.cast(.address_of).expr,
            .call => {
                const call = cur.cast(.call);
                const idx = call.func.sig.scope_param_idx;
                if (idx == cy.NullU8 or idx >= call.numArgs) return null;
                cur = call.args[idx];
            },
            .local => {
                // A capture of a `switch` or an unwrap reads a hidden local, and names the local of the control.
                const local = c.varStack.items[from];
                if (local.type != .local or local.inner.local.id != cur.cast(.local).id) return null;
                return from;
            },
            else => return null,
        }
    }
}

/// The local whose value `expr` copies, or that `expr` reads a copy of a borrow out of (`copyOutOf`).
fn copySource(c: *cy.Chunk, expr: sema.ExprResult) ?sema.LocalId {
    if (expr.resType == .value_local) return expr.data.value_local;
    return copyOutOf(c, expr);
}

/// `copyOutOf` for a local that is a borrow container and points only into its owners (`localPlaceFree`). A copy that
/// is read out of the container borrows the owners of the container, so it can outlive the container. Null for a copy
/// that is read through a borrow (`hr.b` of `hr := &h`), which already borrows the owner of `hr`.
fn copyOutOfContainer(c: *cy.Chunk, expr: sema.ExprResult) ?sema.LocalId {
    if (expr.type.info.ex_borrow) return null;
    const from = copyOutOf(c, expr) orelse return null;
    if (isBorrowLocal(c, from) or c.varStack.items[from].parent_local == cy.NullId) return null;
    if (!localPlaceFree(c, from)) return null;
    return from;
}

/// Whether `expr` is a shared copy of a borrow that is read out of memory through a borrow local (`hr.b` of
/// `hr := &h`, `copyOutOf`).
fn copyThroughBorrow(c: *cy.Chunk, expr: sema.ExprResult) bool {
    if (expr.type.info.ex_borrow) return false;
    const from = copyOutOf(c, expr) orelse return false;
    return isBorrowLocal(c, from);
}

/// Whether the borrows that the local holds point only into the owners that it borrows (`Local.parent_local` and its
/// `BorrowLoan`s), not into a local that holds borrows itself.
fn localPlaceFree(c: *cy.Chunk, local: sema.LocalId) bool {
    const l = c.varStack.items[local];
    return !l.borrow_places and l.borrow_via == cy.NullId;
}

/// Whether the borrows that the value `expr` holds point only into its owners: `borrowOwner` and the other owners
/// that a copy keeps borrowed. A borrow of a place in a local that holds borrows (`&h.x`, `h.get()`) points into
/// that local. The parts of a value that the statement builds are noted apart (`pendingHasPlace`).
pub fn valuePlaceFree(c: *cy.Chunk, expr: sema.ExprResult) bool {
    const from = expr.recParentLocal() orelse return true;
    if (copyThroughBorrow(c, expr)) {
        // A copy that is read through a borrow (`hr.b` of `hr := &h`) points where the borrows in the container `h`
        // point.
        return copyOutStart(c, from, false) == null;
    }
    if (expr.resType == .value_local or copyOutOf(c, expr) != null) return localPlaceFree(c, from);
    if (isBorrowLocal(c, from)) return localPlaceFree(c, from);
    return c.varStack.items[from].parent_local == cy.NullId;
}

/// Joins the owner of `res`, the value of one branch, with the owner `cur` of the branches before it. The branches are
/// those of an `if` or `switch` expression, or the two sides of `?else` and `!else`. Returns the owner that goes out of
/// scope first, because the result lives only as long as that owner. The other owners are loans of the local that the
/// result is bound to.
pub fn joinBranchOwner(c: *cy.Chunk, cur: ?sema.LocalId, res: sema.ExprResult) !?sema.LocalId {
    if (!res.type.info.borrow_only) return cur;
    const owner = borrowOwner(c, res);
    try noteBorrowValue(c, res);
    try cy.sema_alias.noteBranchValue(c, res);
    return shorterOwner(c, cur, owner);
}

/// `joinBranchOwner` for the value of a branch whose locals start at `branch_var_start` and end with the branch (the
/// two sides of an `if` expression, the default of `?else` and `!else`). A borrow of such a local would dangle, so it
/// is an error. The local can be the vector of a literal (`if (c) {1, 2} else {3}` for `[&]int`) or a temporary
/// (`if (c) [2]int{1, 2}[..] else ...`).
pub fn joinBranchBodyOwner(c: *cy.Chunk, cur: ?sema.LocalId, res: sema.ExprResult, branch_var_start: usize, node: *ast.Node) !?sema.LocalId {
    if (res.type.info.borrow_only) {
        if (borrowOwner(c, res)) |owner| {
            if (owner >= branch_var_start) {
                return c.reportError("The value of a branch cannot borrow from a temporary value of the branch. Keep the value in a local before the expression.", node);
            }
        }
    }
    return joinBranchOwner(c, cur, res);
}

/// `joinBranchOwner` for the body of a `switch` case. A borrow of a local of the case (`case .one |v| => &v`) ends
/// with the case, so the result cannot hold it.
pub fn joinCaseOwner(c: *cy.Chunk, cur: ?sema.LocalId, res: sema.ExprResult, case_var_start: usize, node: *ast.Node) !?sema.LocalId {
    if (res.type.info.borrow_only) {
        if (borrowOwner(c, res)) |owner| {
            if (owner >= case_var_start) {
                const name = c.varStack.items[owner].name();
                return c.reportErrorFmt("The result of `switch` cannot outlive `{}`.", &.{v(name)}, node);
            }
        }
    }
    return joinBranchOwner(c, cur, res);
}

/// Records that the capture `var_idx` of a `switch` case holds the borrow `init` (the payload of the control or a
/// borrow of it) until the case ends. The borrow owners that the branches of the `switch` note before it are kept.
pub fn bindCaptureLocal(c: *cy.Chunk, var_idx: sema.LocalId, init: sema.ExprResult) !void {
    const saved_start = c.borrow_pending_start;
    c.borrow_pending_start = @intCast(c.borrow_pending.items.len);
    defer c.borrow_pending_start = saved_start;
    try bindBorrowLocal(c, var_idx, init);
}

pub const HeldOwner = struct {
    owner: sema.LocalId,
    ex: bool,
    /// The field of the owner that the borrow points into (`Local.borrow_field`). A loan counts for the whole owner.
    field: u16 = sema.borrow_field_whole,
};

/// The owners that the borrows of `local` are counted on: its `parent_local` and its loans.
pub fn heldOwners(c: *cy.Chunk, local: sema.LocalId) !std.ArrayListUnmanaged(HeldOwner) {
    var out: std.ArrayListUnmanaged(HeldOwner) = .empty;
    errdefer out.deinit(c.alloc);
    const l = c.varStack.items[local];
    if (l.parent_local != cy.NullId) {
        try out.append(c.alloc, .{ .owner = l.parent_local, .ex = l.ex_borrow, .field = l.borrow_field });
    }
    for (c.borrow_loans.items) |loan| {
        if (loan.local == local) try out.append(c.alloc, .{ .owner = loan.owner, .ex = loan.ex });
    }
    return out;
}

/// Whether a borrow in `before` covers the borrow `o` of the same owner. It must be exclusive when `o` is, and it must
/// be of the same field, of the whole owner or of an unknown field.
fn heldBefore(before: []const HeldOwner, o: HeldOwner) bool {
    for (before) |b| {
        if (b.owner != o.owner or (o.ex and !b.ex)) continue;
        if (b.field >= sema.borrow_field_whole or b.field == o.field) return true;
    }
    return false;
}

/// Reports a borrow that the local `id` gains in a loop body when the next iteration could use it unseen. The checker
/// goes through a loop body once, with the borrows that the locals hold when the loop begins. A local declared before
/// the loop can get a borrow of another owner (or another field of one) in the body (`t = &s2[0]`). It then holds that
/// borrow when the next iteration begins, which the pass does not see (N-46). So a borrow that the local did not hold
/// before the statement (`before`, `heldOwners`) is an error in two cases:
/// - A loop around the statement names the local again (`loopNamesAgain`). A statement before the assignment could read
///   the borrow, or copy it to a local that the checker thinks borrows the old owner (`q = t`).
/// - The loop names the new owner outside the assignment (`loopNamesOwner`). A statement before the assignment could
///   change the owner while the local borrows it (`if i == 1: s2 = {...}`). The exception is an owner that a hidden
///   local of the loop statement, or of one around it, borrows (`_iterable` of `for ys |&y|`): it cannot change in the
///   loop.
/// `written` is the local that the statement names when it differs from `id` (`hr.b = &s` stores into the container
/// that `hr` points into).
pub fn checkLoopOwners(c: *cy.Chunk, id: sema.LocalId, written: sema.LocalId, before: []const HeldOwner, node: *ast.Node) !void {
    const start = c.proc().block_start;
    const loop = c.loopBlock(start) orelse return;
    if (id >= c.semaBlocks.items[loop].varStart) return;
    var held = try heldOwners(c, id);
    defer held.deinit(c.alloc);
    // Checks every owner that the statement gave (`prev = if (c) x else &d[0]`), so that one that the loop may carry
    // does not hide another.
    for (held.items) |o| {
        if (heldBefore(before, o)) continue;
        try checkLoopOwner(c, id, written, o.owner, start, loop, node);
    }
}

fn checkLoopOwner(c: *cy.Chunk, id: sema.LocalId, written: sema.LocalId, gained: sema.LocalId, start: usize, loop: usize, node: *ast.Node) !void {
    var i = c.semaBlocks.items.len;
    while (i > start) {
        i -= 1;
        const b = c.semaBlocks.items[i];
        if (!b.loop or id >= b.varStart) continue;
        // A `break` right after the assignment leaves the innermost loop before its next iteration
        // (`hit = &xs[i]` then `break`). A loop around it still goes on.
        if (i == loop and followedByBreak(c, node)) continue;
        const name = c.varStack.items[id].name();
        const owner_name = c.varStack.items[gained].name();
        if (try loopNamesAgain(c, b.node, id, written) and !try loopKeepsHeldBorrow(c, b, id, written, gained)) {
            return c.reportErrorFmt("`{}` gets a borrow of `{}` in this loop that it did not hold when the loop began, and the loop uses `{}` again. The next iteration would use that borrow before the checker sees it. Declare `{}` in the loop, or keep an index or a reference (`^T`) instead.", &.{v(name), v(owner_name), v(name), v(name)}, node);
        }
        if (!heldByHidden(c, gained, b.varStart) and try loopNamesOwner(c, b.node, gained, node)) {
            return c.reportErrorFmt("`{}` gets a borrow of `{}` in this loop that it did not hold when the loop began, and the loop names `{}` elsewhere. The next iteration could change `{}` before the checker sees the borrow. Declare `{}` in the loop, or keep an index or a reference (`^T`) instead.", &.{v(name), v(owner_name), v(owner_name), v(owner_name), v(name)}, node);
        }
    }
}

/// Whether the statement at `node` is followed, in the same block, by a plain `break` statement: the next line of code
/// has the indentation of the statement's line and is `break`.
fn followedByBreak(c: *cy.Chunk, node: *ast.Node) bool {
    const src = c.compiler.chunks.items[node.src()].src;
    const start = node.pos();
    const end = node.end();
    if (start == cy.NullId or end == cy.NullId or start > end or end > src.len) return false;
    var line_start = start;
    while (line_start > 0 and src[line_start - 1] != '\n') line_start -= 1;
    var indent: usize = 0;
    while (line_start + indent < src.len and (src[line_start + indent] == ' ' or src[line_start + indent] == '\t')) indent += 1;
    var pos = end;
    while (pos < src.len and src[pos] != '\n') pos += 1;
    while (pos < src.len) {
        pos += 1;
        const ls = pos;
        while (pos < src.len and src[pos] != '\n') pos += 1;
        const line = std.mem.trimEnd(u8, src[ls..pos], " \t\r");
        const code = std.mem.trimStart(u8, line, " \t");
        // Blank lines and comments.
        if (code.len == 0 or std.mem.startsWith(u8, code, "--")) continue;
        if (line.len - code.len != indent) return false;
        if (!std.mem.startsWith(u8, code, "break")) return false;
        const rest = std.mem.trimStart(u8, code["break".len..], " \t");
        return rest.len == 0 or std.mem.startsWith(u8, rest, "--");
    }
    return false;
}

/// Whether the borrow of `gained` that `id` gets in the loop `b` can be carried to the next iteration
/// (`var prev ?&str = none; for xs |&x|: ...prev...; prev = x`). The single pass sees `id` without the borrow before
/// the assignment. That is safe when all of these hold:
/// - The iterable of a loop around the assignment (`_iterable`, `heldByHidden`) borrows `gained` for the whole loop, so
///   nothing in the loop changes or moves it.
/// - The loop names no other local declared before it that can hold a borrow, and nothing points into `id`
///   (`isPointedInto`). So no statement before the assignment passes the unseen borrow to a local that outlives the
///   iteration (`keep = prev`, `set(&&w, prev)`).
/// - In a `scope` function, `gained` is the `scope` parameter, the only owner that a returned borrow can have.
fn loopKeepsHeldBorrow(c: *cy.Chunk, b: sema.Block, id: sema.LocalId, written: sema.LocalId, gained: sema.LocalId) !bool {
    if (written != id) return false;
    // The target of a reference (`for p.* |&x|`) can be changed through another reference after the loop, which no
    // mark covers once the loop ends.
    const owner_t = c.varStack.items[gained].decl_t;
    if (owner_t.isPointer() or owner_t.isRefPointer()) return false;
    if (!heldByHidden(c, gained, b.varStart)) return false;
    if (isPointedInto(c, id)) return false;
    const proc = c.proc();
    if (proc.func) |func| {
        if (func.isResolved()) {
            const idx = func.sig.scope_param_idx;
            if (idx != cy.NullU8 and gained != proc.varStart + idx) return false;
        }
    }
    const text = (try loopText(c, b.node)) orelse return false;
    defer c.alloc.free(text);
    // A local declared after the iterable that borrows `gained` does not count, such as the capture `it` of the loop
    // around (`for it.tags` in `for p.items |&it|`). It ends with that loop, during which `gained` cannot change, so a
    // copy of the borrow in it does not outlive the loop. `gained` itself (`self` of `for self.items |&it|`) does not
    // count either: the loop borrows it, so it cannot take a borrow.
    const inner_start = firstHiddenHolder(c, gained, b.varStart);
    var k: usize = proc.varStart;
    while (k < b.varStart and k < c.varStack.items.len) : (k += 1) {
        if (k == id or k == gained or k > inner_start) continue;
        const l = c.varStack.items[k];
        if (l.type != .local or l.inner.local.hidden) continue;
        if (!l.decl_t.info.borrow_only) continue;
        if (countCodeNames(text, l.name()) > 0) return false;
    }
    return true;
}

/// The first hidden local declared before `var_start` that borrows `owner` (`heldByHidden`), or the end of the stack.
fn firstHiddenHolder(c: *cy.Chunk, owner: sema.LocalId, var_start: usize) usize {
    var k: usize = c.proc().varStart;
    while (k < var_start and k < c.varStack.items.len) : (k += 1) {
        const l = c.varStack.items[k];
        if (l.type == .local and l.inner.local.hidden and l.parent_local == owner) return k;
    }
    return c.varStack.items.len;
}

/// Whether a hidden local declared before `var_start` borrows `owner` (the iterable of a `for` loop around it).
fn heldByHidden(c: *cy.Chunk, owner: sema.LocalId, var_start: usize) bool {
    var k: usize = c.proc().varStart;
    while (k < var_start and k < c.varStack.items.len) : (k += 1) {
        const l = c.varStack.items[k];
        if (l.type != .local or !l.inner.local.hidden) continue;
        if (l.parent_local == owner) return true;
    }
    return false;
}

/// The source text of the loop statement `loop` with its comments and the literal parts of its strings blanked
/// (`codeText`), or null when it cannot be told.
fn loopText(c: *cy.Chunk, loop: *ast.Node) !?[]u8 {
    const src = c.compiler.chunks.items[loop.src()].src;
    const start = loop.pos();
    var end = loop.end();
    if (start == cy.NullId or end == cy.NullId or start > end or end > src.len) return null;
    while (end < src.len and src[end] != '\n') end += 1;
    const text = try c.alloc.dupe(u8, src[start..end]);
    codeText(text);
    return text;
}

/// Blanks the comments (`-- ...`) and the literal parts of the strings of `text` in place, so that a name in them does
/// not count. An interpolation (`%{x}`) stays.
pub fn codeText(text: []u8) void {
    var i: usize = 0;
    while (i < text.len) {
        const ch = text[i];
        if (ch == '-' and i + 1 < text.len and text[i + 1] == '-') {
            while (i < text.len and text[i] != '\n') : (i += 1) text[i] = ' ';
            continue;
        }
        if (ch == '`') {
            const triple = i + 2 < text.len and text[i + 1] == '`' and text[i + 2] == '`';
            const n: usize = if (triple) 3 else 1;
            i += n;
            while (i < text.len) {
                if (text[i] == '`' and (!triple or (i + 2 < text.len and text[i + 1] == '`' and text[i + 2] == '`'))) {
                    i += n;
                    break;
                }
                text[i] = ' ';
                i += 1;
            }
            continue;
        }
        if (ch == '\'' or ch == '"') {
            const triple = i + 2 < text.len and text[i + 1] == ch and text[i + 2] == ch;
            const n: usize = if (triple) 3 else 1;
            i += n;
            while (i < text.len) {
                if (text[i] == '\\') {
                    text[i] = ' ';
                    if (i + 1 < text.len) text[i + 1] = ' ';
                    i += 2;
                    continue;
                }
                if (text[i] == ch and (!triple or (i + 2 < text.len and text[i + 1] == ch and text[i + 2] == ch))) {
                    i += n;
                    break;
                }
                if (text[i] == '%' and i + 1 < text.len and text[i + 1] == '{') {
                    // Keep the interpolated expression up to its closing brace. A string in it is blanked like
                    // one outside (`'%{f('}')}'`), so that its braces do not end the expression.
                    i += 1;
                    var depth: usize = 0;
                    while (i < text.len) {
                        const ich = text[i];
                        if (ich == '\'' or ich == '"' or ich == '`') {
                            i = blankString(text, i);
                            continue;
                        }
                        if (ich == '{') depth += 1;
                        if (ich == '}') {
                            depth -= 1;
                            if (depth == 0) {
                                i += 1;
                                break;
                            }
                        }
                        if (ich == '\n') break;
                        i += 1;
                    }
                    continue;
                }
                if (!triple and text[i] == '\n') break;
                text[i] = ' ';
                i += 1;
            }
            continue;
        }
        i += 1;
    }
}

/// Blanks the single-line string that starts at `start` (a quote) inside an interpolation, and returns the index after
/// it. The interpolations of the string itself are kept.
fn blankString(text: []u8, start: usize) usize {
    const q = text[start];
    var i = start + 1;
    while (i < text.len and text[i] != '\n') {
        if (text[i] == '\\' and q != '`') {
            text[i] = ' ';
            if (i + 1 < text.len and text[i + 1] != '\n') text[i + 1] = ' ';
            i += 2;
            continue;
        }
        if (text[i] == q) return i + 1;
        if (q != '`' and text[i] == '%' and i + 1 < text.len and text[i + 1] == '{') {
            // Nested interpolations keep their code, up to the matching brace.
            var depth: usize = 0;
            i += 1;
            while (i < text.len and text[i] != '\n') : (i += 1) {
                if (text[i] == '{') depth += 1;
                if (text[i] == '}') {
                    depth -= 1;
                    if (depth == 0) {
                        i += 1;
                        break;
                    }
                }
            }
            continue;
        }
        text[i] = ' ';
        i += 1;
    }
    return i;
}

/// How many times the code `text` (`codeText`) names the local `name`. The field name of a literal (`P{hit: 1}`) does
/// not count.
fn countCodeNames(text: []const u8, name: []const u8) usize {
    var n: usize = 0;
    var pos: usize = 0;
    while (std.mem.indexOfPos(u8, text, pos, name)) |idx| {
        pos = idx + 1;
        const after = idx + name.len;
        if (after < text.len and sema_move.isIdentChar(text[after])) continue;
        if (idx > 0) {
            const prev = text[idx - 1];
            if (sema_move.isIdentChar(prev)) continue;
            if (prev == '.' and !(idx > 1 and text[idx - 2] == '.')) continue;
        }
        if (isLiteralFieldName(text, idx, after)) continue;
        n += 1;
    }
    return n;
}

/// Whether the word at `start..end` of `text` is followed by `:` (not `::` or `:=`) inside a `{...}` literal, right after
/// its `{` or a `,`. The condition of `if x:` in the body of a lambda inside a literal is not a field name.
fn isLiteralFieldName(text: []const u8, start: usize, end: usize) bool {
    var j = end;
    while (j < text.len and text[j] == ' ') j += 1;
    if (j >= text.len or text[j] != ':' or (j + 1 < text.len and (text[j + 1] == ':' or text[j + 1] == '='))) return false;
    var p = start;
    while (p > 0 and (text[p - 1] == ' ' or text[p - 1] == '\t' or text[p - 1] == '\n' or text[p - 1] == '\r')) p -= 1;
    if (p == 0 or (text[p - 1] != '{' and text[p - 1] != ',')) return false;
    var depth: usize = 0;
    var k = start;
    while (k > 0) {
        k -= 1;
        switch (text[k]) {
            ')', ']', '}' => depth += 1,
            '(', '[' => {
                if (depth == 0) return false;
                depth -= 1;
            },
            '{' => {
                if (depth == 0) return true;
                depth -= 1;
            },
            else => {},
        }
    }
    return false;
}

/// Whether the loop statement `loop` names the local `id` (or `written`) more than once, or another local points into
/// `id` (`isPointedInto`). Also true when this cannot be told.
fn loopNamesAgain(c: *cy.Chunk, loop: *ast.Node, id: sema.LocalId, written: sema.LocalId) !bool {
    if (isPointedInto(c, id)) return true;
    const text = (try loopText(c, loop)) orelse return true;
    defer c.alloc.free(text);
    var n = countCodeNames(text, c.varStack.items[id].name());
    if (written != id and written < c.varStack.items.len) {
        n += countCodeNames(text, c.varStack.items[written].name());
    }
    return n > 1;
}

/// Whether the loop statement `loop` names the local `owner` outside the expression `node` that gave the borrow. Also
/// true when this cannot be told.
fn loopNamesOwner(c: *cy.Chunk, loop: *ast.Node, owner: sema.LocalId, node: *ast.Node) !bool {
    const text = (try loopText(c, loop)) orelse return true;
    defer c.alloc.free(text);
    const base = loop.pos();
    const ns = node.pos();
    const ne = node.end();
    if (node.src() == loop.src() and ns != cy.NullId and ne != cy.NullId and ns >= base and ne >= ns and ne - base <= text.len) {
        @memset(text[ns - base .. ne - base], ' ');
    }
    return countCodeNames(text, c.varStack.items[owner].name()) > 0;
}

/// Counts the borrows of `local` on `owners` as loans (`heldOwners`).
pub fn addLoans(c: *cy.Chunk, local: sema.LocalId, owners: []const HeldOwner) !void {
    for (owners) |o| {
        if (o.owner >= c.varStack.items.len) continue;
        try addBorrowLoan(c, local, o.owner, o.ex);
    }
}

fn addBorrowLoan(c: *cy.Chunk, local: sema.LocalId, owner: sema.LocalId, ex: bool) !void {
    if (owner == local or c.varStack.items[local].parent_local == owner) return;
    for (c.borrow_loans.items) |loan| {
        if (loan.local == local and loan.owner == owner and (loan.ex or !ex)) return;
    }
    try c.borrow_loans.append(c.alloc, .{ .local = local, .owner = owner, .ex = ex });
    if (ex) {
        c.varStack.items[owner].active_ex_borrows += 1;
    } else {
        c.varStack.items[owner].active_borrows += 1;
    }
}

/// Forgets the loans of the locals from `var_start` on, which are removed without `unbindBorrowLocal` (the end of a
/// function, a failed match). An owner below `var_start` stays, so the loan is taken off its borrow count.
pub fn truncateBorrowLoans(c: *cy.Chunk, var_start: usize) void {
    var i: usize = 0;
    while (i < c.borrow_loans.items.len) {
        const loan = c.borrow_loans.items[i];
        if (loan.local < var_start) {
            i += 1;
            continue;
        }
        if (loan.owner < var_start) {
            const owner = &c.varStack.items[loan.owner];
            if (loan.ex) owner.active_ex_borrows -= 1 else owner.active_borrows -= 1;
        }
        _ = c.borrow_loans.swapRemove(i);
    }
    i = 0;
    while (i < c.borrow_place_targets.items.len) {
        if (c.borrow_place_targets.items[i].local >= var_start) {
            _ = c.borrow_place_targets.swapRemove(i);
        } else i += 1;
    }
}

fn dropBorrowLoans(c: *cy.Chunk, local: sema.LocalId) void {
    var i: usize = 0;
    while (i < c.borrow_loans.items.len) {
        const loan = c.borrow_loans.items[i];
        if (loan.local != local) {
            i += 1;
            continue;
        }
        const owner = &c.varStack.items[loan.owner];
        if (loan.ex) owner.active_ex_borrows -= 1 else owner.active_borrows -= 1;
        _ = c.borrow_loans.swapRemove(i);
    }
}

/// Records the borrow `right` that is stored in a field or an element of a local (`h.r = &&f`) as a loan of the value
/// that has the field. The loan lasts until that value goes out of scope.
pub fn addFieldBorrowLoan(c: *cy.Chunk, left: sema.ExprResult, right: sema.ExprResult) !void {
    if (!right.type.info.borrow_only) return;
    // A field keeps no borrow into a list that a global holds (`w.p = &G.xs[0]`), like a local (`checkBindBorrow`) and
    // a literal (`W{p: &G.xs[0]}`).
    if (borrowsIntoGlobalBuffer(c, right.ir)) return reportGlobalBufferBorrow(c, right.ir.node);
    const owner = borrowOwner(c, right) orelse {
        // A borrow of a global has no owner to count, but the place is marked while the local keeps it
        // (`setp(&&w, &G)` writes `&G` into `w.p`, N-53).
        var target = left.recParentLocal() orelse return;
        // Through a local borrow (`o := &&w; o.p = &G`, also `o := &&out.*`), the value that `o` points into keeps it.
        var hops: usize = 0;
        var unknown = false;
        while (isBorrowLocal(c, target) and !c.varStack.items[target].inner.local.isParam) : (hops += 1) {
            const l = c.varStack.items[target];
            const next = if (l.borrow_via != cy.NullId) l.borrow_via else l.parent_local;
            // A borrow whose source is not a local of the function (a parameter's target, `o := &&out.*`).
            if (next == cy.NullId or hops >= 16) {
                unknown = true;
                break;
            }
            target = next;
        }
        if (unknown or isBorrowLocal(c, target)) {
            // Through a borrow parameter (`out.p = &G` of `out &&WH`) the caller keeps the borrow, but sees no `&G` to
            // mark, as for `return &G` (N-53).
            const right_ir = cy.sema_assign.multiOrigIr(c, right);
            if (borrowsGlobalPlace(c, right_ir) and storesManagedGlobal(right_ir)) {
                const name = c.varStack.items[target].name();
                return c.reportErrorFmt("`{}` would keep a borrow of a global that manages memory for the caller, but the caller cannot check it. Take the borrow as an argument (`set(&&w, &G)`) instead.", &.{v(name)}, right_ir.node);
            }
            return;
        }
        return cy.sema_alias.keepLocalBorrow(c, target, cy.NullId, right.ir);
    };
    var target = left.recParentLocal() orelse return;
    const written = target;
    const root = c.varStack.items[target];
    if (root.parent_local != cy.NullId and isBorrowLocal(c, target)) {
        // Through a local that is a borrow, the value is in the container it was read through or in the owner.
        target = if (root.borrow_via != cy.NullId) root.borrow_via else root.parent_local;
    }
    var before = try heldOwners(c, target);
    defer before.deinit(c.alloc);
    try addFieldLoans(c, target, owner, right);
    try checkLoopOwners(c, target, written, before.items, right.ir.node);
}

fn addFieldLoans(c: *cy.Chunk, target: sema.LocalId, owner: sema.LocalId, right: sema.ExprResult) !void {
    try addBorrowLoan(c, target, owner, right.type.info.ex_borrow);
    try cy.sema_alias.keepLocalBorrow(c, target, owner, right.ir);
    if (cy.sema_alias.valueDeep(c, right) != null or pendingDeep(c, c.borrow_pending_start) != null) {
        const was_deep = c.varStack.items[target].borrow_deep;
        c.varStack.items[target].borrow_deep = true;
        try cy.sema_alias.checkLoopDeep(c, target, was_deep, right.ir.node);
    }
    // The other owners of a borrow that one of several branches gives (`h.r = if c: &y else &a[0]`), or of a borrow
    // container.
    for (c.borrow_pending.items[c.borrow_pending_start..]) |p| {
        if (p.owner >= c.varStack.items.len) continue;
        const other = borrowOwnerOf(c, p.owner);
        if (other == owner) continue;
        try addBorrowLoan(c, target, other, p.ex);
    }
    // A copy (`o.r = h`, `o.r = h.b`) keeps the other owners of the local it is read from.
    if (copySource(c, right)) |from| try copyBorrowLoans(c, target, owner, from);
    const value_places = !valuePlaceFree(c, right);
    if (value_places or pendingHasPlace(c)) {
        c.varStack.items[target].borrow_places = true;
        if (value_places) try addValuePlaceTargets(c, target, right);
        try addPendingPlaceTargets(c, target);
    }
}

fn addPlaceTarget(c: *cy.Chunk, local: sema.LocalId, target: sema.LocalId) !void {
    for (c.borrow_place_targets.items) |p| {
        if (p.local == local and (p.target == target or p.target == cy.NullId)) return;
    }
    try c.borrow_place_targets.append(c.alloc, .{ .local = local, .target = target });
}

/// Records for `holder` the locals that a value read from or through `from` can point into
/// (`Chunk.borrow_place_targets`):
/// - `from` itself with `self_`, which is set for a borrow of a place in `from`. A copy (`h`, `h.b`) points where the
///   borrows of `from` point, not into `from`.
/// - the locals that `from` points into (`Local.borrow_via`)
/// - the targets of the borrows of places that `from` and each of those locals hold
fn addPlaceTargets(c: *cy.Chunk, holder: sema.LocalId, from: sema.LocalId, self_: bool) !void {
    if (self_) try addPlaceTarget(c, holder, from);
    var cur = from;
    var depth: usize = 0;
    while (cur < c.varStack.items.len) : (depth += 1) {
        if (depth == 16) return addPlaceTarget(c, holder, cy.NullId);
        if (cur != from) try addPlaceTarget(c, holder, cur);
        if (c.varStack.items[cur].borrow_places) {
            // A local that holds borrows of places without known targets can point anywhere.
            var known = false;
            const len = c.borrow_place_targets.items.len;
            var i: usize = 0;
            while (i < len) : (i += 1) {
                const p = c.borrow_place_targets.items[i];
                if (p.local != cur) continue;
                known = true;
                try addPlaceTarget(c, holder, p.target);
            }
            if (!known) try addPlaceTarget(c, holder, cy.NullId);
        }
        cur = c.varStack.items[cur].borrow_via;
    }
}

/// `addPlaceTargets` for the value `expr`, which is not free of places (`valuePlaceFree`).
fn addValuePlaceTargets(c: *cy.Chunk, holder: sema.LocalId, expr: sema.ExprResult) !void {
    const from = expr.recParentLocal() orelse return;
    const copy = expr.resType == .value_local or copyOutOf(c, expr) != null;
    try addPlaceTargets(c, holder, from, !copy);
}

/// `addPlaceTargets` for the parts of the value that the statement builds (`pendingHasPlace`).
fn addPendingPlaceTargets(c: *cy.Chunk, holder: sema.LocalId) !void {
    var i: usize = c.borrow_pending_start;
    while (i < c.borrow_pending.items.len) : (i += 1) {
        const p = c.borrow_pending.items[i];
        if (!p.place or p.owner >= c.varStack.items.len) continue;
        try addPlaceTargets(c, holder, p.owner, !p.place_copy);
    }
}

fn dropPlaceTargets(c: *cy.Chunk, local: sema.LocalId) void {
    var i: usize = 0;
    while (i < c.borrow_place_targets.items.len) {
        if (c.borrow_place_targets.items[i].local == local) {
            _ = c.borrow_place_targets.swapRemove(i);
        } else i += 1;
    }
}

/// Gives the local `var_idx`, which holds a copy of a borrow container that is read from the local `from` (`r = h`, the
/// element that `for xs |p|` copies), the other owners that `from` lends from (`BorrowLoan`). Those of the containers
/// that `from` was read through are added too.
fn copyBorrowLoans(c: *cy.Chunk, var_idx: sema.LocalId, owner: sema.LocalId, from: sema.LocalId) !void {
    var cur = from;
    var depth: usize = 0;
    while (cur != cy.NullId and cur != owner and cur != var_idx and depth < 16) : (depth += 1) {
        const len = c.borrow_loans.items.len;
        var i: usize = 0;
        while (i < len) : (i += 1) {
            const loan = c.borrow_loans.items[i];
            if (loan.local != cur) continue;
            const other = borrowOwnerOf(c, loan.owner);
            if (other == owner or other == var_idx) continue;
            try addBorrowLoan(c, var_idx, other, loan.ex);
        }
        cur = c.varStack.items[cur].borrow_via;
    }
}

/// Records that the local `var_idx` holds the borrow `init` until it goes out of scope.
pub fn bindBorrowLocal(c: *cy.Chunk, var_idx: sema.LocalId, init: sema.ExprResult) !void {
    const decl_t = c.varStack.items[var_idx].decl_t;
    if (!decl_t.info.borrow_only) return;
    const owner = borrowOwner(c, init) orelse return;
    if (owner == var_idx) {
        // A value out of the local's own borrow (`r = idi(r)`, `s = s[0..1]`) keeps what the local borrowed, which the
        // assignment keeps (`derivesFromLocal`). Another branch still lends its owner (`r = if (c) r else &y`).
        defer c.borrow_pending.items.len = c.borrow_pending_start;
        for (c.borrow_pending.items[c.borrow_pending_start..]) |p| {
            if (p.owner >= c.varStack.items.len) continue;
            const other = borrowOwnerOf(c, p.owner);
            if (other != var_idx) try addBorrowLoan(c, var_idx, other, p.ex);
        }
        return;
    }
    const value_places = !valuePlaceFree(c, init);
    const places = value_places or pendingHasPlace(c);
    const copy_out = copyOutOfContainer(c, init);
    const copy_through = copyThroughBorrow(c, init);
    const deep = cy.sema_alias.valueDeep(c, init) != null or pendingDeep(c, c.borrow_pending_start) != null;
    dropPlaceTargets(c, var_idx);
    if (value_places) try addValuePlaceTargets(c, var_idx, init);
    try addPendingPlaceTargets(c, var_idx);
    defer c.borrow_pending.items.len = c.borrow_pending_start;
    // The other owners of a borrow container, or of a borrow that one of several branches gives
    // (`if c: &x else &a[0]`).
    var i: usize = c.borrow_pending_start;
    while (i < c.borrow_pending.items.len) : (i += 1) {
        const p = c.borrow_pending.items[i];
        if (p.owner >= c.varStack.items.len) continue;
        const other = borrowOwnerOf(c, p.owner);
        if (other == owner or other == var_idx) continue;
        try addBorrowLoan(c, var_idx, other, p.ex);
    }
    try copyBorrowLoans(c, var_idx, owner, init.recParentLocal().?);
    // A value that contains an exclusive borrow (`Holder{r: &&f}`, `?&&Foo`) keeps exclusive access like the borrow.
    const ex = decl_t.info.ex_borrow;
    const local = &c.varStack.items[var_idx];
    local.parent_local = owner;
    local.ex_borrow = ex;
    const via = init.recParentLocal().?;
    var inline_: bool = undefined;
    local.borrow_field = borrowField2(c, init, &inline_);
    local.borrow_inline = inline_;
    local.borrow_places = places;
    local.borrow_deep = deep;
    if (init.resType == .value_local) {
        // A copy points to the same value as the local it copies.
        local.borrow_alias = borrowAlias(c, via);
        local.borrow_via = c.varStack.items[via].borrow_via;
    } else if (copy_out != null) {
        // A copy of a borrow that is read out of a container points where the container points, not into it.
    } else if (copy_through) {
        // Through a borrow local (`hr.b`), the container that the borrow points into can hold borrows of places.
        local.borrow_via = copyOutStart(c, via, false) orelse cy.NullId;
    } else if (via != owner) {
        local.borrow_via = if (isBorrowLocal(c, via)) c.varStack.items[via].borrow_via else via;
    }
    if (ex) {
        c.varStack.items[owner].active_ex_borrows += 1;
    } else {
        c.varStack.items[owner].active_borrows += 1;
    }
}

/// Whether a live local other than `local` can point into it. Such a local holds one of these:
/// - a borrow of `local` or of a place in it (`hr := &h`, `Local.borrow_via`)
/// - a value with a borrow of a place in `local` or in a local that points into it (`Local.borrow_places`,
///   `Chunk.borrow_place_targets`)
/// - a value that borrows `local` besides its `parent_local` (`g.p = &w`, `g.set(&w)`: `Chunk.borrow_loans`)
/// Used by the non-lexical end of the borrows of `local` (`sema_stmt.endBorrowsAfter`).
pub fn isPointedInto(c: *cy.Chunk, local: sema.LocalId) bool {
    for (c.borrow_loans.items) |loan| {
        if (loan.local != local and viaReaches(c, loan.owner, local)) return true;
    }
    for (c.varStack.items, 0..) |other, k| {
        if (k == local) continue;
        // A value without a `parent_local` (`g := G{p: none}`) can get borrows of places later (`g.p = &w`).
        if (other.parent_local != cy.NullId and viaReaches(c, other.borrow_via, local)) return true;
        if (!other.borrow_places) continue;
        var known = false;
        for (c.borrow_place_targets.items) |p| {
            if (p.local != k) continue;
            known = true;
            if (p.target == cy.NullId or viaReaches(c, p.target, local)) return true;
        }
        if (!known) return true;
    }
    return false;
}

/// Whether `local` is `start` or a local that `start` points into (`Local.borrow_via`). Also true for a chain that is
/// too long to follow.
fn viaReaches(c: *cy.Chunk, start: sema.LocalId, local: sema.LocalId) bool {
    var cur = start;
    var depth: usize = 0;
    while (cur < c.varStack.items.len) : (depth += 1) {
        if (cur == local or depth == 16) return true;
        cur = c.varStack.items[cur].borrow_via;
    }
    return false;
}

pub fn unbindBorrowLocal(c: *cy.Chunk, local: *sema.Local) void {
    const id: sema.LocalId = @intCast((@intFromPtr(local) - @intFromPtr(c.varStack.items.ptr)) / @sizeOf(sema.Local));
    if (c.borrow_loans.items.len > 0) dropBorrowLoans(c, id);
    if (c.borrow_place_targets.items.len > 0) dropPlaceTargets(c, id);
    local.borrow_places = false;
    local.borrow_deep = false;
    if (local.parent_local == cy.NullId) return;
    const owner = &c.varStack.items[local.parent_local];
    if (local.ex_borrow) {
        owner.active_ex_borrows -= 1;
    } else {
        owner.active_borrows -= 1;
    }
    local.parent_local = cy.NullId;
    local.ex_borrow = false;
    local.borrow_via = cy.NullId;
    local.borrow_alias = cy.NullId;
    local.borrow_field = sema.borrow_field_unknown;
    local.borrow_inline = false;
    local.borrow_places = false;
}

/// A borrow that is alive while the rest of an expression is analyzed: an argument of a call, the left side of `==`, a
/// borrow field of a literal (`Chunk.call_arg_borrows`). A later operand cannot move what is borrowed. When the borrow
/// points into memory that the local manages, a later operand cannot change the local either
/// (`two(&xs[0], grow(&&xs))`).
pub const HeldBorrow = struct {
    local: sema.LocalId,
    /// The field of `local` that it borrows, `borrow_field_whole` or `borrow_field_unknown`.
    field: u16,
    /// Whether it points into memory that `local` manages (an element of a list, a value of a map), which moves when
    /// the local grows or shrinks.
    into: bool,
    /// The receiver of a method call, whose place is found after the arguments (`sema_move.seqPushPlaceKeys`).
    receiver: bool,
    /// A receiver that sees a change by a later argument by design (`checkOuterHeld`). An exclusive receiver only
    /// changes the place (`xs.append(xs.pop().?)`), and the receiver of an index assignment writes after the right side
    /// (`xs[0] = g(&&xs)`).
    sees_change: bool = false,
    node: *ast.Node,
};

/// Holds the owners of the borrow `res` in `Chunk.call_arg_borrows`. `owner` is the owner when it is already known.
pub fn holdBorrow(c: *cy.Chunk, res: sema.ExprResult, owner_: ?sema.LocalId, receiver: bool, node: *ast.Node) !void {
    const owner = owner_ orelse borrowOwner(c, res) orelse return;
    var inline_: bool = undefined;
    const field = borrowField2(c, res, &inline_);
    try c.call_arg_borrows.append(c.alloc, .{
        .local = owner, .field = field, .into = !inline_, .receiver = receiver, .node = node,
        .sees_change = receiver and (res.type.kind() == .ex_borrow or c.set_index_rec == node),
    });
}

/// `holdBorrow` for a value that may be a borrow or hold one (`&p`, `&Dyn[T]`, `View{a: &m}`).
pub fn holdIfBorrow(c: *cy.Chunk, res: sema.ExprResult, node: *ast.Node) !void {
    if (!isHeldBorrowType(res.type)) return;
    try holdBorrow(c, res, null, false, node);
}

pub fn isHeldBorrowType(t: *cy.Type) bool {
    return switch (t.kind()) {
        .borrow, .ex_borrow, .borrow_trait => true,
        else => t.info.borrow_only,
    };
}

/// The held borrow that a move of the field `field` of `local` conflicts with.
pub fn heldBorrowOf(c: *cy.Chunk, local: sema.LocalId, field: u16) ?HeldBorrow {
    for (c.call_arg_borrows.items) |h| {
        if (h.local != local) continue;
        if (h.field >= sema.borrow_field_whole or field >= sema.borrow_field_whole or h.field == field) return h;
    }
    return null;
}

/// Reports an exclusive borrow of `owner` (its field `field`) that is made while an outer expression still borrows the
/// same place: the receiver or an earlier argument of an outer call, the left side of `==` or a field of a literal
/// (`v.add(reset(&&v))`, `r2(&v, v.bump())`, `self.v.add(self.zap())`). That borrower would read the place after the
/// change (findings N-39). These receivers see the change by design and are allowed:
/// - An exclusive receiver (`xs.append(xs.pop().?)`) only changes the place.
/// - The receiver of an index assignment (`xs[0] = g(&&xs)`) and one inside a container (`m['a'].append(rm(&&m))`) are
///   looked up after the arguments.
pub fn checkOuterHeld(c: *cy.Chunk, owner: sema.LocalId, field: u16, node: *ast.Node) !void {
    for (c.call_arg_borrows.items[0..@min(c.call_arg_borrows_call, c.call_arg_borrows.items.len)]) |h| {
        if (h.local != owner) continue;
        if (h.receiver and (h.into or h.sees_change)) continue;
        if (h.field < sema.borrow_field_whole and field < sema.borrow_field_whole and h.field != field) continue;
        const what: []const u8 = if (h.receiver) "the receiver " else "";
        return c.reportErrorFmt("Cannot borrow `{}` exclusively while {}`{}` is still borrowed in this expression, because that borrow would see the change. Assign the inner call to a local first.", &.{v(trimBorrowText(c.nodeString(node))), v(what), v(heldBorrowName(c, h))}, node);
    }
}

pub fn heldBorrowName(c: *cy.Chunk, h: HeldBorrow) []const u8 {
    return trimBorrowText(c.nodeString(h.node));
}

/// The text of a borrow node without its `&` or `&&`.
fn trimBorrowText(text: []const u8) []const u8 {
    var s = text;
    while (s.len > 0 and s[0] == '&') s = s[1..];
    return s;
}

/// The field of the owner that `expr` reads or points into: a field index, `borrow_field_whole` when it is the whole
/// value of the owner, or `borrow_field_unknown`.
pub fn borrowField(c: *cy.Chunk, expr: sema.ExprResult) u16 {
    var inline_: bool = undefined;
    return borrowField2(c, expr, &inline_);
}

/// `inline_` is set to whether `expr` is the place of the owner or of a field in it (`Local.borrow_inline`).
fn borrowField2(c: *cy.Chunk, expr: sema.ExprResult, inline_: *bool) u16 {
    inline_.* = false;
    const via = expr.recParentLocal() orelse return sema.borrow_field_unknown;
    const via_local = c.varStack.items[via];
    var base: u16 = sema.borrow_field_whole;
    var base_inline = true;
    if (via_local.parent_local != cy.NullId) {
        // Through a local that is a borrow, the path starts where that borrow points. A borrow container can hold
        // more than one borrow.
        if (!isBorrowLocal(c, via)) return sema.borrow_field_unknown;
        base = via_local.borrow_field;
        base_inline = via_local.borrow_inline;
    }

    // The field that is read from the local first. A `scope` result points into what its `scope` argument points to.
    var field: u16 = sema.borrow_field_whole;
    var path_inline = true;
    var cur = expr.ir;
    while (true) {
        switch (cur.code) {
            .address_of => cur = cur.cast(.address_of).expr,
            .bitcast => {
                // A `&Func` as a `&OpaqueFunc`: the same place.
                cur = cur.cast(.bitcast).expr;
                if (!isBorrowType(cur.type)) return sema.borrow_field_unknown;
            },
            .deref => {
                cur = cur.cast(.deref).expr;
                // Two fields can hold a reference to one object, so a path through a reference names no field.
                if (!isBorrowType(cur.type)) return sema.borrow_field_unknown;
            },
            .field => {
                field = cur.cast(.field).idx;
                cur = cur.cast(.field).rec;
                if (cur.type.kind() == .pointer) return sema.borrow_field_unknown;
            },
            .call => {
                const call = cur.cast(.call);
                const idx = call.func.sig.scope_param_idx;
                if (idx == cy.NullU8 or idx >= call.numArgs) return sema.borrow_field_unknown;
                field = sema.borrow_field_whole;
                path_inline = false;
                cur = call.args[idx];
            },
            .local => {
                // A hidden local that holds a result (`_chain` of `n?.name_ref()`, the result of an `if` expression)
                // is not the place that the borrow points into. Where in the owner it points is not known, and an
                // assignment to the owner can free it (`n = none`).
                if (via_local.type == .local and cur.cast(.local).id != via_local.inner.local.id) {
                    return sema.borrow_field_unknown;
                }
                inline_.* = base_inline and path_inline;
                return if (base != sema.borrow_field_whole) base else field;
            },
            else => return sema.borrow_field_unknown,
        }
    }
}

/// Whether `expr` is read through a shared borrow (`b.*` of `b := &r`, `self.r` of `self &Holder`). A shared borrow
/// gives no exclusive access to what is behind it, also when that is an exclusive borrow.
pub fn readThroughShared(expr: *ir.Expr) bool {
    var cur = expr;
    while (true) {
        switch (cur.code) {
            .deref => cur = cur.cast(.deref).expr,
            .field => cur = cur.cast(.field).rec,
            else => return false,
        }
        if (cur.type.kind() == .borrow) return true;
    }
}

/// How a place is reached (`placeThroughShared`): through a shared borrow, through a span, or through neither.
/// - `borrow`: `self.xs` of `self &Foo`, `f.*` of `f &[]int`, `self.items[i].name` (the borrow that `@index_addr`
///   returns comes from its receiver).
/// - `span`: an element of a span (`xs[0]` of `xs [&]T`), which is reached through the shared borrow that the span is.
/// - `none`: any other place, also one behind a pointer (`self.node.xs` of `node ^Node`), which is reached through the
///   pointer and not through a borrow.
pub const SharedPlace = enum { none, borrow, span };

/// What the place passed to `placeThroughShared` is.
pub const PlaceRole = enum {
    /// The value that is borrowed or replaced: a span there is the span value itself (`&&sp`, `&&r.buf`), whose
    /// elements are not touched.
    target,
    /// The container of what is written (`xs` of `xs[0] = v`): a span there means its elements are written.
    container,
};

/// Returns how the place `expr` is reached (`SharedPlace`). The path is followed from the place toward its root and
/// ends at the first shared borrow, span or pointer. `role` tells whether a span at `expr` itself counts. At a call
/// that returns a borrow, the path goes on with the argument that the borrow comes from (`borrowSource`).
pub fn placeThroughShared(c: *cy.Chunk, expr: *ir.Expr, role: PlaceRole) SharedPlace {
    return walkShared(c, expr, role == .container, false, 0);
}

/// `placeThroughShared` from `expr`. `inside` tells whether `expr` is a value that the place is inside of. A value that
/// holds the borrow that the place is reached through (the `scope` argument `W{p: h}` of a call that returns a borrow,
/// N-225) is looked into: a literal by its parts, any other value by its type (`sharedInType`). `ex_only` limits that to
/// the exclusive borrows it holds, since a call that returns an exclusive borrow returns one of those.
fn walkShared(c: *cy.Chunk, expr: *ir.Expr, inside_: bool, ex_only_: bool, depth: u32) SharedPlace {
    var cur = expr;
    // Whether `cur` is a value that the place is inside of, not the place itself.
    var inside = inside_;
    var ex_only = ex_only_;
    // Whether `cur` is the source of a borrow (`borrowSource`, a part of a literal), where a value that holds borrows is
    // looked into before the path goes on toward its root.
    var source = depth > 0;
    while (true) {
        // A value that holds the borrow but whose parts are not seen (`w` of `w := W{p: h}`, `mk(h)`, a `&&W`): its type
        // tells whether one of them can be shared. Otherwise the path goes on, since the value can still be behind a
        // shared borrow. A shared borrow is followed as a place, and a literal by its parts.
        if (source) switch (cur.code) {
            .address_of, .init, .init_case, .lift => {},
            else => {
                source = false;
                const kind = cur.type.kind();
                if (kind != .borrow and kind != .pointer and cur.type.info.borrow_only) {
                    var seen: TypeStack = .{};
                    const held = sharedInType(c, cur.type, ex_only, &seen);
                    if (held != .none) return held;
                }
            },
        };
        switch (cur.code) {
            .address_of => {
                cur = cur.cast(.address_of).expr;
                continue;
            },
            // A literal that holds the borrow (`W{p: h}`, `?&H(h)`): any part that holds a borrow can be the one.
            .init => {
                if (depth >= 8) return .borrow;
                const init = cur.cast(.init);
                var res: SharedPlace = .none;
                for (init.args[0..init.nargs]) |part| {
                    if (!heldBorrowPart(part.type, ex_only)) continue;
                    res = worseShared(res, walkShared(c, part, true, ex_only, depth + 1));
                }
                return res;
            },
            .init_case => {
                cur = cur.cast(.init_case).child;
                continue;
            },
            .lift => {
                cur = cur.cast(.lift).child;
                continue;
            },
            .call => {
                const call = cur.cast(.call);
                // The elements of a span that a call returns (`G.es.span()[0] = v`, `h.elems()[0] = v`, N-55).
                if (inside and isSpanType(c, cur.type)) return .span;
                if (call.numArgs == 0) return .none;
                if (!isBorrowType(cur.type)) {
                    // `Span.@index_addr` returns a raw pointer into what the span borrows.
                    const span = std.mem.eql(u8, call.func.name(), "@index_addr") and isSpanType(c, receiverType(call.args[0]));
                    return if (span) .span else .none;
                }
                ex_only = cur.type.kind() == .ex_borrow;
                // A builtin `@index_addr` (`ws[1]` of `ws [2]W`) returns a place in its receiver, not a borrow that the
                // receiver holds.
                const in_rec = std.mem.eql(u8, call.func.name(), "@index_addr") and
                    call.func.parent.getRootChunk() == c.compiler.builtins_chunk;
                cur = borrowSource(call);
                inside = true;
                source = !in_rec;
                continue;
            },
            else => {},
        }
        // The elements of a span are behind the shared borrow that the span is. The span value itself is not, and
        // neither is an exclusive borrow of it (`s` of `s &&[&]T`), but the elements behind that are (`s[0] = v`).
        if (inside) {
            const span_t = if (cur.type.kind() == .ex_borrow) cur.type.cast(.ex_borrow).child_t else cur.type;
            if (isSpanType(c, span_t)) return .span;
        }
        switch (cur.type.kind()) {
            .borrow => return .borrow,
            .pointer => return .none,
            else => {},
        }
        switch (cur.code) {
            .deref => cur = cur.cast(.deref).expr,
            .field => cur = cur.cast(.field).rec,
            else => return .none,
        }
        inside = true;
    }
}

/// Checks `rec`, the receiver of a method with a `&&T` receiver, when it is a raw pointer to the value. It is an error
/// when the pointer is the address of a place behind a shared borrow, or of an element of a span (`xs[0].append(1)` of
/// `xs [&][]int`). See `checkNoWriteThroughShared`.
pub fn checkExclusiveReceiver(c: *cy.Chunk, rec: *ir.Expr, node: *ast.Node) !void {
    return checkNoWriteThroughShared(c, rec, "borrow exclusively", node);
}

/// Reports an access to `place` that can free or move its value, when the place is reached through a shared borrow or
/// a span (`placeThroughShared`). Another shared borrow of the same owner can point into the value (`s := &f.xs[0]`
/// next to the `&f` that a method received). A span at `place` itself is the span value, not its elements
/// (`PlaceRole.target`). `what` names the access in the message.
fn checkNoWriteThroughShared(c: *cy.Chunk, place: *ir.Expr, comptime what: []const u8, node: *ast.Node) !void {
    return checkNoAccessThroughShared(c, place, .target, what, node);
}

fn checkNoAccessThroughShared(c: *cy.Chunk, place: *ir.Expr, role: PlaceRole, comptime what: []const u8, node: *ast.Node) !void {
    const shared = placeThroughShared(c, place, role);
    if (shared == .none) return;
    // A destructor has the only access to the value that it ends.
    if (c.proc().func) |func| {
        if (std.mem.eql(u8, func.name(), "@deinit")) return;
    }
    if (shared == .span) {
        return c.reportError("Cannot " ++ what ++ " through a span `[&]T`, which is a shared borrow of its elements. Take the slice as `&&[]T`.", node);
    }
    return c.reportError("Cannot " ++ what ++ " through a shared borrow. Declare the borrow as `&&T`.", node);
}

/// The type of the receiver `expr`, without the `&` that a method call adds.
fn receiverType(expr: *ir.Expr) *cy.Type {
    if (expr.code == .address_of) return expr.cast(.address_of).expr.type;
    return switch (expr.type.kind()) {
        .borrow => expr.type.cast(.borrow).child_t,
        .ex_borrow => expr.type.cast(.ex_borrow).child_t,
        else => expr.type,
    };
}

fn isSpanType(c: *cy.Chunk, type_: *cy.Type) bool {
    return cy.sema.isSpanLike(c, type_);
}

/// The argument that the borrow returned by `call` comes from: the `scope` argument (`h` of `pick2(1, h)`, N-190), or
/// the first one of a function that names none (a conversion to an option). `call` has at least one argument.
fn borrowSource(call: *ir.Call) *ir.Expr {
    const idx = call.func.sig.scope_param_idx;
    return call.args[if (idx < call.numArgs) idx else 0];
}

/// Whether a part of a literal of type `t` can hold the borrow that a call returns: any borrow, or with `ex_only` an
/// exclusive one.
/// The types that `sharedInType` is in, from the outermost.
const TypeStack = struct {
    items: [32]*cy.Type = undefined,
    len: usize = 0,
};

fn heldBorrowPart(t: *cy.Type, ex_only: bool) bool {
    if (ex_only) return t.info.ex_borrow;
    return isHeldBorrowType(t);
}

fn worseShared(a: SharedPlace, b: SharedPlace) SharedPlace {
    // A shared borrow names the fix (`&&T`) of both.
    if (a == .borrow or b == .borrow) return .borrow;
    if (a == .span or b == .span) return .span;
    return .none;
}

/// Whether a value of type `t` can hold, not behind a pointer, a shared borrow or a span (`SharedPlace`) that a borrow
/// returned from it is reached through. With `ex_only` only a shared borrow or span that leads to an exclusive borrow
/// counts (`&W` of `W{p: &&H}`). A deep type counts as holding one.
fn sharedInType(c: *cy.Chunk, t: *cy.Type, ex_only: bool, seen: *TypeStack) SharedPlace {
    if (!t.info.borrow_only) return .none;
    // A type that holds itself (`next ?&&L`) adds nothing that its first visit does not find.
    for (seen.items[0..seen.len]) |s| {
        if (s == t) return .none;
    }
    if (seen.len == seen.items.len) return .borrow;
    seen.items[seen.len] = t;
    seen.len += 1;
    defer seen.len -= 1;
    switch (t.kind()) {
        .borrow => {
            const child_t = t.cast(.borrow).child_t;
            return if (!ex_only or child_t.info.ex_borrow) .borrow else .none;
        },
        .borrow_trait => return if (ex_only) .none else .borrow,
        .ex_borrow => return sharedInType(c, t.cast(.ex_borrow).child_t, ex_only, seen),
        .pointer => return .none,
        else => {},
    }
    if (isSpanType(c, t)) return if (ex_only) .none else .span;
    switch (t.kind()) {
        .struct_t => {
            var res: SharedPlace = .none;
            for (t.cast(.struct_t).fields()) |f| {
                res = worseShared(res, sharedInType(c, f.type, ex_only, seen));
            }
            return res;
        },
        .option => return sharedInType(c, t.cast(.option).child_t, ex_only, seen),
        .result => return sharedInType(c, t.cast(.result).child_t, ex_only, seen),
        .choice => {
            var res: SharedPlace = .none;
            for (t.cast(.choice).cases()) |case| {
                res = worseShared(res, sharedInType(c, case.payload_t, ex_only, seen));
            }
            return res;
        },
        .vector => return sharedInType(c, t.cast(.vector).elem_t, ex_only, seen),
        .partial_vector => return sharedInType(c, t.cast(.partial_vector).elem_t, ex_only, seen),
        // A type whose borrows are not seen here.
        else => return if (ex_only) .none else .borrow,
    }
}

fn isBorrowType(type_: *cy.Type) bool {
    return switch (type_.kind()) {
        .borrow, .ex_borrow => true,
        else => false,
    };
}

fn borrowFieldsDisjoint(a: u16, b: u16) bool {
    return a < sema.borrow_field_whole and b < sema.borrow_field_whole and a != b;
}

/// Whether two borrows can point into the same memory. `maybe` is for a borrow whose place is not known, or for two
/// elements of a list whose indexes can be equal.
pub const Overlap = enum { apart, maybe, yes };

/// Whether an exclusive borrow in the value `ex` overlaps a borrow in the value `other`. Both can be a borrow or a value
/// that holds some (`W{p: &&r}`).
pub fn exOverlap(c: *cy.Chunk, ex: *ir.Expr, other: *ir.Expr) Overlap {
    switch (ex.code) {
        .init => {
            const init = ex.cast(.init);
            var res: Overlap = .apart;
            for (init.args[0..init.nargs]) |part| {
                if (part.type.info.ex_borrow) res = worse(res, exOverlap(c, part, other));
            }
            return res;
        },
        .init_case => return exOverlap(c, ex.cast(.init_case).child, other),
        .address_of => return placeOverlap(c, ex.cast(.address_of).expr, false, other),
        .call => {
            // The result of a call holds what its `scope` argument holds.
            const arg = scopeArg(ex) orelse return .maybe;
            return if (arg.type.info.ex_borrow) somewhereIn(exOverlap(c, arg, other)) else .maybe;
        },
        // Read from a variable. The borrow was checked against the others of its owner when it was made, but not against
        // a borrow that was made through it since (`show(&w[0], W{p: w})`).
        .local, .field, .deref, .captured => return placeOverlap(c, ex, true, other),
        else => return .maybe,
    }
}

fn worse(a: Overlap, b: Overlap) Overlap {
    return if (@intFromEnum(a) > @intFromEnum(b)) a else b;
}

/// The overlap with a borrow that points somewhere into the place that was compared.
fn somewhereIn(res: Overlap) Overlap {
    return if (res == .yes) .maybe else res;
}

/// Whether exclusive access to `place` overlaps a borrow in the value `other`. With `held`, `place` is not borrowed
/// itself but holds an exclusive borrow (`pathOverlap`).
fn placeOverlap(c: *cy.Chunk, place: *ir.Expr, held: bool, other: *ir.Expr) Overlap {
    switch (other.code) {
        .init => {
            const init = other.cast(.init);
            var res: Overlap = .apart;
            for (init.args[0..init.nargs]) |part| {
                if (isHeldBorrowType(part.type)) res = worse(res, placeOverlap(c, place, held, part));
            }
            return res;
        },
        .init_case => return placeOverlap(c, place, held, other.cast(.init_case).child),
        .trait => return placeOverlap(c, place, held, other.cast(.trait).ref),
        .call => {
            // The result points into what the `scope` argument borrows, but not where.
            const arg = scopeArg(other) orelse return .maybe;
            return somewhereIn(placeOverlap(c, place, held, arg));
        },
        .address_of => return pathOverlap(c, place, held, other.cast(.address_of).expr),
        // A `^T` lent as a `&T`: the target is freed when the reference is replaced.
        .bitcast => {
            const child = other.cast(.bitcast).expr;
            return if (child.type.isRefPointer()) pathOverlap(c, place, held, child) else placeOverlap(c, place, held, child);
        },
        .local, .field, .deref, .captured => return pathOverlap(c, place, held, other),
        else => return .maybe,
    }
}

/// The argument that the borrow in the result of a call comes from, or null when the function names none.
fn scopeArg(expr: *ir.Expr) ?*ir.Expr {
    const call = expr.cast(.call);
    const idx = call.func.sig.scope_param_idx;
    return if (idx == cy.NullU8 or idx >= call.numArgs) null else call.args[idx];
}

/// The way from a variable to a place in it, in reverse order.
const PlacePath = struct {
    const cap = 16;
    const Step = union(enum) {
        field: u32,
        /// The way goes through a `^T`.
        ref,
        /// The way goes through a `&&T`.
        ex_borrow,
        /// An element at a constant index, at the value of a local, or at another index or key.
        const_index: u64,
        local_index: u8,
        index,

        fn isIndex(self: Step) bool {
            return switch (self) {
                .const_index, .local_index, .index => true,
                .field, .ref, .ex_borrow => false,
            };
        }
    };

    root: *ir.Expr,
    steps: [cap]Step,
    len: usize,
    /// Whether the place is somewhere in the place that the steps lead to, and whether the way there goes through a
    /// `^T`.
    inside: bool,
    inside_ref: bool,

    /// Returns null for a place that is not found from its source.
    fn init(c: *cy.Chunk, place: *ir.Expr) ?PlacePath {
        var self: PlacePath = .{ .root = place, .steps = undefined, .len = 0, .inside = false, .inside_ref = false };
        var cur = place;
        while (true) {
            if (self.len + 2 > cap) return null;
            switch (cur.code) {
                .address_of => cur = cur.cast(.address_of).expr,
                .field => {
                    self.push(.{ .field = cur.cast(.field).idx });
                    cur = cur.cast(.field).rec;
                    if (!self.pushPointer(cur.type)) return null;
                },
                .deref => {
                    cur = cur.cast(.deref).expr;
                    if (!self.pushPointer(cur.type)) return null;
                },
                .bitcast => {
                    cur = cur.cast(.bitcast).expr;
                    if (!self.pushPointer(cur.type)) return null;
                },
                .call => {
                    const arg = scopeArg(cur) orelse return null;
                    const func = cur.cast(.call).func;
                    const decl = func.decl orelse return null;
                    if (std.mem.eql(u8, func.name(), "@index_addr") and c.compiler.chunks.items[decl.src()].is_builtin) {
                        const args = cur.cast(.call).args[0..cur.cast(.call).numArgs];
                        // The equality function of a `HashMap` can take two keys for the same one.
                        const by_value = !arg.type.getBaseType().isInstanceOf(c.sema.hash_map_tmpl);
                        self.push(if (args.len == 2 and by_value) indexStep(args[1]) else .index);
                    } else {
                        // The result can point to any part of the argument, so the steps after it say nothing.
                        self.cut();
                    }
                    if (!self.pushPointer(arg.type)) return null;
                    cur = arg;
                },
                .unwrap_addr => {
                    // Another case of the choice can be in the same memory.
                    self.cut();
                    cur = cur.cast(.unwrap_addr).choice;
                },
                .local, .captured => {
                    self.root = cur;
                    return self;
                },
                else => return null,
            }
        }
    }

    fn indexStep(idx: *ir.Expr) Step {
        return switch (idx.code) {
            .const64 => .{ .const_index = idx.cast(.const64).val },
            .local => .{ .local_index = idx.cast(.local).id },
            else => .index,
        };
    }

    fn cut(self: *PlacePath) void {
        self.inside_ref = self.passesRef(0);
        self.len = 0;
        self.inside = true;
    }

    fn push(self: *PlacePath, new: Step) void {
        self.steps[self.len] = new;
        self.len += 1;
    }

    /// Notes that the way goes through a value of the type `t`. Returns false for a raw pointer.
    fn pushPointer(self: *PlacePath, t: *cy.Type) bool {
        switch (t.kind()) {
            .pointer => {
                if (!t.isRefPointer()) return false;
                self.push(.ref);
            },
            .ex_borrow => self.push(.ex_borrow),
            else => {},
        }
        return true;
    }

    fn step(self: *const PlacePath, idx: usize) Step {
        return self.steps[self.len - 1 - idx];
    }

    fn passesRef(self: *const PlacePath, from: usize) bool {
        for (self.steps[0 .. self.len - from]) |s| {
            if (s == .ref) return true;
        }
        return self.inside_ref;
    }
};

/// Whether exclusive access to the place `a` overlaps the place `b`: one of them is in the other. With `held`,
/// `a` is a value that holds an exclusive borrow (`w` of `w W`). It gives access to what `b` reaches through a borrow in
/// it (`&w.p[0]`), but not to the rest of the value (`&w.name`).
fn pathOverlap(c: *cy.Chunk, a: *ir.Expr, held: bool, b: *ir.Expr) Overlap {
    const pa = PlacePath.init(c, a) orelse return .maybe;
    const pb = PlacePath.init(c, b) orelse return .maybe;
    // A copy of a borrow (`l2 := l`) points where the borrow points.
    const same_root = pa.root.code == pb.root.code and if (pa.root.code == .local)
        borrowAlias(c, rootLocal(c, pa.root)) == borrowAlias(c, rootLocal(c, pb.root))
    else
        pa.root.cast(.captured).idx == pb.root.cast(.captured).idx;
    if (!same_root) {
        // A borrow in another variable was checked when `a` was borrowed.
        return if (isVariablePlace(c, pa.root) and isVariablePlace(c, pb.root)) .apart else .maybe;
    }
    var i: usize = 0;
    var ref = false;
    var res: Overlap = if (pa.inside or pb.inside) .maybe else .yes;
    while (i < pa.len and i < pb.len) : (i += 1) {
        const sa = pa.step(i);
        const sb = pb.step(i);
        if (std.meta.eql(sa, sb)) {
            if (sa == .index) res = .maybe;
            if (sa == .ref) ref = true;
            continue;
        }
        if (sa.isIndex() and sb.isIndex() and !(sa == .const_index and sb == .const_index)) {
            res = .maybe;
            continue;
        }
        // Two references can have the same target, and a reference can lead back to an object on the way.
        const ref_a = pa.passesRef(i);
        const ref_b = pb.passesRef(i);
        return if ((ref_a and ref_b) or (ref and (ref_a or ref_b))) .maybe else .apart;
    }
    if (held and a.type.kind() != .ex_borrow and i == pa.len and !pb.inside) {
        while (i < pb.len) : (i += 1) {
            if (pb.step(i) == .ex_borrow) return res;
        }
        return .apart;
    }
    return res;
}

fn rootLocal(c: *cy.Chunk, root: *ir.Expr) sema.LocalId {
    return @intCast(c.proc().varStart + root.cast(.local).id);
}

/// Whether `expr` reads a variable of the source or a part of one, and not a hidden local, which can hold a value that
/// was made in this statement (the result of an `if` expression, a temporary).
fn isVariablePlace(c: *cy.Chunk, expr: *ir.Expr) bool {
    var cur = expr;
    while (true) switch (cur.code) {
        .field => cur = cur.cast(.field).rec,
        .deref => cur = cur.cast(.deref).expr,
        .address_of => cur = cur.cast(.address_of).expr,
        .captured => return true,
        .local => return !c.varStack.items[rootLocal(c, cur)].inner.local.hidden,
        else => return false,
    };
}

/// The value of a field or an element of a literal that is being analyzed (`Chunk.literal_parts`). The owners that it
/// borrows from are `owner` and the ones in `borrow_pending[pending_start..pending_end]`.
pub const LiteralPart = struct {
    ir: *ir.Expr,
    owner: ?sema.LocalId,
    pending_start: usize,
    pending_end: usize,
};

/// Checks the value `part` of a field or an element of a literal against the ones before it, from `start` in
/// `Chunk.literal_parts`, and adds it to them. A function that gets the literal can free through an exclusive borrow
/// what another borrow in it points to (`P{o: &r.*, p: &&r}`).
/// - `owner` is the owner of the part (`borrowOwner`). `pending_start` is the end of `Chunk.borrow_pending` before the
///   part was analyzed.
/// - Two borrows of one owner that can overlap are an error too: the two values of an `if` expression, elements at
///   indexes that can be equal, or the result of a `scope` call (N-217).
pub fn addLiteralPart(c: *cy.Chunk, start: usize, part: *ir.Expr, owner: ?sema.LocalId, pending_start: usize, node: *ast.Node) !void {
    if (!isHeldBorrowType(part.type)) return;
    const new = LiteralPart{ .ir = part, .owner = owner, .pending_start = pending_start, .pending_end = c.borrow_pending.items.len };
    for (c.literal_parts.items[start..]) |prev| {
        var res: Overlap = .apart;
        if (part.type.info.ex_borrow) res = worse(res, exOverlap(c, part, prev.ir));
        if (prev.ir.type.info.ex_borrow) res = worse(res, exOverlap(c, prev.ir, part));
        if (res == .apart) continue;
        if (res == .yes) {
            return c.reportError("Cannot keep an exclusive borrow and another borrow of the same place in one value.", node);
        }
        const shared = sharedOwner(c, prev, new) orelse continue;
        return c.reportErrorFmt("Cannot keep an exclusive borrow and another borrow in one value when both can point to the same place in `{}`.", &.{v(c.varStack.items[shared].name())}, node);
    }
    try c.literal_parts.append(c.alloc, new);
}

/// An owner that both parts borrow from, or null.
fn sharedOwner(c: *cy.Chunk, a: LiteralPart, b: LiteralPart) ?sema.LocalId {
    var i: usize = 0;
    while (partOwner(c, a, &i)) |owner| {
        var j: usize = 0;
        while (partOwner(c, b, &j)) |other| {
            if (owner == other) return owner;
        }
    }
    return null;
}

/// The next owner of `part`, from the position `i`.
fn partOwner(c: *cy.Chunk, part: LiteralPart, i: *usize) ?sema.LocalId {
    const end = @min(part.pending_end, c.borrow_pending.items.len);
    while (true) {
        const n = i.*;
        i.* += 1;
        if (n == 0) return part.owner orelse continue;
        const k = part.pending_start + n - 1;
        if (k >= end) return null;
        const owner = c.borrow_pending.items[k].owner;
        if (owner < c.varStack.items.len) return borrowOwnerOf(c, owner);
    }
}

/// Whether the local is a borrow itself (`r := &&f`), not a value that contains borrows.
pub fn isBorrowLocal(c: *cy.Chunk, local: sema.LocalId) bool {
    return switch (c.varStack.items[local].decl_t.kind()) {
        .borrow, .ex_borrow => true,
        else => false,
    };
}

fn borrowAlias(c: *cy.Chunk, local: sema.LocalId) sema.LocalId {
    const alias = c.varStack.items[local].borrow_alias;
    return if (alias != cy.NullId) alias else local;
}

/// Checks that the borrow `init`, which the local `var_idx` starts to hold, does not conflict with one that another
/// local holds. A borrow taken through a local that is a borrow (`&r.xs[0]` of `r := &&f`, `r.first()`) passes
/// `otherBorrows` as a reborrow, which is sound only while it lasts no longer than its statement. Kept in a local it
/// would live next to `r`, and `r` could free what it points to. Call this before `bindBorrowLocal`, when the local
/// holds no borrow.
pub fn checkBindBorrow(c: *cy.Chunk, var_idx: sema.LocalId, init: sema.ExprResult, node: *ast.Node) !void {
    const decl_t = c.varStack.items[var_idx].decl_t;
    if (!decl_t.info.borrow_only) return;
    if (borrowsIntoGlobalBuffer(c, init.ir)) return reportGlobalBufferBorrow(c, node);
    // A copy of a borrow local (`r2 := r`) is no new borrow.
    if (init.resType == .value_local) return;
    const via = init.recParentLocal() orelse return;
    const owner = borrowOwnerOf(c, via);
    if (via == owner or owner == var_idx) return;
    switch (c.varStack.items[via].decl_t.kind()) {
        .borrow, .ex_borrow => {},
        // A borrow of a borrow container (`&h` of `h := Holder{r: &&f}`) borrows the container.
        else => return,
    }
    if (decl_t.kind() == .ex_borrow) {
        try checkExclusiveBorrow(c, owner, node);
    } else {
        try checkSharedBorrow(c, owner, node);
    }
}

/// The borrow counts of the owner of `local`, without the binding of `local` itself. A borrow taken through a local that
/// holds a borrow (`r := &&f`, a borrow container such as `h := Holder{r: &&f}`) reborrows from it, so its own binding is
/// no conflict. The reborrow cannot be kept in a local (`checkBindBorrow`).
fn otherBorrows(c: *cy.Chunk, local: sema.LocalId) struct { owner: sema.LocalId, shared: u8, ex: u8 } {
    const owner = borrowOwnerOf(c, local);
    var shared = c.varStack.items[owner].active_borrows;
    var ex = c.varStack.items[owner].active_ex_borrows;
    const l = c.varStack.items[local];
    if (local != owner and l.parent_local == owner) {
        if (l.ex_borrow) ex -= 1 else shared -= 1;
    }
    return .{ .owner = owner, .shared = shared, .ex = ex };
}

/// `checkSharedBorrow` for a borrow of `local` (`&local`, `&local.field`).
pub fn checkSharedBorrowOf(c: *cy.Chunk, local: sema.LocalId, node: *ast.Node) !void {
    const b = otherBorrows(c, local);
    if (b.ex > 0) {
        const name = c.varStack.items[b.owner].name();
        return c.reportErrorFmt("Cannot borrow `{}` while an exclusive borrow of it is alive.", &.{v(name)}, node);
    }
}

/// `checkExclusiveBorrow` for a borrow of `local` (`&&local`, `&&local.field`), and for a use of the exclusive borrow
/// that `local` holds (`local.grow()`, `local.r.grow()`).
pub fn checkExclusiveBorrowOf(c: *cy.Chunk, local: sema.LocalId, node: *ast.Node) !void {
    return checkExclusiveBorrowOfField(c, local, sema.borrow_field_whole, false, node);
}

/// `checkExclusiveBorrowOf` for the field `field` of the owner (`borrowField`). `write` is an assignment: it replaces
/// a value in its place, so a borrow of a place (`Local.borrow_inline`) stays valid and is no conflict.
pub fn checkExclusiveBorrowOfField(c: *cy.Chunk, local: sema.LocalId, field: u16, write: bool, node: *ast.Node) !void {
    // The other locals that `local` borrows from (`BorrowLoan`): no other local can borrow from them either.
    for (c.borrow_loans.items) |loan| {
        if (loan.local != local) continue;
        const owner = c.varStack.items[loan.owner];
        if (@as(usize, owner.active_borrows) + owner.active_ex_borrows > 1) {
            return c.reportErrorFmt("This needs exclusive access to `{}`, but another borrow of it is alive.", &.{v(owner.name())}, node);
        }
    }
    const b = otherBorrows(c, local);
    if (b.shared == 0 and b.ex == 0) return;

    // Some other local borrows from the owner. It is no conflict when it points to the same value as `local` (a copy of
    // the borrow), when `local` was read through it (a borrow container), or when it points into another field.
    var left: usize = @as(usize, b.shared) + b.ex;
    const alias = borrowAlias(c, local);
    // When the lambda captured a copy of the owner (`sema_expr.semaCaptured`), only the lambda's locals borrow the
    // copy.
    const start: usize = if (b.owner < c.proc().varStart) c.proc().varStart else 0;
    for (c.varStack.items[start..], start..) |other, i| {
        if (i == local or other.parent_local != b.owner) continue;
        const copy = other.decl_t == c.varStack.items[local].decl_t and borrowAlias(c, @intCast(i)) == alias;
        if (!copy and !isBorrowVia(c, local, @intCast(i)) and !borrowFieldsDisjoint(field, other.borrow_field) and
            !(write and other.borrow_inline)) continue;
        left -= 1;
        if (left == 0) return;
    }
    for (c.borrow_loans.items) |loan| {
        // A loan of a container that `local` was read through.
        if (loan.owner != b.owner or !isBorrowVia(c, local, loan.local)) continue;
        left -= 1;
        if (left == 0) return;
    }
    const name = c.varStack.items[b.owner].name();
    return c.reportErrorFmt("This needs exclusive access to `{}`, but another borrow of it is alive.", &.{v(name)}, node);
}

/// Whether the borrow of `local` was read through the borrow container `via`.
fn isBorrowVia(c: *cy.Chunk, local: sema.LocalId, via: sema.LocalId) bool {
    var cur = c.varStack.items[local].borrow_via;
    while (cur != cy.NullId) : (cur = c.varStack.items[cur].borrow_via) {
        if (cur == via) return true;
    }
    return false;
}

/// A shared borrow (`&a`, `&self`) is not allowed while a local holds an exclusive borrow of the owner.
pub fn checkSharedBorrow(c: *cy.Chunk, owner: sema.LocalId, node: *ast.Node) !void {
    if (c.varStack.items[owner].active_ex_borrows > 0) {
        const name = c.varStack.items[owner].name();
        return c.reportErrorFmt("Cannot borrow `{}` while an exclusive borrow of it is alive.", &.{v(name)}, node);
    }
}

/// An exclusive borrow (`&&a`, `&&self`) is not allowed while a local holds any borrow of the owner.
pub fn checkExclusiveBorrow(c: *cy.Chunk, owner: sema.LocalId, node: *ast.Node) !void {
    const local = c.varStack.items[owner];
    if (local.active_borrows > 0 or local.active_ex_borrows > 0) {
        return c.reportErrorFmt("This needs exclusive access to `{}`, but another borrow of it is alive.", &.{v(local.name())}, node);
    }
}

/// Checks an assignment that destructs the old value of a field or an element of `left`. It frees what a borrow in
/// another local can point to (`s := &g.xs[0]` then `g.xs = {7}`), so it needs the same access as an exclusive borrow.
/// A value that is not managed is written in place, and a borrow of it reads the new value (`c := &x`, `x = 7`, `c.*`).
pub fn checkWriteAccess(c: *cy.Chunk, left: sema.ExprResult, node: *ast.Node) !void {
    return checkFieldWriteAccess(c, left, null, node);
}

/// The check of `checkFieldWriteAccess` for a value that owns no memory but holds a case whose payload a borrow can
/// point into (`Type.holdsUnsafeCase`, N-231, `project_case_payload_borrows.md`). A write through a shared borrow is an
/// error, as for a managed value. In the elements of a slice or a span (`in_buffer`) a borrow is marked where it is
/// taken and the runtime check sees the write, so a borrow of the slice (`for xs |i, x|`) does not stop it.
pub fn checkCaseWriteAccess(c: *cy.Chunk, left: sema.ExprResult, field_idx: ?u16, in_buffer: bool, node: *ast.Node) !void {
    try checkNoAccessThroughShared(c, left.ir, .container, "replace a value that holds a case", node);
    if (in_buffer) return;
    const local = left.recParentLocal() orelse return;
    var field = borrowField(c, left);
    if (field == sema.borrow_field_whole) {
        if (field_idx) |idx| field = idx;
    }
    return checkExclusiveBorrowOfField(c, local, field, true, node);
}

/// `checkWriteAccess` for an assignment to the field `field_idx` of `left`.
pub fn checkFieldWriteAccess(c: *cy.Chunk, left: sema.ExprResult, field_idx: ?u16, node: *ast.Node) !void {
    try checkNoAccessThroughShared(c, left.ir, .container, "replace a managed value", node);
    const local = left.recParentLocal() orelse return;
    var field = borrowField(c, left);
    if (field == sema.borrow_field_whole) {
        if (field_idx) |idx| field = idx;
    }
    return checkExclusiveBorrowOfField(c, local, field, true, node);
}

/// Checks that a borrow assigned to a local does not come from a value that dies before the local does.
pub fn checkBorrowOutlives(c: *cy.Chunk, var_idx: sema.LocalId, right: sema.ExprResult, node: *ast.Node) !void {
    if (!c.varStack.items[var_idx].decl_t.info.borrow_only) return;
    const owner = borrowOwner(c, right) orelse return;
    try checkOwnerOutlives(c, var_idx, owner, node);
    // `bindBorrowLocal` copies the loans of the local that the value is read from or through.
    try checkOtherOwners(c, var_idx, owner, right.recParentLocal().?, false, node);
    return checkViaOutlives(c, var_idx, right, false, node);
}

/// Checks the other owners that the local or the value `target` borrows from when it takes a value with the owner
/// `owner`. These are the owners that the statement notes (`noteBorrowValue`) and those that the local `from` lends
/// from (`copyBorrowLoans`). `field` checks them with `checkFieldOwner`.
fn checkOtherOwners(c: *cy.Chunk, target: sema.LocalId, owner: sema.LocalId, from_: ?sema.LocalId, field: bool,
    node: *ast.Node) !void {
    for (c.borrow_pending.items[c.borrow_pending_start..]) |p| {
        if (p.owner >= c.varStack.items.len) continue;
        if (p.place) {
            // A part that points into a local that holds borrows (`H{b: &w.x}`) cannot outlive that local.
            try checkPlaces(c, target, p.owner, field, node);
            continue;
        }
        const other = borrowOwnerOf(c, p.owner);
        if (other == owner) continue;
        try checkOtherOwner(c, target, other, field, node);
    }
    var cur = from_ orelse return;
    var depth: usize = 0;
    while (cur < c.varStack.items.len and cur != owner and cur != target and depth < 16) : (depth += 1) {
        for (c.borrow_loans.items) |loan| {
            if (loan.local != cur) continue;
            const other = borrowOwnerOf(c, loan.owner);
            if (other == owner) continue;
            try checkOtherOwner(c, target, other, field, node);
        }
        cur = c.varStack.items[cur].borrow_via;
    }
}

fn checkOtherOwner(c: *cy.Chunk, target: sema.LocalId, owner: sema.LocalId, field: bool, node: *ast.Node) !void {
    if (field) return checkFieldOwner(c, target, owner, node);
    return checkOwnerOutlives(c, target, owner, node);
}

/// Checks that `target` does not outlive the containers that the value `right` can point to:
/// - A borrow that is read through a borrow container (`&&h`, `&h.r.xs[0]` of `h := Holder{r: &&f}`) can point to the
///   container, so it cannot outlive the container.
/// - A copy of the container (`h2 = h`) or a copy of a borrow that is read out of it (`h.b`) does not point to it and
///   can outlive it. The exception is a container that can hold a borrow of a place in another container
///   (`h := H{b: &w.x}`, `localPlaceFree`). Then the copy cannot outlive the container, and the container cannot outlive
///   the place, so the copy cannot outlive the place either.
/// - A borrow that is read through a borrow local (`&hr.b`, `hr` of `hr := &h`) points into the container that the
///   local points into (`Local.borrow_via`).
fn checkViaOutlives(c: *cy.Chunk, target: sema.LocalId, right: sema.ExprResult, field: bool, node: *ast.Node) !void {
    const start = placeStart(c, right) orelse return;
    return checkPlaces(c, target, start, field, node);
}

/// Returns the local where the search for the locals that the value `expr` can point into starts (`checkPlaces`), or
/// null when the value points only into its owners.
fn placeStart(c: *cy.Chunk, expr: sema.ExprResult) ?sema.LocalId {
    const from = expr.recParentLocal() orelse return null;
    if (expr.resType == .value_local) return if (localPlaceFree(c, from)) null else from;
    // An exclusive borrow that is read out of a container stays bound to the container.
    if (expr.type.info.ex_borrow) return from;
    if (copyOutOf(c, expr) != null) return copyOutStart(c, from, false);
    return from;
}

/// `placeStart` for a copy of a borrow that is read out of memory that the local `from` reaches. The copy points where
/// the borrows that are stored there point: into the owners of the container, or also into the places of a container
/// that can hold them (`localPlaceFree`). A borrow local is followed to the container that it points into. With
/// `spans`, a span (`xs[..1]`) is followed too.
fn copyOutStart(c: *cy.Chunk, from: sema.LocalId, spans: bool) ?sema.LocalId {
    var cur = from;
    var depth: usize = 0;
    while (depth < 16) : (depth += 1) {
        const l = c.varStack.items[cur];
        const pointer = isBorrowLocal(c, cur) or (spans and cy.sema.isSpanLike(c, l.decl_t));
        if (!pointer) break;
        // The local points into its owner or into memory behind a parameter, which hold no places.
        if (l.borrow_via == cy.NullId or l.borrow_via >= c.varStack.items.len) return null;
        cur = l.borrow_via;
    }
    return if (localPlaceFree(c, cur)) null else cur;
}

/// Records where an unwrap capture `|q|` points when it copies the payload of the option `opt`. The payload points
/// where the option or the elements point, not into the local that it is read from, so the capture can outlive that
/// local (`placeStart`). There are two such cases:
/// - The option is a copy of a local or is read out of a container (`if o |q|`, `if h.o |q|`).
/// - `elem_of` is the local that a `for` loop reads the elements of a vector or a span through (`for xs |p|`).
pub fn bindCaptureCopy(c: *cy.Chunk, capture: sema.LocalId, opt: sema.ExprResult, elem_of: ?sema.LocalId) !void {
    const l = &c.varStack.items[capture];
    if (l.parent_local == cy.NullId or l.decl_t.info.ex_borrow) return;
    var start: ?sema.LocalId = undefined;
    if (elem_of) |from| {
        start = copyOutStart(c, from, true);
    } else if (opt.resType == .value_local or copyOutOf(c, opt) != null) {
        start = placeStart(c, opt);
    } else return;
    l.borrow_via = start orelse cy.NullId;
    l.borrow_places = start != null;
    dropPlaceTargets(c, capture);
    if (start) |s| try addPlaceTargets(c, capture, s, true);
}

/// Checks that `target` does not outlive the locals that a value read from or through `start` can point into: `start`
/// and the containers that it was read through (`Local.borrow_via`). A borrow local is not a place itself. It points
/// into its owner or its container. `field` checks them with `checkFieldOwner`.
fn checkPlaces(c: *cy.Chunk, target: sema.LocalId, start: sema.LocalId, field: bool, node: *ast.Node) !void {
    var cur = start;
    var depth: usize = 0;
    while (cur < c.varStack.items.len and depth < 16) : (depth += 1) {
        if (cur != target and !isBorrowLocal(c, cur)) try checkOtherOwner(c, target, cur, field, node);
        cur = c.varStack.items[cur].borrow_via;
    }
}

/// `checkBorrowOutlives` for a borrow assigned to a field or an element (`o.v = View{a: &z}`, `vs[0] = View{a: &z}`,
/// `h.cb = fn() -> int => b.*`). `left` is the left side or the value that has the field or the element. The value
/// lives where the local at the root of the left side keeps it: in the local, or behind the borrow that the local holds.
pub fn checkFieldBorrowOutlives(c: *cy.Chunk, left: sema.ExprResult, right: sema.ExprResult, node: *ast.Node) !void {
    if (!right.type.info.borrow_only) return;
    const owner = borrowOwner(c, right) orelse return;
    var root = left.recParentLocal() orelse return;
    // Through a local that is a borrow (`r := &&o`), the value is in the local it borrows. A borrow container
    // (`o := Outer{v: View{a: &x}}`) keeps the value itself.
    while (c.varStack.items[root].parent_local != cy.NullId) {
        switch (c.varStack.items[root].decl_t.kind()) {
            .borrow, .ex_borrow => root = c.varStack.items[root].parent_local,
            else => break,
        }
    }
    try checkFieldOwner(c, root, owner, node);
    // `addFieldBorrowLoan` copies the loans of a copy.
    try checkOtherOwners(c, root, owner, copySource(c, right), true, node);
    return checkViaOutlives(c, root, right, true, node);
}

/// `checkOwnerOutlives` for the owner of a borrow that is stored in the value at the local `root`.
fn checkFieldOwner(c: *cy.Chunk, root: sema.LocalId, owner: sema.LocalId, node: *ast.Node) !void {
    const root_local = c.varStack.items[root];
    const owner_local = c.varStack.items[owner];
    if (owner != root and root_local.type == .local and root_local.inner.local.isParam and !isScopeParam(c, owner)) {
        switch (root_local.decl_t.kind()) {
            .borrow, .ex_borrow, .pointer => {
                // The value behind a parameter is still there after the call. What another parameter borrows can
                // end before it: the caller knows only that the value can borrow the `scope` argument
                // (`sema_func.ArgBorrows.lendScopeArg`).
                if (owner_local.lifetime.kind == .temp) {
                    return c.reportError("The result cannot borrow from a temporary value.", node);
                }
                return c.reportErrorFmt("The value behind `{}` cannot outlive `{}`.", &.{v(root_local.name()), v(owner_local.name())}, node);
            },
            else => {},
        }
    }
    return checkOwnerOutlives(c, root, owner, node);
}

/// Whether `local` is the `scope` parameter of the function that is checked, and a borrow (`scope p &int`). The
/// caller checks what it borrows against the other borrow arguments. A `scope` parameter that is passed by value is
/// a copy that ends with the call.
fn isScopeParam(c: *cy.Chunk, local: sema.LocalId) bool {
    const proc = c.proc();
    const func = proc.func orelse return false;
    if (!func.isResolved()) return false;
    const idx = func.sig.scope_param_idx;
    if (idx == cy.NullU8 or local != proc.varStart + idx) return false;
    return isBorrowLocal(c, local);
}

fn checkOwnerOutlives(c: *cy.Chunk, var_idx: sema.LocalId, owner: sema.LocalId, node: *ast.Node) !void {
    if (owner == var_idx) return;
    const owner_local = c.varStack.items[owner];
    const local = c.varStack.items[var_idx];
    if (owner_local.lifetime.kind == .temp) {
        return c.reportError("The result cannot borrow from a temporary value.", node);
    }
    if (owner_local.lifetime.kind == .block and local.lifetime.kind == .block and
        owner_local.lifetime.block_depth > local.lifetime.block_depth) {
        return c.reportErrorFmt("`{}` cannot outlive `{}`.", &.{v(local.name()), v(owner_local.name())}, node);
    }
}

/// Reports an exclusive borrow of a constant or of a part of one. A constant is expanded at each use, so `C.inc()` of a
/// `fn (&&P) inc` and `&&C` would change a temporary copy, like an assignment to a part of it
/// (`sema_assign.checkConstPart`). `place_n` is the expression that is borrowed. An element of a vector in the constant
/// (`C.v[0]`) is part of the copy. A place through a pointer that the constant holds (`C.p.*`) is not.
pub fn checkExBorrowConst(c: *cy.Chunk, place: sema.ExprResult, place_n: *ast.Node) !void {
    var cur = place.ir;
    while (true) {
        switch (cur.code) {
            .field => cur = cur.cast(.field).rec,
            .address_of => cur = cur.cast(.address_of).expr,
            .deref => {
                // `v[0]` of a vector is `@index_addr(&v, 0).*`: the element is in the value of `v`.
                const inner = cur.cast(.deref).expr;
                if (inner.code != .call) return;
                const call = inner.cast(.call);
                if (call.numArgs == 0 or !std.mem.eql(u8, call.func.name(), "@index_addr")) return;
                switch (receiverType(call.args[0]).kind()) {
                    .vector, .partial_vector => cur = call.args[0],
                    else => return,
                }
            },
            else => break,
        }
    }
    // The names from the place down to its root: `m.C.p` of a module `m` is `p`, `C`, `m`.
    var path: [16]*ast.Node = undefined;
    var len: usize = 0;
    var root = place_n;
    while (true) {
        switch (root.type()) {
            .group => root = root.cast(.group).child,
            .index_expr => {
                root = root.cast(.index_expr).left;
                len = 0;
            },
            .accessExpr => {
                const access = root.cast(.accessExpr);
                if (access.right.type() != .ident or len == path.len) {
                    len = 0;
                } else {
                    path[len] = access.right;
                    len += 1;
                }
                root = access.left;
            },
            else => break,
        }
    }
    if (root.type() != .ident) return;
    var name = root.cast(.ident).name.slice();
    // The place was looked up already. This lookup does not count as a second use of a local
    // (`sema_stmt.countScopeNameUse`) or a second reference.
    const res = try cy.sema_local.lookupIdent2(c, name, root);
    if (res != .static) return;
    // A constant of a module or a type (`m.C`, `T.C`). `path` holds only the names since the last index: a constant is
    // not found behind one.
    var sym = res.static;
    var whole = ungrouped(place_n) == root;
    while (sym.type != .const_) {
        if (len == 0) return;
        len -= 1;
        const next_n = path[len];
        name = next_n.cast(.ident).name.slice();
        sym = (try c.getResolvedSym(sym, name, next_n)) orelse return;
        whole = len == 0 and wholePlace(place_n, next_n);
    }
    const part = if (whole) "" else "a part of ";
    return c.reportErrorFmt("Cannot exclusively borrow {}the constant `{}`, which is copied at each use. Declare it with `global` to change it.", &.{v(part), v(name)}, place_n);
}

/// Whether `place_n` is the access that ends with the name `last` (`m.C`, `(m.C)`), not a part of what it names.
fn wholePlace(place_n: *ast.Node, last: *ast.Node) bool {
    const cur = ungrouped(place_n);
    return cur.type() == .accessExpr and cur.cast(.accessExpr).right == last;
}

fn ungrouped(node: *ast.Node) *ast.Node {
    var cur = node;
    while (cur.type() == .group) cur = cur.cast(.group).child;
    return cur;
}

pub fn sema_ex_borrow2(c: *cy.Chunk, child: sema.ExprResult, ex_borrow_t: *cy.Type, node: *ast.Node) !sema.ExprResult {
    try checkPayloadSlotBorrow(c, child.ir, node, true);
    return semaExBorrowNoPayload(c, child, ex_borrow_t, node);
}

/// `sema_ex_borrow2` for the implicit receiver of a method (`T -> &&T`), whose payload check waits for the callee: a
/// method that is not `scope` keeps no borrow of the payload after the call (`sema_func.checkScopeReceiver`).
pub fn semaExBorrowNoPayload(c: *cy.Chunk, child: sema.ExprResult, ex_borrow_t: *cy.Type, node: *ast.Node) !sema.ExprResult {
    try sema_access.checkPartialMoveWhole(c, child, "borrow", node);
    try sema_move.checkSharedCaptureBorrow(c, child, node);
    const eff_child = try sema_move.semaEnsureAddressable(c, child, node);

    // Before the owner is looked up: an element of a span (`&&xs[0]` of `xs [&]T`) has none.
    try checkNoWriteThroughShared(c, eff_child.ir, "borrow exclusively", node);
    const parent_local = eff_child.recParentLocal() orelse hold: {
        if (c.global_take_rec == node and c.global_take == null and eff_child.addressable) {
            if (try sema_move.takeGlobal(c, eff_child, node)) |local_res| {
                return sema_ex_borrow2(c, local_res, ex_borrow_t, node);
            }
        }
        if (try holdRefTarget(c, eff_child.ir, node)) |id| break :hold id;
        if (globalPlaceRoot(eff_child.ir)) |global_ir| {
            // A global lives until the program ends, so a borrow of a place in its own memory cannot dangle. A
            // function that holds the borrow can still reach the global by its name, so only a value that owns no
            // memory is lent: an assignment to the global then frees nothing that the borrow points into. A value that
            // holds a case (`Type.holdsUnsafeCase`) is not either: another case takes away the payload (N-231).
            if (!eff_child.type.isBorrowMarked() and !eff_child.type.info.borrow_only) {
                const addr_of = try c.ir.newExpr(.address_of, ex_borrow_t, node, .{
                    .expr = eff_child.ir,
                });
                var res = sema.ExprResult.init2(addr_of);
                res.data.value.parent_local = null;
                return res;
            }
            return reportGlobalExBorrow(c, global_ir, eff_child.type, node);
        }
        if (borrowsIntoGlobalBuffer(c, eff_child.ir)) {
            // A type without an empty value cannot be taken out for the call (`sema_move.takeGlobal`).
            const place = c.nodeString(node);
            return c.reportErrorFmt("Cannot exclusively borrow `{}`, a value inside a list or a map that a global holds. The function that gets the borrow can change the global by its name and move the value. Assign to its fields in place, or copy the value into a local and assign it back: `v := {}`, change `v`, `{} = v`.", &.{v(place), v(place), v(place)}, node);
        }
        return c.reportError("Expected parent local.", node);
    };

    try checkExclusiveBorrowOfField(c, parent_local, borrowField(c, eff_child), false, node);
    if (c.call_arg_borrows.items.len > 0) {
        // An argument before this one in an outer call borrows into the memory of the local
        // (`two(&xs[0], grow(&&xs))`). The call that gets this borrow can grow or clear the local and move that memory.
        // A receiver's place is found after its arguments, so it does not count.
        const owner = borrowOwnerOf(c, parent_local);
        const field = borrowField(c, eff_child);
        // The arguments of the same call are checked together (`sema_func.ArgBorrows.check`).
        for (c.call_arg_borrows.items[0..@min(c.call_arg_borrows_call, c.call_arg_borrows.items.len)]) |h| {
            if (h.local != owner or !h.into or h.receiver) continue;
            if (h.field < sema.borrow_field_whole and field < sema.borrow_field_whole and h.field != field) continue;
            return c.reportErrorFmt("Cannot borrow `{}` exclusively in a call that also borrows `{}`. The call can grow or clear it and move what the borrow points to. Read `{}` into a local first.", &.{v(trimBorrowText(c.nodeString(node))), v(heldBorrowName(c, h)), v(heldBorrowName(c, h))}, node);
        }
        try checkOuterHeld(c, owner, field, node);
    }
    // A function that gets the exclusive borrow can store in the container a borrow of a place in another container.
    // This does not apply to a value that holds no borrows, or when the borrow goes straight to a `&&T` parameter of a
    // call: the callee stores only its `scope` argument there, and the call records what that points into.
    const place = if (isBorrowLocal(c, parent_local)) c.varStack.items[parent_local].borrow_via else parent_local;
    const can_store = eff_child.type.info.borrow_only and c.ex_borrow_arg != node;
    if (can_store and place != cy.NullId and place < c.varStack.items.len) {
        c.varStack.items[place].borrow_places = true;
        try addPlaceTarget(c, place, cy.NullId);
    }

    const addr_of = try c.ir.newExpr(.address_of, ex_borrow_t, node, .{
        .expr = eff_child.ir,
    });
    var res = sema.ExprResult.init2(addr_of);
    res.data.value.parent_local = parent_local;
    return res;
}

/// Keeps the target of a reference that no local holds alive while a place in it is borrowed (`acc.*` of a captured
/// `acc ^T`, `G.*` of a global `G ^T`). The reference is copied into a hidden local, which is the owner of the borrow.
/// Without it, a function that holds the borrow could assign `G` and free the target. Returns the hidden local, or null
/// for a place that is not behind such a reference.
fn holdRefTarget(c: *cy.Chunk, expr: *ir.Expr, node: *ast.Node) !?sema.LocalId {
    var cur = expr;
    while (true) {
        switch (cur.code) {
            .field => {
                const field = cur.cast(.field);
                // A field read through the reference itself (`p.x` of a captured `p ^P`), like `p.*.x` below.
                if (field.rec.type.isRefPointer() and (field.rec.code == .captured or field.rec.code == .global)) {
                    const ref = field.rec;
                    const copy = try sema_expr.sema_copy(c, sema.ExprResult.init(ref, ref.type), node);
                    const local = try sema_local.declareHiddenLocal(c, "_ref", ref.type, copy, node);
                    const local_res = try sema_expr.semaLocal(c, local.id, node);
                    field.rec = local_res.ir;
                    return local.id;
                }
                cur = field.rec;
                switch (cur.type.kind()) {
                    .pointer, .borrow, .ex_borrow => if (!cur.type.isRefPointer()) return null,
                    else => {},
                }
            },
            .deref => {
                const deref = cur.cast(.deref);
                const ref = deref.expr;
                if (!ref.type.isRefPointer()) return null;
                switch (ref.code) {
                    .captured, .global => {},
                    else => return null,
                }
                const copy = try sema_expr.sema_copy(c, sema.ExprResult.init(ref, ref.type), node);
                const local = try sema_local.declareHiddenLocal(c, "_ref", ref.type, copy, node);
                const local_res = try sema_expr.semaLocal(c, local.id, node);
                deref.expr = local_res.ir;
                return local.id;
            },
            else => return null,
        }
    }
}

/// Whether `expr` borrows into the memory that a global list or map manages: through a `scope` call on a global
/// (`&G[k]`, `&G.xs[0]`), or the result of a call that took the global (`G.get_or_put(k, v)`,
/// `sema_move.restoreGlobal`). Any call can change the global and move that memory, so such a borrow is used in the
/// statement that takes it.
pub fn borrowsIntoGlobalBuffer(c: *cy.Chunk, expr: *ir.Expr) bool {
    return borrowsIntoGlobalBuffer2(c, expr, false, 0, false, null);
}

/// Whether `expr` borrows into a list or a map that a global holds through a hidden local that the runtime check cannot
/// mark. The hidden local holds the value of a branch (`if (c) &G.xs[0] else ...`) or the result of a call that took
/// the global (`G.get_or_put(k, v)`). A path from the global itself (`&G.xs[0]`) is marked while a call holds it
/// (`sema_alias.markCallArgs`).
pub fn borrowsIntoGlobalBufferByLocal(c: *cy.Chunk, expr: *ir.Expr) bool {
    return borrowsIntoGlobalBuffer2(c, expr, false, 0, true, null);
}

/// `borrowsIntoGlobalBuffer` that also sets `root` to the global (`.global`) that the borrow is in, when the path
/// starts at the global. For a path through a hidden local, `root` is null (`sema_alias.markLoopBranches` ·
/// `borrowsIntoGlobalBufferByLocal`).
pub fn globalBufferRoot(c: *cy.Chunk, expr: *ir.Expr, root: *?*ir.Expr) bool {
    return borrowsIntoGlobalBuffer2(c, expr, false, 0, false, root);
}

fn borrowsIntoGlobalBuffer2(c: *cy.Chunk, expr: *ir.Expr, through_call_: bool, depth: usize, by_local: bool, root: ?*?*ir.Expr) bool {
    var cur = expr;
    var through_call = through_call_;
    var steps: usize = 0;
    while (steps < 64 and depth < 8) : (steps += 1) {
        switch (cur.code) {
            .address_of => cur = cur.cast(.address_of).expr,
            .deref => cur = cur.cast(.deref).expr,
            .field => cur = cur.cast(.field).rec,
            .unwrap_nz => cur = cur.cast(.unwrap_nz).option,
            // The payload of an option (`(if (c) ?&H(&G) else none).?`, N-53).
            .unwrap_addr => cur = cur.cast(.unwrap_addr).choice,
            // A borrow given as an option (`?&str(G.fst())`) or as a struct literal (`W{p: G.fst()}`).
            .lift => cur = cur.cast(.lift).child,
            .init_case => cur = cur.cast(.init_case).child,
            // An option or a struct literal that holds such a borrow (`W{p: &G.xs[0]}`).
            .init => {
                const init = cur.cast(.init);
                for (init.args[0..init.nargs]) |arg| {
                    if (borrowsIntoGlobalBuffer2(c, arg, through_call, depth + 1, by_local, root)) return true;
                    // Only the path that borrows names the global.
                    if (root) |r| r.* = null;
                }
                return false;
            },
            .call => {
                const call = cur.cast(.call);
                if (call.numArgs == 0) return false;
                const scope_idx = call.func.sig.scope_param_idx;
                if (scope_idx == cy.NullU8 or scope_idx >= call.numArgs) {
                    // A conversion to an option (`?&str(&G.items()[0])`) and the element of a span
                    // (`&G.items()[0]` reads `@index_addr(&_temp, 0).*`, N-45) point where their argument points.
                    if (!cy.sema_alias.isOptionInit(c, cur) and !cy.sema_alias.isSpanIndex(c, cur)) return false;
                    cur = call.args[0];
                    continue;
                }
                // The result borrows what the `scope` argument borrows, also when it is not the first one
                // (`pick2(1, &G.xs[0])`).
                cur = call.args[scope_idx];
                // The elements of a `[N]T` are in the place itself (`globalPlaceRoot`).
                const in_place = cur.code == .address_of and switch (cur.cast(.address_of).expr.type.kind()) {
                    .vector, .partial_vector => true,
                    else => false,
                };
                if (!in_place) through_call = true;
            },
            .global => {
                const res = through_call and !by_local;
                if (root) |r| r.* = if (res) cur else null;
                return res;
            },
            .local => {
                // A hidden local of the statement that holds the result of a `scope` call (`&G.items()[0]`).
                if (cy.sema_alias.tempCallOf(c, cur)) |src| {
                    cur = src;
                    continue;
                }
                // The newest local with the IR id: the hidden local of a branch expression is dead once read.
                const decl = cy.sema_alias.declOfIrLocal(c, cur) orelse return false;
                if (root) |r| r.* = null;
                if (std.mem.indexOfScalar(*ir.Stmt, c.global_take_res.items, decl) != null) return true;
                // A branch value that borrows a place of the global itself: what a `scope` call reads through it counts
                // (N-50).
                return through_call and std.mem.indexOfScalar(*ir.Stmt, c.global_place_res.items, decl) != null;
            },
            else => return false,
        }
    }
    // A path too long to follow is taken as one that borrows there, with no global to mark.
    if (root) |r| r.* = null;
    return true;
}

/// Whether `expr` is read out of the hidden local of a branch expression with a branch that borrows into a global list
/// or map through a hidden local of its own (`Chunk.global_unmarked_res`).
pub fn borrowsIntoUnmarkedBranch(c: *cy.Chunk, expr: *ir.Expr) bool {
    var cur = expr;
    var steps: usize = 0;
    while (steps < 64) : (steps += 1) {
        switch (cur.code) {
            .address_of => cur = cur.cast(.address_of).expr,
            .deref => cur = cur.cast(.deref).expr,
            .field => cur = cur.cast(.field).rec,
            .unwrap_nz => cur = cur.cast(.unwrap_nz).option,
            .unwrap_addr => cur = cur.cast(.unwrap_addr).choice,
            .lift => cur = cur.cast(.lift).child,
            .init_case => cur = cur.cast(.init_case).child,
            .init => {
                const init = cur.cast(.init);
                for (init.args[0..init.nargs]) |arg| {
                    if (borrowsIntoUnmarkedBranch(c, arg)) return true;
                }
                return false;
            },
            .call => {
                const call = cur.cast(.call);
                if (call.numArgs == 0) return false;
                cur = borrowSource(call);
            },
            .local => {
                if (cy.sema_alias.tempCallOf(c, cur)) |src| {
                    cur = src;
                    continue;
                }
                const decl = cy.sema_alias.declOfIrLocal(c, cur) orelse return false;
                return std.mem.indexOfScalar(*ir.Stmt, c.global_unmarked_res.items, decl) != null;
            },
            else => return false,
        }
    }
    return true;
}

/// Whether a place of a global that `expr` borrows (`borrowsGlobalPlace`) manages memory (`&G`, `&G.xs`, not `&G.n`).
fn storesManagedGlobal(expr: *ir.Expr) bool {
    var cur = expr;
    var steps: usize = 0;
    while (steps < 16) : (steps += 1) {
        switch (cur.code) {
            .address_of => return cur.cast(.address_of).expr.type.isManaged(),
            .lift => cur = cur.cast(.lift).child,
            .init_case => cur = cur.cast(.init_case).child,
            .init => {
                const init = cur.cast(.init);
                for (init.args[0..init.nargs]) |arg| {
                    if (storesManagedGlobal(arg)) return true;
                }
                return false;
            },
            .call => {
                const call = cur.cast(.call);
                if (call.numArgs == 0) return true;
                cur = borrowSource(call);
            },
            // An inner branch value: taken as managed.
            else => return true,
        }
    }
    return true;
}

/// Whether the value `expr` borrows a place of a global itself (`&G.xs`, `?&[]str(&G.xs)`). The memory of that place
/// stays, though what the place manages can move.
pub fn borrowsGlobalPlace(c: *cy.Chunk, expr: *ir.Expr) bool {
    var cur = expr;
    while (true) {
        switch (cur.code) {
            .lift => cur = cur.cast(.lift).child,
            .init_case => cur = cur.cast(.init_case).child,
            .init => {
                const init = cur.cast(.init);
                for (init.args[0..init.nargs]) |arg| {
                    if (borrowsGlobalPlace(c, arg)) return true;
                }
                return false;
            },
            .call => {
                if (!cy.sema_alias.isOptionInit(c, cur)) return false;
                cur = cur.cast(.call).args[0];
            },
            .address_of => return globalPlaceRoot(cur.cast(.address_of).expr) != null,
            // An inner branch value that does (`if (c) (if (d) &G else &G) else &loc`, N-53).
            .local => {
                const decl = cy.sema_alias.declOfIrLocal(c, cur) orelse return false;
                return std.mem.indexOfScalar(*ir.Stmt, c.global_place_res.items, decl) != null;
            },
            else => return false,
        }
    }
}

pub fn reportGlobalBufferBorrow(c: *cy.Chunk, node: *ast.Node) anyerror {
    return c.reportErrorFmt("`{}` borrows into a list or a map that a global holds, but a call can change the global and move what the borrow points to. Use the borrow in the statement that takes it (`G[k] += v`, `G.get_or_put(k, v).* += 1`), or copy the value.", &.{v(c.nodeString(node))}, node);
}

/// The global that `expr` is a place in, through the fields and the `[N]T` elements stored in the global itself.
/// Null for a place behind a pointer, a borrow, a reference or the buffer of a list (`G.xs[0]`): an assignment to
/// the global can free that memory.
pub fn globalPlaceRoot(expr: *ir.Expr) ?*ir.Expr {
    var cur = expr;
    while (true) {
        switch (cur.code) {
            .global => return cur,
            .field => {
                cur = cur.cast(.field).rec;
                switch (cur.type.kind()) {
                    .pointer, .borrow, .ex_borrow => return null,
                    else => if (cur.type.isRefPointer()) return null,
                }
            },
            .deref => {
                // `A[i]` of a vector is `@index_addr(&A, i).*`.
                const inner = cur.cast(.deref).expr;
                if (inner.code != .call) return null;
                const call = inner.cast(.call);
                if (call.numArgs == 0 or call.func.sig.scope_param_idx != 0) return null;
                const rec = call.args[0];
                if (rec.code != .address_of) return null;
                const rec_t = rec.cast(.address_of).expr.type;
                if (rec_t.kind() != .vector and rec_t.kind() != .partial_vector) return null;
                cur = rec.cast(.address_of).expr;
            },
            else => return null,
        }
    }
}

fn reportGlobalExBorrow(c: *cy.Chunk, global_ir: *ir.Expr, type_: *cy.Type, node: *ast.Node) anyerror {
    const name = global_ir.cast(.global).sym.name();
    const type_name = try c.sema.allocTypeName(type_);
    defer c.alloc.free(type_name);
    if (!type_.isManaged()) {
        // A value that holds a case (`Type.holdsUnsafeCase`, N-231).
        return c.reportErrorFmt("Cannot exclusively borrow the global `{}`. A function could reach it by its name while it holds the borrow, and an assignment to it would put another case under a borrow into the payload of `{}`. Copy it into a local and assign it back: `g := {}`, change `g`, `{} = g`.", &.{v(name), v(type_name), v(name), v(name)}, node);
    }
    return c.reportErrorFmt("Cannot exclusively borrow the global `{}`. A function could reach it by its name while it holds the borrow, and an assignment to it frees the memory that `{}` owns. Copy it into a local and assign it back: `g := {}`, change `g`, `{} = g`.", &.{v(name), v(type_name), v(name), v(name)}, node);
}

pub fn sema_ex_borrow(c: *cy.Chunk, child: sema.ExprResult, node: *ast.Node) !sema.ExprResult {
    const borrow_ex_t = try sema.get_ex_borrow_type(c, child.type);
    return sema_ex_borrow2(c, child, borrow_ex_t, node);
}

/// Returns the value for an argument that is only read (`#[view] fn print(x %T)`, interpolation). A variable or a field
/// that cannot be copied is borrowed instead of moved, and an exclusive borrow `&&T` is read as a shared `&T`.
pub fn semaViewArg(c: *cy.Chunk, res: sema.ExprResult, node: *ast.Node) !sema.ExprResult {
    if (res.type.kind() == .ex_borrow) {
        const place = try cy.sema_expr.semaDeref(c, res, node);
        return semaBorrow(c, place, node);
    }
    if (res.addressable and !res.owned and res.type.info.no_copy) {
        return semaBorrow(c, res, node);
    }
    return res;
}

/// Whether a write of a value of type `t` is not checked against a borrow of its payload (`sema_assign.staticCaseCheck`
/// is false) although the payload holds a borrow: an option or a choice that holds only borrows (`?&int`, `?P2` of
/// `P2{a &int}`, `case r &int`). The borrow checker takes such a value as the borrows that it holds (N-232).
pub fn uncheckedBorrowPayload(t_: *cy.Type) bool {
    const t = if (isBorrowType(t_)) t_.getRefLikeChild() orelse t_ else t_;
    if (t.isManaged() or !t.info.borrow_only or t.kind() == .struct_t) return false;
    return t.holdsUnsafeCase(0);
}

/// The option or the choice whose payload `expr` reads in place (`w.?`, the payload of `b` in a `switch`), if any.
fn payloadContainer(expr: *ir.Expr) ?*ir.Expr {
    switch (expr.code) {
        .unwrap_nz => return expr.cast(.unwrap_nz).option,
        .case => return expr.cast(.case).child,
        .deref => {
            const inner = expr.cast(.deref).expr;
            if (inner.code != .unwrap_addr) return null;
            const choice = inner.cast(.unwrap_addr).choice;
            return if (choice.code == .address_of) choice.cast(.address_of).expr else choice;
        },
        else => return null,
    }
}

/// Rejects a borrow of a place in the payload of an option or a choice when an assignment to that option or choice is
/// not checked against it (`uncheckedBorrowPayload`): `p := &w.?` then `w = none` would leave `p` pointing at a
/// payload that is gone. The place can be further inside the payload (`&w.?.a`, an element of a vector in it), up to
/// where the path leaves the memory of the option through a borrow or a pointer. A place of plain data reads as some
/// value of its type after another case is written, but an `exclusive` borrow of it would write a borrow of the other
/// case (`p := &&b.!n` then `b = B.r(&m)`).
pub fn checkPayloadSlotBorrow(c: *cy.Chunk, child: *ir.Expr, node: *ast.Node, exclusive: bool) !void {
    if (!exclusive and child.type.isPlainData(0)) return;
    var cur = child;
    var n: usize = 0;
    while (n < 64) : (n += 1) {
        if (payloadContainer(cur)) |container| {
            if (uncheckedBorrowPayload(container.type)) {
                const text = trimBorrowText(c.nodeString(node));
                // The unwrap of a `?.` chain (`w?.slot()`) has the node of the `?`.
                if (std.mem.eql(u8, text, "?")) {
                    return c.reportError("Cannot borrow the payload of a `?.` chain in place: it is in the payload of an option or a choice that holds borrows and no managed value, and an assignment to that option or choice is not checked against a borrow of its payload. Copy it instead.", node);
                }
                return c.reportErrorFmt("Cannot borrow `{}` in place: it is in the payload of an option or a choice that holds borrows and no managed value, and an assignment to that option or choice is not checked against a borrow of its payload. Copy it instead.", &.{v(text)}, node);
            }
            cur = container;
            continue;
        }
        switch (cur.code) {
            .field => {
                cur = cur.cast(.field).rec;
                // A field read through a borrow or a pointer (`p.?.b.its` of `b &D`) is in other memory.
                switch (cur.type.kind()) {
                    .pointer, .borrow, .ex_borrow, .borrow_trait => return,
                    else => {},
                }
            },
            .deref => {
                // An element of a vector in place (`@index_addr`). Any other dereference leaves the memory.
                const inner = cur.cast(.deref).expr;
                if (inner.code != .call) return;
                const call = inner.cast(.call);
                if (call.numArgs == 0 or !cy.sema_alias.builtinIndex(c, call.func)) return;
                var rec = call.args[0];
                if (rec.code == .address_of) rec = rec.cast(.address_of).expr;
                const rec_t = rec.type;
                if (rec_t.kind() != .vector and rec_t.kind() != .partial_vector) return;
                cur = rec;
            },
            else => return,
        }
    }
}

pub fn semaBorrow(c: *cy.Chunk, child: sema.ExprResult, node: *ast.Node) !sema.ExprResult {
    try sema_access.checkPartialMoveWhole(c, child, "borrow", node);
    try checkPayloadSlotBorrow(c, child.ir, node, false);
    // Assign expression to a temp to extend the lifetime.
    const eff_child = try sema_move.semaEnsureAddressable(c, child, node);
    const borrow_t = try sema.getBorrowType(c, eff_child.type);
    const addr_of = try c.ir.newExpr(.address_of, borrow_t, node, .{
        .expr = eff_child.ir,
    });
    var res = sema.ExprResult.init2(addr_of);
    if (eff_child.recParentLocal()) |parent_local| {
        // Counted only when stored in a local (`bindBorrowLocal`). A temporary borrow ends with its statement.
        try checkSharedBorrowOf(c, parent_local, node);
        res.data.value.parent_local = parent_local;
    } else {
        res.data.value.parent_local = null;
    }
    return res;
}
