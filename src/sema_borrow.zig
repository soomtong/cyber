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

pub fn borrowOwnerOf(c: *cy.Chunk, local: sema.LocalId) sema.LocalId {
    var owner = local;
    while (c.varStack.items[owner].parent_local != cy.NullId) {
        owner = c.varStack.items[owner].parent_local;
    }
    return owner;
}

/// The template instance whose declaration or body is being checked, if any: the innermost resolve context that
/// belongs to one, else the innermost proc. A lambda in a body belongs to no instance, so the procs are walked outward.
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

/// Of two borrow owners, the one that goes out of scope first. A value that borrows from both (a borrow container
/// literal, a pinned closure) lives only as long as that one. Of two locals of one block, the one declared later goes
/// first (a body local before a parameter).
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

/// A `scope` function returns a borrow (or a value that holds one: `?&T`, `!&T`, a borrow container) only from its
/// `scope` parameter. Every owner of the value counts: the owner of the result, the other owners that the branches of
/// the expression note from `pending_start` on (`if c: &p[0] else &y`), and the loans of a returned local.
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

    if (borrowOwner(c, expr)) |owner| {
        if (owner != param) return reportReturnOwner(c, param, node);
    } else if (isBorrowType(expr.type)) {
        return c.reportError("Expected parent lifetime local.", node);
    }
    // The value can not point into a local of the function: a place in a local (`&w.x`, also of a parameter that is
    // passed by value), or a borrow that a local container holds of one (`h := H{b=&w.x}`, `placeStart`).
    if (pointsIntoFrame(c, expr) or hasPlaces(c, returnPlaceStart(c, expr))) return reportReturnOwner(c, param, node);
    // The loans of a local that the value copies or is read out of, and of the containers it was read through.
    if (copySource(c, expr)) |from| {
        var cur = from;
        var depth: usize = 0;
        while (cur < c.varStack.items.len and depth < 16) : (depth += 1) {
            for (c.borrow_loans.items) |loan| {
                if (loan.local != cur) continue;
                if (borrowOwnerOf(c, loan.owner) != param) return reportReturnOwner(c, param, node);
            }
            cur = c.varStack.items[cur].borrow_via;
        }
    }
    for (c.borrow_pending.items[pending_start..]) |p| {
        if (p.owner >= c.varStack.items.len) continue;
        if (p.place or borrowOwnerOf(c, p.owner) != param) return reportReturnOwner(c, param, node);
    }
    try cy.sema_alias.checkReturnHops(c, expr, pending_start, param, node);
}

/// `placeStart` for a returned value that is no borrow of a place in a local (`pointsIntoFrame`). A value that a
/// `scope` call gives from a local that is passed by value (`self[a..b]` of `scope Span`) points where the borrows of
/// the local point.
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

/// Whether `expr` is a borrow of a place in the memory of a local itself (`&w.x`, `&h` of a parameter `h H`), not
/// behind a borrow, a pointer or a reference that the local holds.
fn pointsIntoFrame(c: *cy.Chunk, expr: sema.ExprResult) bool {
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
    const param_name = c.varStack.items[param].name();
    return c.reportErrorFmt("Expected to return a borrow from the same scope as `{}`.", &.{v(param_name)}, node);
}

/// Notes the owner of a borrow that becomes a part of a value (a field of a literal, a branch of an `if` expression, a
/// capture), for the local that the value is bound to in this statement.
pub fn noteBorrowOwner(c: *cy.Chunk, owner: ?sema.LocalId, ex: bool) !void {
    const o = owner orelse return;
    try c.borrow_pending.append(c.alloc, .{ .owner = o, .ex = ex });
}

/// Notes that a part of the value borrows through the reference `ref` other than the `scope` parameter
/// (`sema_alias.valueDeep`).
fn noteDeep(c: *cy.Chunk, ref: ?*ir.Expr) !void {
    const r = ref orelse return;
    try c.borrow_pending.append(c.alloc, .{ .owner = cy.NullId, .ex = false, .deep = r });
}

/// The first part of the value that the statement builds from `start` on that borrows through a reference other
/// than the `scope` parameter (`noteDeep`).
pub fn pendingDeep(c: *cy.Chunk, start: usize) ?*ir.Expr {
    for (c.borrow_pending.items[@min(start, c.borrow_pending.items.len)..]) |p| {
        if (p.deep) |ref| return ref;
    }
    return null;
}

/// `noteBorrowOwner` for the part `arg` of a value. A copy of a value that holds borrows (`h`, `h.b`) also notes the
/// other owners that it lends from, and a part that can point into a local that holds borrows itself notes that local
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

/// The local that a copy of a borrow value is read out of: `h` of `h.b`, `h.inner.b`, `xs[i]` and `pp.*`. The value is
/// read from memory that the local reaches (also through a `scope` result such as `@index_addr`), so it points where
/// the borrows that are stored there point, not into the local. Null for a borrow of a place (`&h.b`), a `scope` call
/// that gives a borrow (`h.get()`, which can point into `h`), a copy of the whole local and any other value.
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

/// The local that `expr` copies the value of, or reads a copy of a borrow out of (`copyOutOf`).
fn copySource(c: *cy.Chunk, expr: sema.ExprResult) ?sema.LocalId {
    if (expr.resType == .value_local) return expr.data.value_local;
    return copyOutOf(c, expr);
}

/// `copyOutOf` for a local that is a borrow container and points only into its owners (`localPlaceFree`). A copy that
/// is read out of it borrows its owners, and can outlive the container. A copy that is read through a borrow
/// (`hr.b` of `hr := &h`) already borrows the owner of `hr`.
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
        // A copy that is read through a borrow (`hr.b` of `hr := &h`) points where the borrows of the container that
        // the borrow points into point.
        return copyOutStart(c, from, false) == null;
    }
    if (expr.resType == .value_local or copyOutOf(c, expr) != null) return localPlaceFree(c, from);
    if (isBorrowLocal(c, from)) return localPlaceFree(c, from);
    return c.varStack.items[from].parent_local == cy.NullId;
}

/// The owner of a value that one of several branches gives (an `if` or `switch` expression, the two sides of `?else`
/// and `!else`), joined with the owner `cur` of the branches before it. The result lives as long as the owner that goes
/// out of scope first, and the other owners are loans of the local that the result is bound to.
pub fn joinBranchOwner(c: *cy.Chunk, cur: ?sema.LocalId, res: sema.ExprResult) !?sema.LocalId {
    if (!res.type.info.borrow_only) return cur;
    const owner = borrowOwner(c, res);
    try noteBorrowValue(c, res);
    try cy.sema_alias.noteBranchValue(c, res);
    return shorterOwner(c, cur, owner);
}

/// `joinBranchOwner` for the value of a branch whose locals start at `branch_var_start` and end with the branch (the
/// two sides of an `if` expression, the default of `?else` and `!else`). A borrow of one of them, such as the vector of a
/// literal (`if (c) {1, 2} else {3}` for `[&]int`) or a temporary (`if (c) [2]int{1, 2}[..] else ...`), would dangle.
pub fn joinBranchBodyOwner(c: *cy.Chunk, cur: ?sema.LocalId, res: sema.ExprResult, branch_var_start: usize, node: *ast.Node) !?sema.LocalId {
    if (res.type.info.borrow_only) {
        if (borrowOwner(c, res)) |owner| {
            if (owner >= branch_var_start) {
                return c.reportError("The value of a branch can not borrow from a temporary value of the branch. Keep the value in a local before the expression.", node);
            }
        }
    }
    return joinBranchOwner(c, cur, res);
}

/// `joinBranchOwner` for the body of a `switch` case. A borrow of a local of the case (`case .one |v| => &v`) ends
/// with the case, so the result can not hold it.
pub fn joinCaseOwner(c: *cy.Chunk, cur: ?sema.LocalId, res: sema.ExprResult, case_var_start: usize, node: *ast.Node) !?sema.LocalId {
    if (res.type.info.borrow_only) {
        if (borrowOwner(c, res)) |owner| {
            if (owner >= case_var_start) {
                const name = c.varStack.items[owner].name();
                return c.reportErrorFmt("The result of `switch` can not outlive `{}`.", &.{v(name)}, node);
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

/// Whether the borrow `o` is one of `before`: of the same owner, field and access.
fn heldBefore(before: []const HeldOwner, o: HeldOwner) bool {
    for (before) |b| {
        if (b.owner != o.owner or (o.ex and !b.ex)) continue;
        if (b.field >= sema.borrow_field_whole or b.field == o.field) return true;
    }
    return false;
}

/// The checker goes through a loop body once, with the borrows that the locals hold when the loop begins. A local
/// declared before the loop that gets a borrow of another owner (or another field of one) in the body
/// (`t = &s2[0]`) holds it when the next iteration begins, which the pass does not see (N-46). So when the local gains
/// a borrow that it did not hold before (`before`, `heldOwners`), it is an error in two cases:
/// - a loop around it names the local again (`loopNamesAgain`): a statement before the assignment could copy the
///   borrow to a local that the checker thinks borrows the old owner (`q = t`), or read it.
/// - the loop names the new owner outside the assignment (`loopNamesOwner`): a statement before the assignment could
///   change the owner while the local borrows it (`if i == 1: s2 = {...}`). An owner that a hidden local of the loop
///   statement or of one around it borrows (`_iterable` of `for ys |&y|`) can not change in the loop.
/// `written` is the local that the statement names when it differs from `id` (`hr.b = &s` stores into the container
/// that `hr` points into).
pub fn checkLoopOwners(c: *cy.Chunk, id: sema.LocalId, written: sema.LocalId, before: []const HeldOwner, node: *ast.Node) !void {
    const start = c.proc().block_start;
    const loop = c.loopBlock(start) orelse return;
    if (id >= c.semaBlocks.items[loop].varStart) return;
    var held = try heldOwners(c, id);
    defer held.deinit(c.alloc);
    // Every owner that the statement gave (`prev = if (c) x else &d[0]`): one that the loop may carry does not hide
    // another.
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
            return c.reportErrorFmt("`{}` gets a borrow of `{}` in this loop that it did not hold when the loop began, and the loop uses `{}` again: the next iteration would use that borrow before the checker sees it. Declare `{}` in the loop, or keep an index or a reference (`^T`) instead.", &.{v(name), v(owner_name), v(name), v(name)}, node);
        }
        if (!heldByHidden(c, gained, b.varStart) and try loopNamesOwner(c, b.node, gained, node)) {
            return c.reportErrorFmt("`{}` gets a borrow of `{}` in this loop that it did not hold when the loop began, and the loop names `{}` elsewhere: the next iteration could change `{}` before the checker sees the borrow. Declare `{}` in the loop, or keep an index or a reference (`^T`) instead.", &.{v(name), v(owner_name), v(owner_name), v(owner_name), v(name)}, node);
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
/// the assignment, which is safe when:
/// - the iterable of a loop around the assignment (`_iterable`, `heldByHidden`) borrows `gained` for the whole loop, so
///   nothing in the loop changes or moves it;
/// - the loop names no other local declared before it that can hold a borrow, so no statement before the assignment
///   passes the unseen borrow to a local that outlives the iteration (`keep = prev`, `set(&&w, prev)`), and nothing
///   points into `id` (`isPointedInto`);
/// - in a `scope` function, `gained` is the `scope` parameter, the only owner that a returned borrow can have.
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
    // The locals declared after the iterable that borrows `gained` (the captures of the loop around, `for it.tags`
    // in `for p.items |&it|`) end with that loop, during which `gained` can not change: a copy of the borrow into
    // them does not outlive it. `gained` itself (`self` of `for self.items |&it|`) is borrowed by the loop and can
    // not take a borrow either.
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
/// (`codeText`), or null when it can not be told.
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

/// Blanks the single-line string that starts at `start` (a quote) inside an interpolation, its own interpolations
/// kept, and returns the index after it.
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

/// How many times the code `text` (`codeText`) names the local `name`. A field name of a literal (`P{hit=1}`) is no
/// name of a local.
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

/// Whether the word at `start..end` of `text` is followed by `=` (not `==`) inside a `{...}` literal.
fn isLiteralFieldName(text: []const u8, start: usize, end: usize) bool {
    var j = end;
    while (j < text.len and text[j] == ' ') j += 1;
    if (j >= text.len or text[j] != '=' or (j + 1 < text.len and text[j + 1] == '=')) return false;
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
/// it (`isPointedInto`), or this can not be told.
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

/// Whether the loop statement `loop` names the local `owner` outside the expression `node` that gave the borrow, or
/// this can not be told.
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
/// function, a failed match). Their owners are removed with them or were not counted for good.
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

/// A borrow that is stored in a field or an element of a local (`h.r = &&f`) is a loan of the value that has the
/// field, until that value goes out of scope.
pub fn addFieldBorrowLoan(c: *cy.Chunk, left: sema.ExprResult, right: sema.ExprResult) !void {
    if (!right.type.info.borrow_only) return;
    // Like a local (`checkBindBorrow`) and a literal (`W{p=&G.xs[0]}`), a field keeps no borrow into a list that a
    // global holds: `w.p = &G.xs[0]`.
    if (borrowsIntoGlobalBuffer(c, right.ir)) return reportGlobalBufferBorrow(c, right.ir.node);
    const owner = borrowOwner(c, right) orelse {
        // A borrow of a global has no owner to count, but the place is marked while the local keeps it
        // (`setp(&&w, &G)` writes `&G` into `w.p`, N-53).
        var target = left.recParentLocal() orelse return;
        // Through a local borrow (`o := &&w; o.p = &G`, also `o := &&out.*`): the value that it points into keeps it.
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
            // Through a borrow parameter (`out.p = &G` of `out &&WH`) the caller keeps it, but sees no `&G` to mark,
            // as for `return &G` (N-53).
            const right_ir = cy.sema_assign.multiOrigIr(c, right);
            if (borrowsGlobalPlace(c, right_ir) and storesManagedGlobal(right_ir)) {
                const name = c.varStack.items[target].name();
                return c.reportErrorFmt("`{}` would keep a borrow of a global that manages memory for the caller, which can not check it. Take the borrow as an argument (`set(&&w, &G)`) instead.", &.{v(name)}, right_ir.node);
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
/// (`Chunk.borrow_place_targets`): with `self_` `from` itself (a borrow of a place in it), the locals that `from`
/// points into (`Local.borrow_via`), and the targets of the borrows of places that each of them holds. A copy (`h`,
/// `h.b`) points where the borrows of `from` point, not into `from`.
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

/// A copy of a borrow container that is read from the local `from` (`r = h`, the element that `for xs |p|` copies)
/// keeps the other owners that `from` lends from (`BorrowLoan`), and those of the containers it was read through.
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
    if (owner == var_idx) return;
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
    // A value that contains an exclusive borrow (`Holder{r=&&f}`, `?&&Foo`) keeps exclusive access like the borrow.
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

/// Whether a live local other than `local` can point into it: a borrow of it or of a place in it (`hr := &h`,
/// `Local.borrow_via`), a value that holds a borrow of a place in it or in a local that points into it
/// (`Local.borrow_places`, `Chunk.borrow_place_targets`), or a value that borrows it besides its `parent_local`
/// (`g.p = &w`, `g.set(&w)`: `Chunk.borrow_loans`). Used by the non-lexical end of the borrows of `local`
/// (`sema_stmt.endBorrowsAfter`).
pub fn isPointedInto(c: *cy.Chunk, local: sema.LocalId) bool {
    for (c.borrow_loans.items) |loan| {
        if (loan.local != local and viaReaches(c, loan.owner, local)) return true;
    }
    for (c.varStack.items, 0..) |other, k| {
        if (k == local) continue;
        // A value without a `parent_local` (`g := G{p=none}`) can get borrows of places later (`g.p = &w`).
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

/// Whether `local` is `start` or a local that `start` points into (`Local.borrow_via`). A chain that is too long to
/// follow counts.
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

/// The field of the owner that `expr` reads or points into: a field index, `borrow_field_whole` when it is the whole
/// value of the owner, or `borrow_field_unknown`.
/// A borrow that is alive while the rest of an expression is analyzed: an argument of a call, the left side of `==`,
/// a borrow field of a literal (`Chunk.call_arg_borrows`). A later operand can not move what it borrows, and can not
/// change the local that it borrows into the memory of (`two(&xs[0], grow(&&xs))`).
pub const HeldBorrow = struct {
    local: sema.LocalId,
    /// The field of `local` that it borrows, `borrow_field_whole` or `borrow_field_unknown`.
    field: u16,
    /// Whether it points into memory that `local` manages (an element of a list, a value of a map), which moves when
    /// the local grows or shrinks.
    into: bool,
    /// The receiver of a method call, whose place is found after the arguments (`sema_move.seqPushPlaceKeys`).
    receiver: bool,
    /// A receiver that sees a change by a later argument by design (`checkOuterHeld`): an exclusive one only changes
    /// the place (`xs.append(xs.pop().?)`), and that of an index assignment writes after the right side (`xs[0] = g(&&xs)`).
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

/// `holdBorrow` for a value that may be a borrow or hold one (`&p`, `&Dyn[T]`, `View{a=&m}`).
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

/// A text of a borrow node without its `&` or `&&`.
/// An exclusive borrow of `owner` (its field `field`) can not be made while the receiver or an earlier argument of an
/// outer call, the left side of `==` or a field of a literal still borrows the same place (`v.add(reset(&&v))`,
/// `r2(&v, v.bump())`, `self.v.add(self.zap())`): that borrower would read the place after the change (findings N-39).
/// An exclusive receiver (`xs.append(xs.pop().?)`) only changes the place, the receiver of an index assignment
/// (`xs[0] = g(&&xs)`) and one inside a container (`m['a'].append(rm(&&m))`) are looked up after the arguments: they
/// see the change by design.
pub fn checkOuterHeld(c: *cy.Chunk, owner: sema.LocalId, field: u16, node: *ast.Node) !void {
    for (c.call_arg_borrows.items[0..@min(c.call_arg_borrows_call, c.call_arg_borrows.items.len)]) |h| {
        if (h.local != owner) continue;
        if (h.receiver and (h.into or h.sees_change)) continue;
        if (h.field < sema.borrow_field_whole and field < sema.borrow_field_whole and h.field != field) continue;
        const what: []const u8 = if (h.receiver) "the receiver " else "";
        return c.reportErrorFmt("Cannot borrow `{}` exclusively while {}`{}` is still borrowed in this expression: it would see the change. Assign the inner call to a local first.", &.{v(trimBorrowText(c.nodeString(node))), v(what), v(heldBorrowName(c, h))}, node);
    }
}

pub fn heldBorrowName(c: *cy.Chunk, h: HeldBorrow) []const u8 {
    return trimBorrowText(c.nodeString(h.node));
}

fn trimBorrowText(text: []const u8) []const u8 {
    var s = text;
    while (s.len > 0 and s[0] == '&') s = s[1..];
    return s;
}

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

/// Whether the place `expr` is reached through a shared borrow: `self.xs` of `self &Foo`, `f.*` of `f &[]int`,
/// `self.items[i].name` (the borrow that `@index_addr` returns comes from its receiver). What is behind a pointer
/// (`self.node.xs` of `node ^Node`) is reached through the pointer, which is not a borrow. An element of a span
/// (`xs[0]` of `xs [&]T`) is reached through the shared borrow that the span is.
const SharedPlace = enum { none, borrow, span };

/// What the place passed to `placeThroughShared` is.
const PlaceRole = enum {
    /// The value that is borrowed or replaced: a span there is the span value itself (`&&sp`, `&&r.buf`), whose
    /// elements are not touched.
    target,
    /// The container of what is written (`xs` of `xs[0] = v`): a span there means its elements are written.
    container,
};

fn placeThroughShared(c: *cy.Chunk, expr: *ir.Expr, role: PlaceRole) SharedPlace {
    var cur = expr;
    // Whether `cur` is a value that the place is inside of, not the place itself.
    var inside = role == .container;
    while (true) {
        switch (cur.code) {
            .address_of => {
                cur = cur.cast(.address_of).expr;
                continue;
            },
            .call => {
                // A borrow that a function returns points into what its first argument borrows.
                const call = cur.cast(.call);
                // The elements of a span that a call returns (`G.es.span()[0] = v`, `h.elems()[0] = v`, N-55).
                if (inside and isSpanType(c, cur.type)) return .span;
                if (call.numArgs == 0) return .none;
                if (!isBorrowType(cur.type)) {
                    // `Span.@index_addr` returns a raw pointer into what the span borrows.
                    const span = std.mem.eql(u8, call.func.name(), "@index_addr") and isSpanType(c, receiverType(call.args[0]));
                    return if (span) .span else .none;
                }
                cur = call.args[0];
                inside = true;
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

/// A shared borrow gives no access that frees or moves what is behind it: another shared borrow of the same owner
/// can point into it (`s := &f.xs[0]` next to the `&f` that a method received).
/// A method with a `&&T` receiver called on a raw pointer to the value: the element pointer of a span
/// (`xs[0].append(1)` of `xs [&][]int`) is reached through the span.
pub fn checkExclusiveReceiver(c: *cy.Chunk, rec: *ir.Expr, node: *ast.Node) !void {
    return checkNoWriteThroughShared(c, rec, "borrow exclusively", node);
}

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

fn isBorrowType(type_: *cy.Type) bool {
    return switch (type_.kind()) {
        .borrow, .ex_borrow => true,
        else => false,
    };
}

fn borrowFieldsDisjoint(a: u16, b: u16) bool {
    return a < sema.borrow_field_whole and b < sema.borrow_field_whole and a != b;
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

/// A local can not start to hold a borrow that conflicts with the one that another local holds. A borrow taken through
/// a local that is a borrow (`&r.xs[0]` of `r := &&f`, `r.first()`) passes `otherBorrows` as a reborrow, which is sound
/// only while it lasts no longer than its statement. Kept in a local it would live next to `r`, and `r` could free what
/// it points to. Call before `bindBorrowLocal`, when the local holds no borrow.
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
        // A borrow of a borrow container (`&h` of `h := Holder{r=&&f}`) borrows the container.
        else => return,
    }
    if (decl_t.kind() == .ex_borrow) {
        try checkExclusiveBorrow(c, owner, node);
    } else {
        try checkSharedBorrow(c, owner, node);
    }
}

/// The borrow counts of the owner of `local`, without the binding of `local` itself. A borrow taken through a local that
/// holds a borrow (`r := &&f`, a borrow container such as `h := Holder{r=&&f}`) reborrows from it, so its own binding is
/// no conflict. The reborrow can not be kept in a local (`checkBindBorrow`).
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
    try checkBufSharesEx(c, b.owner, node);
    if (b.ex > 0) {
        const name = c.varStack.items[b.owner].name();
        return c.reportErrorFmt("Cannot borrow `{}`. There is an active exclusive borrow to it.", &.{v(name)}, node);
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
            return c.reportErrorFmt("Expected exclusive access. There is another active borrow to `{}`.", &.{v(owner.name())}, node);
        }
    }
    const b = otherBorrows(c, local);
    // An assignment checks the locals that share the buffer itself (`checkFieldWriteAccess`): replacing the whole
    // local (`xs = {}`) leaves the buffer to the others.
    if (!write) try checkBufShares(c, b.owner, field, node);
    if (b.shared == 0 and b.ex == 0) return;

    // Some other local borrows from the owner. It is no conflict when it points to the same value as `local` (a copy of
    // the borrow), when `local` was read through it (a borrow container), or when it points into another field.
    var left: usize = @as(usize, b.shared) + b.ex;
    const alias = borrowAlias(c, local);
    // The owner is a local that the lambda captured a copy of (`sema_expr.semaCaptured`): only the lambda's locals
    // borrow the copy.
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
    return c.reportErrorFmt("Expected exclusive access. There is another active borrow to `{}`.", &.{v(name)}, node);
}

/// Whether the borrow of `local` was read through the borrow container `via`.
fn isBorrowVia(c: *cy.Chunk, local: sema.LocalId, via: sema.LocalId) bool {
    var cur = c.varStack.items[local].borrow_via;
    while (cur != cy.NullId) : (cur = c.varStack.items[cur].borrow_via) {
        if (cur == via) return true;
    }
    return false;
}

/// The place that a `[]T` value shares its element buffer with: a copy or a range of a slice that a live local holds
/// (`xs` of `ys := xs` and `xs[0..1]`, the field `xs` of `h` in `h.xs` and `h.xs[1..]`), also through a borrow
/// (`r.xs` of `r := &h` is the field of `h`). Null for any other value (a call result, a literal).
const BufShare = struct { local: sema.LocalId, field: u16 };

fn bufShareSource(c: *cy.Chunk, expr: sema.ExprResult) ?BufShare {
    if (!isManagedSlice(c, expr.type)) return null;
    var field: u16 = sema.borrow_field_whole;
    var cur = expr.ir;
    while (true) {
        switch (cur.code) {
            .call => {
                // `@copy(&xs)` of a copy, `Slice.@slice(&xs, ...)` of a range.
                const call = cur.cast(.call);
                if (call.numArgs == 0) return null;
                const name = call.func.name();
                if (!std.mem.eql(u8, name, "@copy") and !std.mem.eql(u8, name, "@slice")) return null;
                cur = call.args[0];
                if (cur.code != .address_of) return null;
                cur = cur.cast(.address_of).expr;
                if (!cur.type.isInstanceOf(c.sema.slice_tmpl)) return null;
            },
            .field => {
                const f = cur.cast(.field);
                field = f.idx;
                cur = f.rec;
            },
            .deref => {
                cur = cur.cast(.deref).expr;
                if (!isBorrowType(cur.type)) return null;
                field = sema.borrow_field_unknown;
            },
            .local => {
                const id = cy.sema_alias.liveLocalOfIr(c, cur.cast(.local).id) orelse return null;
                if (isBorrowLocal(c, id)) {
                    const owner = borrowOwnerOf(c, id);
                    if (owner == id) return null;
                    return .{ .local = owner, .field = sema.borrow_field_unknown };
                }
                if (c.varStack.items[id].decl_t.info.borrow_only) return null;
                return .{ .local = id, .field = field };
            },
            else => return null,
        }
    }
}

/// Whether `type_` is a `[]T` of managed elements. Writing an element of another `[]T` changes it in place and frees
/// nothing that a borrow can point into.
fn isManagedSlice(c: *cy.Chunk, type_: *cy.Type) bool {
    if (!type_.isInstanceOf(c.sema.slice_tmpl)) return false;
    return type_.sym().instance.?.params[0].asPtr(*cy.Type).isManaged();
}

/// Records that the `[]T` local `var_idx`, given `init`, shares the element buffer of the local it copies or slices
/// (`Local.buf_group`). `replace` is a declaration, or an assignment in the block that declared the local: the old
/// buffer is gone. An assignment in a block inside it keeps the old group, since the block may not run (`if c: v = ys`),
/// and joins the groups of both.
pub fn bindBufShare(c: *cy.Chunk, var_idx: sema.LocalId, init: sema.ExprResult, replace: bool, node: *ast.Node) !void {
    if (!isManagedSlice(c, c.varStack.items[var_idx].decl_t)) return;
    const src = bufShareSource(c, init) orelse {
        if (replace) c.varStack.items[var_idx].buf_group = 0;
        return;
    };
    // `xs = xs[1..]` keeps sharing what it shared.
    if (src.local == var_idx) return;
    const from = &c.varStack.items[src.local];
    if (from.buf_group == 0) {
        // A group number that wraps around can only join unrelated groups, which is safe.
        c.last_buf_group +%= 1;
        if (c.last_buf_group == 0) c.last_buf_group = 1;
        from.buf_group = c.last_buf_group;
        from.buf_field = src.field;
    } else if (from.buf_field != src.field) {
        from.buf_field = sema.borrow_field_unknown;
    }
    const group = from.buf_group;
    if (c.varStack.items[var_idx].buf_group == group) return;
    try checkLoopBufShare(c, var_idx, group, node);
    const local = &c.varStack.items[var_idx];
    if (replace or local.buf_group == 0) {
        local.buf_group = group;
        return;
    }
    // Join the two groups.
    const old = local.buf_group;
    for (c.varStack.items[c.proc().varStart..]) |*l| {
        if (l.buf_group == old) l.buf_group = group;
    }
}

/// The checker goes through a loop body once. A `[]T` local declared before the loop that starts to share a buffer in
/// the body (`v = xs[0..1]`, `group` is the one it joins) shares it when the next iteration begins, which the pass does
/// not see: a write through it before the assignment could free what a borrow of `xs` points to. It is an error when a
/// local declared before the loop is in `group` and the loop names the local again (`checkLoopOwners` for borrows).
/// A local declared in the loop ends with the iteration, so the next one can not borrow it.
fn checkLoopBufShare(c: *cy.Chunk, var_idx: sema.LocalId, group: u16, node: *ast.Node) !void {
    const start = c.proc().block_start;
    var i = c.semaBlocks.items.len;
    while (i > start) {
        i -= 1;
        const b = c.semaBlocks.items[i];
        if (!b.loop or var_idx >= b.varStart) continue;
        if (!sharedBefore(c, var_idx, group, b.varStart)) continue;
        if (!try loopNamesAgain(c, b.node, var_idx, var_idx)) continue;
        const name = c.varStack.items[var_idx].name();
        return c.reportErrorFmt("`{}` starts to share the elements of another slice in this loop, and the loop uses `{}` again: the next iteration could change an element before the checker sees the sharing. Declare `{}` in the loop, or move the value in (`{} = move ys`).", &.{v(name), v(name), v(name), v(name)}, node);
    }
}

/// Whether a local declared before `var_start`, other than `var_idx`, is in `group`.
fn sharedBefore(c: *cy.Chunk, var_idx: sema.LocalId, group: u16, var_start: usize) bool {
    const start = c.proc().varStart;
    var k: usize = start;
    while (k < var_start and k < c.varStack.items.len) : (k += 1) {
        const l = c.varStack.items[k];
        if (k != var_idx and l.type == .local and l.buf_group == group) return true;
    }
    return false;
}

/// A write that can free an element of the `[]T` buffer of `owner` (`xs[0] = {...}`, `&&xs`) also frees what a borrow
/// taken through another local that shares the buffer points to (`t := &ys[0][0]` of `ys := xs`, `Local.buf_group`).
/// The borrow checker counts borrows by local, so it is an error while such a local is borrowed.
fn checkBufShares(c: *cy.Chunk, owner: sema.LocalId, field: u16, node: *ast.Node) !void {
    const o = c.varStack.items[owner];
    if (o.buf_group == 0) return;
    if (borrowFieldsDisjoint(field, o.buf_field)) return;
    const start = c.proc().varStart;
    for (c.varStack.items[start..], start..) |other, i| {
        if (i == owner or other.buf_group != o.buf_group or other.type != .local) continue;
        if (@as(usize, other.active_borrows) + other.active_ex_borrows == 0) continue;
        if (other.buf_field < sema.borrow_field_whole and !borrowedField(c, @intCast(i), other.buf_field)) continue;
        return c.reportErrorFmt("Expected exclusive access. `{}` shares its elements with `{}`, and there is an active borrow to `{}`.", &.{v(o.name()), v(other.name()), v(other.name())}, node);
    }
}

/// Whether the place `expr` is in an element of a `[]T` (`xs[0]`, `h.xs[0].tags`), whose buffer other locals can share.
fn throughSliceElem(c: *cy.Chunk, expr: *ir.Expr) bool {
    var cur = expr;
    while (true) {
        switch (cur.code) {
            .field => cur = cur.cast(.field).rec,
            .deref => cur = cur.cast(.deref).expr,
            .address_of => cur = cur.cast(.address_of).expr,
            .call => {
                const call = cur.cast(.call);
                if (call.numArgs == 0) return false;
                var rec = call.args[0];
                if (rec.code == .address_of) rec = rec.cast(.address_of).expr;
                if (rec.type.isInstanceOf(c.sema.slice_tmpl)) return true;
                const idx = call.func.sig.scope_param_idx;
                if (idx == cy.NullU8 or idx >= call.numArgs) return false;
                cur = call.args[idx];
            },
            else => return false,
        }
    }
}

/// A borrow of `owner` can not be taken while another local that shares its buffer is borrowed exclusively
/// (`r := &&ys[0]` of `ys := xs`, then `&xs[0][0]`): a write through that borrow could free it.
fn checkBufSharesEx(c: *cy.Chunk, owner: sema.LocalId, node: *ast.Node) !void {
    const o = c.varStack.items[owner];
    if (o.buf_group == 0) return;
    const start = c.proc().varStart;
    for (c.varStack.items[start..], start..) |other, i| {
        if (i == owner or other.buf_group != o.buf_group or other.type != .local) continue;
        if (other.active_ex_borrows == 0) continue;
        return c.reportErrorFmt("Cannot borrow `{}`. It shares its elements with `{}`, and there is an active exclusive borrow to `{}`.", &.{v(o.name()), v(other.name()), v(other.name())}, node);
    }
}

/// Whether a local borrows the field `field` of `owner`, or a part of it that is not known.
fn borrowedField(c: *cy.Chunk, owner: sema.LocalId, field: u16) bool {
    for (c.varStack.items[c.proc().varStart..]) |l| {
        if (l.parent_local != owner) continue;
        if (!borrowFieldsDisjoint(field, l.borrow_field)) return true;
    }
    for (c.borrow_loans.items) |loan| {
        if (loan.owner == owner) return true;
    }
    return false;
}

/// A shared borrow (`&a`, `&self`) is not allowed while a local holds an exclusive borrow of the owner.
pub fn checkSharedBorrow(c: *cy.Chunk, owner: sema.LocalId, node: *ast.Node) !void {
    try checkBufSharesEx(c, owner, node);
    if (c.varStack.items[owner].active_ex_borrows > 0) {
        const name = c.varStack.items[owner].name();
        return c.reportErrorFmt("Cannot borrow `{}`. There is an active exclusive borrow to it.", &.{v(name)}, node);
    }
}

/// An exclusive borrow (`&&a`, `&&self`) is not allowed while a local holds any borrow of the owner.
pub fn checkExclusiveBorrow(c: *cy.Chunk, owner: sema.LocalId, node: *ast.Node) !void {
    try checkBufShares(c, owner, sema.borrow_field_whole, node);
    const local = c.varStack.items[owner];
    if (local.active_borrows > 0 or local.active_ex_borrows > 0) {
        return c.reportErrorFmt("Expected exclusive access. There is another active borrow to `{}`.", &.{v(local.name())}, node);
    }
}

/// An assignment that destructs the old value of a field or an element of `left` frees what a borrow in another local
/// can point to (`s := &g.xs[0]` then `g.xs = {7}`), so it needs the same access as an exclusive borrow. A value that
/// is not managed is written in place, and a borrow of it reads the new value (`c := &x`, `x = 7`, `c.*`).
pub fn checkWriteAccess(c: *cy.Chunk, left: sema.ExprResult, node: *ast.Node) !void {
    return checkFieldWriteAccess(c, left, null, node);
}

/// `checkWriteAccess` for an assignment to the field `field_idx` of `left`.
pub fn checkFieldWriteAccess(c: *cy.Chunk, left: sema.ExprResult, field_idx: ?u16, node: *ast.Node) !void {
    try checkNoAccessThroughShared(c, left.ir, .container, "replace a managed value", node);
    const local = left.recParentLocal() orelse return;
    var field = borrowField(c, left);
    if (field == sema.borrow_field_whole) {
        if (field_idx) |idx| field = idx;
    }
    // Replacing a slice that shares its buffer (`h.xs = {}` of `w := h.xs`) leaves the buffer to the others. Writing
    // inside an element (`xs[0].tags = {}`) changes the buffer.
    if (throughSliceElem(c, left.ir)) try checkBufShares(c, borrowOwnerOf(c, local), field, node);
    return checkExclusiveBorrowOfField(c, local, field, true, node);
}

/// `checkWriteAccess` for an assignment that destructs an element of the container `rec` (`xs[0] = v`). The element of
/// a slice is in a buffer that other locals can share (`checkBufShares`).
pub fn checkIndexWriteAccess(c: *cy.Chunk, rec: sema.ExprResult, node: *ast.Node) !void {
    if (rec.type.isInstanceOf(c.sema.slice_tmpl) or throughSliceElem(c, rec.ir)) {
        if (rec.recParentLocal()) |local| try checkBufShares(c, borrowOwnerOf(c, local), borrowField(c, rec), node);
    }
    return checkWriteAccess(c, rec, node);
}

/// A borrow assigned to a local can not come from a value that dies before the local does.
pub fn checkBorrowOutlives(c: *cy.Chunk, var_idx: sema.LocalId, right: sema.ExprResult, node: *ast.Node) !void {
    if (!c.varStack.items[var_idx].decl_t.info.borrow_only) return;
    const owner = borrowOwner(c, right) orelse return;
    try checkOwnerOutlives(c, var_idx, owner, node);
    // `bindBorrowLocal` copies the loans of the local that the value is read from or through.
    try checkOtherOwners(c, var_idx, owner, right.recParentLocal().?, false, node);
    return checkViaOutlives(c, var_idx, right, false, node);
}

/// The other owners that the local or the value `target` borrows from when it takes a value with the owner `owner`:
/// the owners that the statement notes (`noteBorrowValue`) and those that the local `from` lends from
/// (`copyBorrowLoans`). `field` checks them with `checkFieldOwner`.
fn checkOtherOwners(c: *cy.Chunk, target: sema.LocalId, owner: sema.LocalId, from_: ?sema.LocalId, field: bool,
    node: *ast.Node) !void {
    for (c.borrow_pending.items[c.borrow_pending_start..]) |p| {
        if (p.owner >= c.varStack.items.len) continue;
        if (p.place) {
            // A part that points into a local that holds borrows (`H{b=&w.x}`) can not outlive that local.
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

/// A borrow that is read through a borrow container (`&&h`, `&h.r.xs[0]` of `h := Holder{r=&&f}`) can point to the
/// container, so it can not outlive the container either. A copy of the container (`h2 = h`) or a copy of a borrow that
/// is read out of it (`h.b`) does not point to it, unless the container can hold a borrow of a place in another
/// container (`h := H{b=&w.x}`, `localPlaceFree`). Then the copy can not outlive the container, and the container can
/// not outlive the place, so the copy can not outlive the place either. A borrow that is read through a borrow local
/// (`&hr.b`, `hr` of `hr := &h`) points into the container that the local points into (`Local.borrow_via`).
fn checkViaOutlives(c: *cy.Chunk, target: sema.LocalId, right: sema.ExprResult, field: bool, node: *ast.Node) !void {
    const start = placeStart(c, right) orelse return;
    return checkPlaces(c, target, start, field, node);
}

/// The local from which on the locals that the value `expr` can point into are found (`checkPlaces`), or null when the
/// value points only into its owners.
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
/// that can hold them (`localPlaceFree`). A borrow local is followed to the container that it points into, and with
/// `spans` a span (`xs[..1]`) too.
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

/// An unwrap capture `|q|` copies the payload of the option `opt`. When the option is a copy of a local or is read out
/// of a container (`if o |q|`, `if h.o |q|`), or `elem_of` is the local that a `for` loop reads the elements of a
/// vector or a span through (`for xs |p|`), the payload points where the option or the elements point, not into the
/// local, and the capture can outlive the local (`placeStart`).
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
/// and the containers that it was read through (`Local.borrow_via`). A borrow local is no place itself, it points into
/// its owner or its container. `field` checks them with `checkFieldOwner`.
fn checkPlaces(c: *cy.Chunk, target: sema.LocalId, start: sema.LocalId, field: bool, node: *ast.Node) !void {
    var cur = start;
    var depth: usize = 0;
    while (cur < c.varStack.items.len and depth < 16) : (depth += 1) {
        if (cur != target and !isBorrowLocal(c, cur)) try checkOtherOwner(c, target, cur, field, node);
        cur = c.varStack.items[cur].borrow_via;
    }
}

/// `checkBorrowOutlives` for a borrow assigned to a field or an element (`o.v = View{a=&z}`, `vs[0] = View{a=&z}`,
/// `h.cb = fn() -> int => b.*`). `left` is the left side or the value that has the field or the element. The value
/// lives where the local at the root of the left side keeps it: in the local, or behind the borrow that the local holds.
pub fn checkFieldBorrowOutlives(c: *cy.Chunk, left: sema.ExprResult, right: sema.ExprResult, node: *ast.Node) !void {
    if (!right.type.info.borrow_only) return;
    const owner = borrowOwner(c, right) orelse return;
    var root = left.recParentLocal() orelse return;
    // Through a local that is a borrow (`r := &&o`), the value is in the local it borrows. A borrow container
    // (`o := Outer{v=View{a=&x}}`) keeps the value itself.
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
                    return c.reportError("The result can not borrow from a temporary value.", node);
                }
                return c.reportErrorFmt("The value behind `{}` can not outlive `{}`.", &.{v(root_local.name()), v(owner_local.name())}, node);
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
        return c.reportError("The result can not borrow from a temporary value.", node);
    }
    if (owner_local.lifetime.kind == .block and local.lifetime.kind == .block and
        owner_local.lifetime.block_depth > local.lifetime.block_depth) {
        return c.reportErrorFmt("`{}` can not outlive `{}`.", &.{v(local.name()), v(owner_local.name())}, node);
    }
}

/// A constant is expanded at each use, so `C.inc()` of a `fn (&&P) inc` and `&&C` would change a temporary copy, like
/// an assignment to a part of it (`sema_assign.checkConstPart`). `place_n` is the expression that is borrowed. A place
/// through a pointer that the constant holds (`C.p.*`) is not part of the copy. An element of a vector in it
/// (`C.v[0]`) is.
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
    // The place was looked up already: no second use of a local (`sema_stmt.countScopeNameUse`) or reference.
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
    return c.reportErrorFmt("Cannot exclusively borrow {}the constant `{}`. It is copied at each use; declare it with `global` to change it.", &.{v(part), v(name)}, place_n);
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
            // A global lives until the program ends, so a borrow of a place in its own memory can not dangle. A
            // function that holds the borrow can still reach the global by its name, so only a value that owns no
            // memory is lent: an assignment to the global then frees nothing that the borrow points into.
            if (!eff_child.type.isManaged() and !eff_child.type.info.borrow_only) {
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
            // A type without an empty value can not be taken out for the call (`sema_move.takeGlobal`).
            const place = c.nodeString(node);
            return c.reportErrorFmt("Cannot exclusively borrow `{}`, a value inside a list or a map that a global holds: the function that gets the borrow can change the global by its name and move the value. Assign to its fields in place, or copy the value into a local and assign it back: `v := {}`, change `v`, `{} = v`.", &.{v(place), v(place), v(place)}, node);
        }
        return c.reportError("Expected parent local.", node);
    };

    try checkExclusiveBorrowOfField(c, parent_local, borrowField(c, eff_child), false, node);
    if (c.call_arg_borrows.items.len > 0) {
        // An argument before this one in an outer call borrows into the memory of the local (`two(&xs[0],
        // grow(&&xs))`): the call that gets this borrow can grow or clear it and move that memory. A receiver's place
        // is found after its arguments, so it does not count.
        const owner = borrowOwnerOf(c, parent_local);
        const field = borrowField(c, eff_child);
        // The arguments of the same call are checked together (`sema_func.ArgBorrows.check`).
        for (c.call_arg_borrows.items[0..@min(c.call_arg_borrows_call, c.call_arg_borrows.items.len)]) |h| {
            if (h.local != owner or !h.into or h.receiver) continue;
            if (h.field < sema.borrow_field_whole and field < sema.borrow_field_whole and h.field != field) continue;
            return c.reportErrorFmt("Cannot borrow `{}` exclusively in a call that also borrows `{}`: the call can grow or clear it and move what the borrow points to. Read `{}` into a local first.", &.{v(trimBorrowText(c.nodeString(node))), v(heldBorrowName(c, h)), v(heldBorrowName(c, h))}, node);
        }
        try checkOuterHeld(c, owner, field, node);
    }
    // A function that gets the exclusive borrow can store in the container a borrow of a place in another container.
    // Not in a value that holds no borrows, and not when the borrow goes straight to a `&&T` parameter of a call: the
    // callee stores only its `scope` argument there, and the call records what that points into.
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

/// A place in the target of a reference that no local holds (`acc.*` of a captured `acc ^T`, `G.*` of a global
/// `G ^T`): the reference is copied into a hidden local, which keeps the target alive while the borrow is held and
/// is the owner of the borrow. Without it, a function that holds the borrow could assign `G` and free the target.
/// Returns the hidden local, or null for a place that is not behind such a reference.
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

/// Whether `expr` borrows into a list or a map that a global holds through a hidden local that the runtime check can
/// not mark: the value of a branch (`if (c) &G.xs[0] else ...`) or the result of a call that took the global
/// (`G.get_or_put(k, v)`). A path from the global itself (`&G.xs[0]`) is marked while a call holds it
/// (`sema_alias.markCallArgs`).
pub fn borrowsIntoGlobalBufferByLocal(c: *cy.Chunk, expr: *ir.Expr) bool {
    return borrowsIntoGlobalBuffer2(c, expr, false, 0, true, null);
}

/// `borrowsIntoGlobalBuffer`, and the global (`.global`) that the borrow is in when the path starts at it. Null there
/// for a path through a hidden local (`sema_alias.markLoopBranches` · `borrowsIntoGlobalBufferByLocal`).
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
            // A borrow given as an option (`?&str(G.fst())`) or as a struct literal (`W{p=G.fst()}`).
            .lift => cur = cur.cast(.lift).child,
            .init_case => cur = cur.cast(.init_case).child,
            // An option or a struct literal that holds such a borrow (`W{p=&G.xs[0]}`).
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
                // A branch value that borrows a place of the global itself: what is read through it (N-50).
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
                cur = call.args[0];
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
                cur = call.args[0];
            },
            // An inner branch value: taken as managed.
            else => return true,
        }
    }
    return true;
}

/// Whether the value `expr` borrows a place of a global itself (`&G.xs`, `?&[]str(&G.xs)`), whose own memory stays,
/// though what the place manages can move.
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
    return c.reportErrorFmt("`{}` borrows into a list or a map that a global holds, and a call can change the global and move what the borrow points to. Use the borrow in the statement that takes it (`G[k] += v`, `G.get_or_put(k, v).* += 1`), or copy the value.", &.{v(c.nodeString(node))}, node);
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
    return c.reportErrorFmt("Cannot exclusively borrow the global `{}`: a function could reach it by its name while it holds the borrow, and an assignment to it frees the memory that `{}` owns. Copy it into a local and assign it back: `g := {}`, change `g`, `{} = g`.", &.{v(name), v(type_name), v(name), v(name)}, node);
}

pub fn sema_ex_borrow(c: *cy.Chunk, child: sema.ExprResult, node: *ast.Node) !sema.ExprResult {
    const borrow_ex_t = try sema.get_ex_borrow_type(c, child.type);
    return sema_ex_borrow2(c, child, borrow_ex_t, node);
}

/// An argument that is only read (`#[view] fn print(x %T)`, interpolation). A variable or a field that can not be
/// copied is borrowed instead of moved, and an exclusive borrow `&&T` is read as a shared `&T`.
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

pub fn semaBorrow(c: *cy.Chunk, child: sema.ExprResult, node: *ast.Node) !sema.ExprResult {
    try sema_access.checkPartialMoveWhole(c, child, "borrow", node);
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
