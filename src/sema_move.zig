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
    /// Held before it is known whether a later operand changes the place, because one can (`seqHoldNow`,
    /// `seqFlushBlock`): a managed value is copied.
    early: bool = false,
    /// The local holds a copy of a managed value that a later operand can replace. It is destructed with its block.
    copied: bool = false,
    /// The source of the later operands shows that they do not use a borrow of the place that was made before them
    /// (`laterMayChange`).
    unchanged: bool = false,
    /// The operand runs code of the program, and is evaluated where the consumer uses it (`lateCode`).
    runs: bool = false,
    /// It is never held in a local (`seqPushLate`).
    late: bool = false,
    /// The keys of the place are pending operands of their own (`seqPushPlaceKeys`).
    keys: bool = false,
    /// The path of the place calls a builtin index (`xs[i]`, `ir.Buffer.pureCall`), which can panic. A later operand
    /// that adds a statement cannot change the place, but the operand is still evaluated before that statement so that
    /// the panics keep their order (`xs[i] == cs[j].v`).
    panics: bool = false,
    /// It is registered only for `panics`, which `seqDropPanics` ended before it was held. It is then as if it were
    /// never registered (`seqInBlock`).
    for_panic: bool = false,
    dropped: bool = false,
    /// `seqFlush` left the operand where it is, so a statement that was added then runs before it. The cancel pads of
    /// its calls are built again when its consumer is built (`Chunk.cancel_pads_passed`, N-237).
    passed: bool = false,
    /// The length of `ir.Buffer.local_writes` at registration.
    writes: u32 = 0,
};

/// The place that an operand reads. Code generation reads a local, its fields and a place behind a borrow where the
/// consumer uses them, which is after the later operands. A call of a later operand that changes the place therefore
/// changes the operand (`x + bump(&x)`, `self.n + self.bump()`).
pub const PlaceRoot = union(enum) {
    none,
    /// A local or a field of a local. A call changes it through a borrow of the local: one that a later operand
    /// takes, or one that another local holds.
    local: u8,
    /// A place behind the borrow or the pointer that this local holds (`p.*`, `self.n`). Another shared borrow can point
    /// to the same place, so any call can change a plain value (`a.n + bump(b)`). A managed value is changed only through
    /// `&&T`, so a call changes it through that local, when a later operand reads or borrows it. When the local holds a
    /// `^T` or a raw pointer, any call can change it: another reference can point to the same object.
    behind: u8,
    /// A global, or a place behind a pointer that no local holds (`self.p.n` of `p ^T`). Any call can change it.
    indirect,
};

fn placeRoot(expr: *ir.Expr) PlaceRoot {
    var cur = expr;
    var deref = false;
    while (true) {
        switch (cur.code) {
            .field => {
                cur = cur.cast(.field).rec;
                if (cur.code != .local and ir.isIndirectType(cur.type)) deref = true;
            },
            .deref => {
                cur = cur.cast(.deref).expr;
                if (cur.code != .local) deref = true;
            },
            .local => {
                const id = cur.cast(.local).id;
                // The local itself is read, not a place behind it: a borrow of the local replaces the reference.
                if (cur == expr) return .{ .local = id };
                // A pointer in a field of the local, or behind it (`x.p.*`, `self.p.n`).
                if (deref) return .indirect;
                return if (ir.isIndirectType(cur.type)) .{ .behind = id } else .{ .local = id };
            },
            .global => return .indirect,
            else => return if (deref) .indirect else .none,
        }
    }
}

/// Whether an operand after `e` borrows the local `id`. With `reads`, reading the local, a borrow or a pointer, counts
/// too.
fn touchedSince(c: *cy.Chunk, e: *const SeqEntry, id: u8, reads: bool) bool {
    for (c.ir.borrow_roots.items[@min(e.borrows, c.ir.borrow_roots.items.len)..]) |b| {
        if (b.id == id and (reads or !b.read)) return true;
    }
    return false;
}

/// Whether an operand after `e` takes a borrow that can replace the reference in the local `id` (`&&r`).
fn replacedSince(c: *cy.Chunk, e: *const SeqEntry, id: u8) bool {
    for (c.ir.borrow_roots.items[@min(e.borrows, c.ir.borrow_roots.items.len)..]) |b| {
        if (b.id == id and b.replaces) return true;
    }
    return false;
}

fn seqLocal(c: *cy.Chunk, id: u8) *sema.Local {
    return &c.varStack.items[c.proc().varStart + id];
}

/// Whether a borrow made before the operand can change the local. A managed value is replaced only through `&&T`.
fn borrowedBefore(c: *cy.Chunk, id: u8, managed: bool) bool {
    const local = seqLocal(c, id);
    return local.active_ex_borrows > 0 or (!managed and local.active_borrows > 0);
}

/// Whether the operand is a reference (`^T`, a function value, `^Dyn[T]`) read from a local. A change of the object
/// does not change it. Only a borrow of the local itself can replace it.
fn isLocalRef(expr: *ir.Expr) bool {
    return expr.code == .local and (expr.type.lentByCaller() or expr.type.kind() == .ref_trait);
}

/// Whether the local holds a `^T` or a raw pointer: other references can reach what is behind it.
fn isSharedPointer(c: *cy.Chunk, id: u8) bool {
    return seqLocal(c, id).decl_t.kind() == .pointer;
}

/// Whether a later operand can have changed the place that `e` reads (`PlaceRoot`). Only a call changes a place.
fn seqMayChange(c: *cy.Chunk, e: *const SeqEntry) bool {
    if (c.ir.call_count == e.calls) return false;
    switch (e.root) {
        .none => return false,
        .indirect => return true,
        .behind => |id| return !e.orig.type.isManaged() or isSharedPointer(c, id) or touchedSince(c, e, id, true),
        .local => |id| {
            if (!e.unchanged and borrowedBefore(c, id, e.orig.type.isManaged())) return true;
            // A raw pointer to the local is not counted as a borrow of it.
            if (ir.isPlainType(e.orig.type) and localChangedSince(c, id, e)) return true;
            return if (isLocalRef(e.orig)) replacedSince(c, e, id) else touchedSince(c, e, id, false);
        },
    }
}

/// `seqMayChange` when no statement was added after `e`. Code generation then reads a number or another plain value
/// that is in memory in its order, before the later operands. A local, and the reference to a managed value, are read
/// where the consumer uses them.
fn seqReadLate(c: *cy.Chunk, e: *const SeqEntry) bool {
    if (!seqMayChange(c, e)) return false;
    if (e.orig.type.isManaged()) return true;
    return switch (e.root) {
        .none => false,
        .indirect => e.orig.code != .global,
        .behind => |id| touchedSince(c, e, id, true),
        .local => true,
    };
}

/// Whether evaluating `node` can run a function. An operator of two operands and a field access count with `ops`, since a
/// type of the program can define them (`` `+` ``, `@get`). An index of a builtin list (`xs[j]`, `pureIndex`) runs none.
fn runsCode(c: *cy.Chunk, node: *ast.Node, ops: bool) bool {
    return switch (node.type()) {
        .ident, .decLit, .hexLit, .octLit, .binLit, .floatLit, .trueLit, .falseLit, .noneLit, .raw_string_lit,
        .raw_string_multi_lit, .sq_string_lit, .sq_string_multi_lit, .string_lit, .string_multi_lit, .dot_lit,
        .error_lit, .lambda_expr, .lambda_multi, .lambda_cont, .lambda_cont_expr => false,
        .accessExpr => (ops and syntaxType(c, node) == null) or runsCode(c, node.cast(.accessExpr).left, ops),
        .group => runsCode(c, node.cast(.group).child, ops),
        .borrow => runsCode(c, node.cast(.borrow).child, ops),
        .ex_borrow => runsCode(c, node.cast(.ex_borrow).child, ops),
        .deref => runsCode(c, node.cast(.deref).left, ops),
        .move_expr => runsCode(c, node.cast(.move_expr).expr, ops),
        .binExpr => ops or runsCode(c, node.cast(.binExpr).left, ops) or runsCode(c, node.cast(.binExpr).right, ops),
        .index_expr => !pureIndex(c, node, ops),
        else => true,
    };
}

/// Whether the index `node` (`xs[j]`, `xs[a..b]`) reads a builtin list, a span, a string or a fixed-size array, whose
/// `@index` · `@index_addr` · `@slice` change nothing and call no code of the program, and its parts run no code either.
/// It can still panic, in its order. The type of the list is known from its source (`syntaxType`), since the operand is
/// not analyzed yet.
fn pureIndex(c: *cy.Chunk, node: *ast.Node, ops: bool) bool {
    const index = node.cast(.index_expr);
    const list_t = syntaxType(c, index.left) orelse return false;
    if (!builtinIndexType(c, list_t)) return false;
    // Reading an element by value copies it, which can run a `@copy` of the program.
    if (indexElemType(c, list_t)) |elem_t| {
        var path: cy.sema_call.TypePath = .{};
        if (cy.sema_call.copyRunsProgram(elem_t, &path)) return false;
    }
    if (runsCode(c, index.left, ops)) return false;
    for (index.args.slice()) |arg| {
        if (runsCode(c, arg, ops)) return false;
    }
    return true;
}

/// The element type of a builtin list, span or fixed-size array (`builtinIndexType`). Null for `str`.
fn indexElemType(c: *cy.Chunk, t: *cy.Type) ?*cy.Type {
    _ = c;
    if (t.kind() == .vector) return t.cast(.vector).elem_t;
    if (t.id() == bt.Str) return null;
    return t.sym().instance.?.params[0].asPtr(*cy.Type);
}

/// Whether indexing a value of the type `t` runs only builtin code that changes nothing.
fn builtinIndexType(c: *cy.Chunk, t: *cy.Type) bool {
    if (t.kind() == .vector) return true;
    if (t.id() == bt.Str) return true;
    // `buf[i]` of a `Ptr[T]` adds to the address.
    if (t.kind() == .pointer and !t.cast(.pointer).ref and t.sym().instance != null) return true;
    return t.isInstanceOf(c.sema.slice_tmpl) or t.isInstanceOf(c.sema.span_tmpl) or t.isInstanceOf(c.sema.const_span_tmpl);
}

/// The type of a local of this function (`xs`) or a field path from one (`self.items`, `h.xs`), from the source of an
/// operand that is not analyzed yet. A borrow is seen through. Null for anything else, or a field that a type of the
/// program could compute (`@get`).
fn syntaxType(c: *cy.Chunk, node: *ast.Node) ?*cy.Type {
    const t = switch (node.type()) {
        .ident => b: {
            const name = node.cast(.ident).name.slice();
            const locals = c.varStack.items[c.proc().varStart..];
            var i = locals.len;
            while (i > 0) {
                i -= 1;
                const local = locals[i];
                if (local.type == .dead or local.inner.local.hidden or !std.mem.eql(u8, local.name(), name)) continue;
                break :b local.decl_t;
            }
            return null;
        },
        .accessExpr => b: {
            const access = node.cast(.accessExpr);
            if (access.right.type() != .ident) return null;
            const rec_t = syntaxType(c, access.left) orelse return null;
            if (rec_t.kind() != .struct_t) return null;
            const name = access.right.cast(.ident).name.slice();
            for (rec_t.cast(.struct_t).fields()) |field| {
                if (std.mem.eql(u8, field.sym.head.name(), name)) break :b field.type;
            }
            return null;
        },
        .group => return syntaxType(c, node.cast(.group).child),
        else => return null,
    };
    return switch (t.kind()) {
        .borrow, .ex_borrow => t.getRefLikeChild(),
        else => t,
    };
}
/// Whether the source of an operand names the variable `name`. A field (`x.name`) is not the variable.
fn namesVar(name: []const u8, node: *ast.Node) bool {
    return switch (node.type()) {
        .ident => std.mem.eql(u8, node.cast(.ident).name.slice(), name),
        .accessExpr => namesVar(name, node.cast(.accessExpr).left) or
            (node.cast(.accessExpr).right.type() != .ident and namesVar(name, node.cast(.accessExpr).right)),
        else => cy.format.anyChild(node, name, namesVar),
    };
}

/// Whether the source of an operand can replace the variable `name` itself: it takes `&&r` or `*r`, or it assigns to it
/// in a block (`f() ?else: ...`). `&&r.x` borrows a part of the variable or of the object that it refers to.
/// `sema_local.lendParams` copies a parameter that its body replaces.
pub fn replacesVar(name: []const u8, node: *ast.Node) bool {
    const place = switch (node.type()) {
        .ex_borrow => node.cast(.ex_borrow).child,
        .ptr => node.cast(.ptr).child,
        .assign_stmt => node.cast(.assign_stmt).left,
        .op_assign_stmt => node.cast(.op_assign_stmt).left,
        else => return cy.format.anyChild(node, name, replacesVar),
    };
    var root = place;
    while (root.type() == .group) root = root.cast(.group).child;
    if (root.type() == .ident and std.mem.eql(u8, root.cast(.ident).name.slice(), name)) return true;
    return cy.format.anyChild(node, name, replacesVar);
}

/// `replacesVar` for a parameter that holds its value (`Type.lentValue`): a write of a member of it (`p.name = s`,
/// `&&p.inner`, `move p.name`) also changes the caller's value, and so does a method that borrows it with `&&` (`p.bump()`,
/// `mayExBorrow`). `sema_local.lendParams` copies such a parameter.
pub fn changesValue(ctx: ChangeCtx, node: *ast.Node) bool {
    switch (node.type()) {
        .ex_borrow => if (rootedAt(ctx, node.cast(.ex_borrow).child)) return true,
        .ptr => if (rootedAt(ctx, node.cast(.ptr).child)) return true,
        .assign_stmt => if (rootedAt(ctx, node.cast(.assign_stmt).left)) return true,
        .op_assign_stmt => if (rootedAt(ctx, node.cast(.op_assign_stmt).left)) return true,
        .move_expr => {
            // A move of the whole parameter moves a copy (`semaMove`). A move of a member leaves the rest.
            var child = node.cast(.move_expr).expr;
            while (child.type() == .group) child = child.cast(.group).child;
            if (child.type() != .ident and rootedAt(ctx, child)) return true;
        },
        // An operator of the program can take its operand as `&&T`.
        .binExpr => {
            const bin = node.cast(.binExpr);
            if (rootedAt(ctx, bin.left) and mayExBorrow(ctx.t, bin.op.name(), 0)) return true;
        },
        .unary_expr => {
            const unary = node.cast(.unary_expr);
            if (rootedAt(ctx, unary.child) and mayExBorrow(ctx.t, unary.op.name(), 0)) return true;
        },
        .index_expr => {
            const left = node.cast(.index_expr).left;
            if (rootedAt(ctx, left) and (mayExBorrow(ctx.t, "@index", 0) or mayExBorrow(ctx.t, "@index_addr", 0) or
                mayExBorrow(ctx.t, "@slice", 0))) return true;
        },
        // A field that a type of the program computes (`@get`) can take its receiver as `&&T`.
        .accessExpr => {
            if (rootedAt(ctx, node.cast(.accessExpr).left) and mayExBorrow(ctx.t, "@get", 0)) return true;
        },
        .callExpr => {
            const callee = node.cast(.callExpr).callee;
            if (callee.type() == .accessExpr) {
                const access = callee.cast(.accessExpr);
                if (access.right.type() == .ident and rootedAt(ctx, access.left) and
                    mayExBorrow(ctx.t, access.right.cast(.ident).name.slice(), 0)) return true;
            }
        },
        // `p.o?.bump()`: the body works on the payload of `p.o` (`opt_chain_ref`).
        .opt_chain => {
            const chain = node.cast(.opt_chain);
            if (!ctx.chain and rootedAt(ctx, chain.opt)) {
                var inner = ctx;
                inner.chain = true;
                if (changesValue(inner, chain.body)) return true;
            }
        },
        else => {},
    }
    return cy.format.anyChild(node, ctx, changesValue);
}

pub const ChangeCtx = struct {
    name: []const u8,
    t: *cy.Type,
    /// Inside the body of an optional chain on the parameter, whose `opt_chain_ref` is then a part of the parameter.
    chain: bool = false,
};

/// Whether the place is the local `name` or a member or an element of it.
fn rootedAt(ctx: ChangeCtx, place: *ast.Node) bool {
    const name = ctx.name;
    var root = place;
    while (true) {
        switch (root.type()) {
            .group => root = root.cast(.group).child,
            .accessExpr => root = root.cast(.accessExpr).left,
            .index_expr => root = root.cast(.index_expr).left,
            .deref => root = root.cast(.deref).left,
            // The payload of an option or a case of a choice (`p.o.?`, `t.!pair.a`).
            .unwrap => root = root.cast(.unwrap).opt,
            .unwrap_choice => root = root.cast(.unwrap_choice).left,
            .opt_chain => root = root.cast(.opt_chain).opt,
            .opt_chain_ref => return ctx.chain,
            // `meta.access(p, 'name')` names a member of `p`, and `meta.access_option_payload(p)` and
            // `meta.access_choice_case(p, ...)` its payload.
            .callExpr => {
                const call = root.cast(.callExpr);
                if (call.args.len == 0 or call.callee.type() != .accessExpr) return false;
                const right = call.callee.cast(.accessExpr).right;
                if (right.type() != .ident) return false;
                const fname = right.cast(.ident).name.slice();
                if (!std.mem.eql(u8, fname, "access") and !std.mem.eql(u8, fname, "access_option_payload") and
                    !std.mem.eql(u8, fname, "access_choice_case")) return false;
                root = call.args.ptr[0];
            },
            .ident => return std.mem.eql(u8, root.cast(.ident).name.slice(), name),
            else => return false,
        }
    }
}

/// Whether a method `name` of the type or of the type of a part (a field, the payload of an option, a case of a choice)
/// can take its receiver as `&&T`. A method that is not resolved yet may.
fn mayExBorrow(t: *cy.Type, name: []const u8, depth: u32) bool {
    if (depth > 16) return false;
    switch (t.kind()) {
        .struct_t, .choice => {},
        .option => return mayExBorrow(t.cast(.option).child_t, name, depth + 1),
        else => return false,
    }
    const type_sym = t.sym();
    const mod = if (type_sym.instance) |variant| variant.getSymTemplate().getMod() else type_sym.getMod();
    if (mod.getSym(name)) |sym| {
        if (sym.type == .func) {
            const func_sym = sym.cast(.func);
            if (!func_sym.isResolved()) return true;
            var cur: ?*cy.Func = func_sym.first;
            while (cur) |func| : (cur = func.next) {
                const params = func.sig.params();
                if (params.len > 0 and params[0].get_type().kind() == .ex_borrow) return true;
            }
        } else if (sym.type != .field) {
            return true;
        }
    }
    if (t.kind() == .choice) {
        for (t.cast(.choice).cases()) |case| {
            if (mayExBorrow(case.payload_t, name, depth + 1)) return true;
        }
        return false;
    }
    for (t.cast(.struct_t).fields()) |field| {
        if (mayExBorrow(field.type, name, depth + 1)) return true;
    }
    return false;
}

/// Whether the local can hold a borrow of a local of this function that can change its value of the type `target_t`.
fn holdsBorrow(c: *cy.Chunk, id: sema.LocalId, target_t: *cy.Type) bool {
    const local = c.varStack.items[id];
    const owned = local.parent_local != cy.NullId or local.borrow_places or for (c.borrow_loans.items) |loan| {
        if (loan.local == id) break true;
    } else false;
    if (!owned and !local.decl_t.info.borrow_only) return false;
    if (!target_t.isManaged()) return true;
    switch (local.decl_t.kind()) {
        .borrow, .ex_borrow => {},
        else => return true,
    }
    // A `&T` parameter borrows from the caller, and a reference cannot be replaced through it.
    if (!owned and local.decl_t.kind() == .borrow) return false;
    // `&&int` reaches no reference.
    const child_t = local.decl_t.getRefLikeChild().?;
    return child_t.isManaged() or child_t.info.borrow_only;
}

const HolderCtx = struct {
    c: *cy.Chunk,
    target_t: *cy.Type,
};

/// Whether the source of an operand names a local that holds a borrow (`b := &&r`, `w := W{p: &&r}`, see `holdsBorrow`).
fn namesHolder(ctx: HolderCtx, node: *ast.Node) bool {
    const c = ctx.c;
    switch (node.type()) {
        .ident => {
            const name = node.cast(.ident).name.slice();
            for (c.varStack.items[c.proc().varStart..], c.proc().varStart..) |local, id| {
                if (std.mem.eql(u8, local.name(), name) and holdsBorrow(c, @intCast(id), ctx.target_t)) return true;
            }
            return false;
        },
        .accessExpr => {
            const access = node.cast(.accessExpr);
            return namesHolder(ctx, access.left) or (access.right.type() != .ident and namesHolder(ctx, access.right));
        },
        else => return cy.format.anyChild(node, ctx, namesHolder),
    }
}

/// Whether one of the `later` operands can use a borrow of the local `id` that was made before them. Without a local
/// that holds the borrow (a fiber of a `scope` block has it), any code can.
fn laterUsesBorrow(c: *cy.Chunk, id: u8, target_t: *cy.Type, later: []const *ast.Node) bool {
    const owner: sema.LocalId = @intCast(c.proc().varStart + id);
    for (c.scope_borrows.items) |b| {
        if (b.owner == owner) return true;
    }
    for (c.varStack.items[c.proc().varStart..]) |local| {
        if (local.parent_local == owner and local.inner.local.hidden) return true;
    }
    for (later) |n| {
        if (namesHolder(.{ .c = c, .target_t = target_t }, n)) return true;
    }
    return false;
}

/// Whether an operand that is not analyzed yet (`later`) can change the place `expr`, seen from its source. For a
/// reference in a local, also whether the function that gets these operands can replace it: it can through a `&&T`, a
/// value that holds one or a fiber of a `scope` block (`t.go(b)` of `b := &&t`), and does not count it itself. The answer
/// is needed before the calls of these operands are built: a copy that is made afterwards is not destructed when the
/// fiber is cancelled in one of them, since the cancel pad of the call does not know it (N-213).
fn laterMayChange(c: *cy.Chunk, expr: *ir.Expr, root: PlaceRoot, later: []const *ast.Node) bool {
    const managed = expr.type.isManaged();
    const borrowed = switch (root) {
        .none => return false,
        .indirect => false,
        .local, .behind => |id| borrowedBefore(c, id, managed),
    };
    if (isLocalRef(expr)) {
        if (borrowed and laterUsesBorrow(c, root.local, expr.type, later)) return true;
        const name = seqLocal(c, root.local).name();
        for (later) |n| {
            if (replacesLocal(name, expr.type, n)) return true;
        }
        return false;
    }
    const runs = for (later) |n| {
        // A user operator (`x - 1` with `` fn (&A) `-` ``) runs code too, and can change a place that no local guards.
        const shared = root == .indirect or (root == .behind and isSharedPointer(c, root.behind));
        if (runsCode(c, n, !managed or borrowed or shared)) break true;
    } else false;
    if (!runs) return false;
    const id = switch (root) {
        .none => unreachable,
        .indirect => return true,
        .behind => |id| b: {
            if (!managed or isSharedPointer(c, id)) return true;
            break :b id;
        },
        .local => |id| id,
    };
    if (borrowed and laterUsesBorrow(c, id, expr.type, later)) return true;
    const name = seqLocal(c, id).name();
    for (later) |n| {
        if (namesVar(name, n)) return true;
    }
    return false;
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

/// Whether one of the operands `later` can change the place `expr` (`laterMayChange`).
pub fn laterMayReplace(c: *cy.Chunk, expr: *ir.Expr, later: []const *ast.Node) bool {
    return laterMayChange(c, expr, placeRoot(expr), later);
}

/// Whether the operand is a new value and not a place: what a call returned, or the payload that `f()!` takes out of
/// its result. It can be evaluated before a statement that a later operand adds.
pub fn isTempValue(res: sema.ExprResult) bool {
    if (res.addressable) return false;
    return res.resType == .value or (res.resType == .value_field and res.owned);
}

/// Registers the IR slot of an operand that is done. The caller pops with `seqPop` once the operands after it
/// are analyzed, on every path (`defer`).
pub fn seqPush(c: *cy.Chunk, slot: **ir.Expr, owned: bool, node: *ast.Node) !void {
    const expr = slot.*;
    // A moved local is read like a local, but the local is dead: until the consumer takes the value, nothing destructs
    // it. While it is pending, a cancel pad of a later operand's call destructs it (`semaCancelHoist`).
    const moved = owned and expr.code == .local and expr.cast(.local).moved;
    const weak = !moved and expr.code == .local;
    if (isBorrowValue(expr.type)) return seqPushLate(c, slot, node);
    // A raw pointer to a place (`*xs[k]`) reads the index.
    const pointer = expr.code == .address_of and (readsValue(expr) or cy.sema_alias.runsCode(c, expr));
    if (!moved and !weak and !pointer and seqOrderFree(expr)) return;
    try seqPushEntry(c, slot, owned, weak, node);
}

fn seqPushEntry(c: *cy.Chunk, slot: **ir.Expr, owned: bool, weak: bool, node: *ast.Node) !void {
    const expr = slot.*;
    const type_ = expr.type;
    // A borrow stays tied to its owner. It is not held in another local.
    if (isBorrowValue(type_)) return seqPushLate(c, slot, node);
    // A `void` operand that does something (a call, also of a builtin such as `xs.append(1)`) is held like the others,
    // in a `void` local: it runs before a later operand that is held (N-81).
    if (type_.kind() == .never) return;
    if (type_.kind() == .void and seqOrderFree(expr)) return;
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
        .runs = weak and cy.sema_alias.runsCode(c, expr),
        .writes = @intCast(c.ir.local_writes.items.len),
    });
    c.ir.seq_pending = c.seq_pending.items.len;
}

/// Lets the pending operands from `start` on stay where they are when nothing can change them, though they can panic
/// (`SeqEntry.panics`). Called when the arguments of a call are analyzed: what the call adds after them (the borrow mark
/// of a receiver) is after every panic of the arguments anyway.
/// An operand before one that can still be held keeps `panics`, so that it is held before that one
/// (`ps[i].set(xs[j], ss[k])` with `ss[k]` a `str`).
pub fn seqDropPanics(c: *cy.Chunk, start: usize) void {
    if (start >= c.seq_pending.items.len) return;
    var i = c.seq_pending.items.len;
    while (i > start) {
        i -= 1;
        const e = &c.seq_pending.items[i];
        seqValidate(c, e);
        if (e.dropped) continue;
        if (e.panics and e.for_panic and e.var_id == cy.NullId) {
            e.panics = false;
            e.dropped = true;
            continue;
        }
        // This one can be held, or is: the operands before it keep their order to it.
        if (e.var_id != cy.NullId or seqPendingHere(c, e)) return;
    }
}

/// Whether the receiver that was registered from the pending operand `start` on is held for its panic
/// (`SeqEntry.panics`). Its place is then not found after the arguments (`seqPushPlaceKeys`).
pub fn heldForPanic(c: *cy.Chunk, start: usize) bool {
    return c.seq_pending.items.len > start and c.seq_pending.items[start].panics;
}

/// Whether the path of the place `expr` calls a builtin index (`ir.Buffer.pureCall`).
fn pathIndexes(c: *cy.Chunk, expr: *ir.Expr) bool {
    var cur = expr;
    while (true) {
        switch (cur.code) {
            .field => cur = cur.cast(.field).rec,
            .deref => cur = cur.cast(.deref).expr,
            .unwrap_nz => cur = cur.cast(.unwrap_nz).option,
            .unwrap_addr => cur = cur.cast(.unwrap_addr).choice,
            .address_of => cur = cur.cast(.address_of).expr,
            .call => {
                const call = cur.cast(.call);
                if (c.ir.pureCall(call.func)) return true;
                if (call.numArgs == 0) return false;
                cur = call.args[0];
            },
            else => return false,
        }
    }
}

fn isBorrowValue(type_: *cy.Type) bool {
    return type_.kind() == .borrow or type_.kind() == .ex_borrow or type_.info.borrow_only;
}

/// Registers an operand that is not evaluated before a statement that a later operand adds: a borrow (`pick(&o)`) or a
/// place behind one (`pick(&o).n`). Only one that runs code of the program (`lateCode`) or reads an index that a later
/// operand can change (`&xs[k]`, `holdLateValues`) matters.
fn seqPushLate(c: *cy.Chunk, slot: **ir.Expr, node: *ast.Node) !void {
    const runs = cy.sema_alias.runsCode(c, slot.*);
    if (!runs and !readsValue(slot.*)) return;
    try c.seq_pending.append(c.alloc, .{
        .slot = slot,
        .orig = slot.*,
        .owned = false,
        .node = node,
        .depth = c.ir.stmtBlockStack.items.len,
        .proc_depth = c.semaProcs.items.len,
        .root = .none,
        .calls = c.ir.call_count,
        .borrows = @intCast(c.ir.borrow_roots.items.len),
        .weak = false,
        .late = true,
        .runs = runs,
        .writes = @intCast(c.ir.local_writes.items.len),
    });
    c.ir.seq_pending = c.seq_pending.items.len;
}

/// Whether one of the first `end` pending operands runs code of the program after a statement that is added now. Returns
/// what that code can have got (`CodeEnd`).
pub fn lateCode(c: *cy.Chunk, end: usize) ?cy.sema_alias.CodeEnd {
    const items = c.seq_pending.items[0..@min(end, c.seq_pending.items.len)];
    var res: ?cy.sema_alias.CodeEnd = null;
    for (items, 0..) |*e, i| {
        if (!e.runs or e.var_id != cy.NullId or !seqInBlock(c, e)) continue;
        // The operands before the first one are evaluated by then.
        if (res == null) res = codeAfter(c, i);
        res.?.writes = e.writes;
        res.?.borrows = e.borrows;
    }
    return res;
}

/// What the operands from the pending operand `idx` on add.
pub fn codeAfter(c: *cy.Chunk, idx: usize) cy.sema_alias.CodeEnd {
    if (idx == 0 or idx > c.seq_pending.items.len) return .{};
    const e = &c.seq_pending.items[idx - 1];
    return .{ .from_writes = e.writes, .from_borrows = e.borrows };
}

/// Whether `seqFlush` would evaluate a pending operand before an earlier one that stays where it is (`seqPushLate`) and
/// runs code.
pub fn flushReorders(c: *cy.Chunk) bool {
    var late = false;
    for (c.seq_pending.items) |*e| {
        if (e.late) {
            if (e.runs and seqInBlock(c, e)) late = true;
        } else if (late and seqPendingHere(c, e) and (!e.weak or e.panics or seqMayChange(c, e))) return true;
    }
    return false;
}

/// Whether the late operand `expr` reads a value that can change before the consumer uses it: an index in the path of a
/// borrow, a value in a literal that holds borrows (`k` of `P{o: &xs[0], n: k}`), or a plain local. A value behind a
/// borrow (`self.n`) is registered by `seqPushPlaceArg2` when that matters.
fn readsValue(expr: *ir.Expr) bool {
    var cur = expr;
    if (isPlainPlace(cur)) return true;
    while (true) {
        switch (cur.code) {
            .field => cur = cur.cast(.field).rec,
            .deref => cur = cur.cast(.deref).expr,
            .unwrap_nz => cur = cur.cast(.unwrap_nz).option,
            .unwrap_addr => cur = cur.cast(.unwrap_addr).choice,
            .address_of => cur = cur.cast(.address_of).expr,
            .trait => cur = cur.cast(.trait).ref,
            .lift => cur = cur.cast(.lift).child,
            .init_case => cur = cur.cast(.init_case).child,
            .init => {
                const init = cur.cast(.init);
                for (init.args[0..init.nargs]) |part| if (partReadsValue(part)) return true;
                return false;
            },
            .call => {
                const call = cur.cast(.call);
                if (call.numArgs == 0) return false;
                for (call.args[1..call.numArgs]) |arg| if (partReadsValue(arg)) return true;
                cur = call.args[0];
            },
            else => return false,
        }
    }
}

fn partReadsValue(part: *ir.Expr) bool {
    if (isBorrowValue(part.type)) return readsValue(part);
    // A managed value is copied or moved out of its place before.
    return !part.type.isManaged() and !isConstValue(part);
}

/// Whether the operand is a plain value in a local or in a field of one.
fn isPlainPlace(expr: *ir.Expr) bool {
    return !isBorrowValue(expr.type) and !expr.type.isManaged() and placeRoot(expr) == .local;
}

fn isConstValue(expr: *ir.Expr) bool {
    return switch (expr.code) {
        .const8, .const16, .const32, .const64, .truev, .falsev, .voidv, .undef, .string, .func, .func_ptr,
        .init_zero => true,
        else => false,
    };
}

/// Evaluates the late operand `idx` now when it is a call that returns a borrow (`first(&o)`), into a hidden local of the
/// borrow type (N-223). It would otherwise run after the later operands that are held in locals. The borrow stays tied
/// to the call for the alias checks (`alias_temp_src`), which already take the borrow of a call as made at its turn.
/// A place (`&G.xs[i()]`) is not held: it is found after the arguments (N-79, N-248). Returns whether it was held.
fn holdLateCode(c: *cy.Chunk, idx: usize) !bool {
    const e = c.seq_pending.items[idx];
    if (c.place_trial or e.keys or e.var_id != cy.NullId) return false;
    if (lateBorrowCall(c, e.orig)) {
        // A computed index of an element that the call borrows is held when a local keeps the borrow
        // (`sema_alias.holdElemIndexes`). It would be read from the call's arguments after this local holds the call,
        // so such a call stays in place (`inner(&ys[k + 0][0])`).
        if (try cy.sema_alias.hasElemIndexesToHold(c, e.orig)) return false;
        try holdLateCall(c, idx);
        return true;
    }
    // The values in the path of a place (`&rs[pr(0)]`, `P2{p: &zs[k], r: next(&&k)}`) are held in their order, up to
    // a part that cannot be held. The place itself is found where it is used.
    var stopped = false;
    try holdCodeIn(c, e.slot, &stopped);
    const still = cy.sema_alias.runsCode(c, e.slot.*);
    c.seq_pending.items[idx].runs = still;
    return !still;
}

/// `holdLateCall` for a call inside a late operand. Undone with the operand's attempt (`slot_undo`).
fn holdCallSlot(c: *cy.Chunk, slot: **ir.Expr) !void {
    const expr = slot.*;
    if (c.move_undo_depth > 0) try c.slot_undo.append(c.alloc, .{ .slot = slot, .orig = expr });
    const temp = try sema_local.declareHiddenLocal(c, "_seq", expr.type, sema.ExprResult.init2(expr), expr.node);
    const local = &c.varStack.items[temp.id];
    const decl: *ir.Stmt = @ptrCast(local.inner.local.declIrStart);
    decl.cast(.declare_local).seq = true;
    local.type = .dead;
    const read = try c.ir.newExpr(.local, expr.type, expr.node, .{ .id = local.inner.local.id });
    try c.alias_temp_src.append(c.alloc, .{ .local = read, .orig = expr });
    slot.* = read;
}

/// Holds the parts of `slot` in their order of evaluation (`holdLateCode`). Stops at a part that runs code and cannot
/// be held: a hook that finds a place, a call that returns a managed value, a trait call.
fn holdCodeIn(c: *cy.Chunk, slot: **ir.Expr, stopped: *bool) anyerror!void {
    if (stopped.*) return;
    const expr = slot.*;
    switch (expr.code) {
        .field => return holdCodeIn(c, &expr.cast(.field).rec, stopped),
        .deref => return holdCodeIn(c, &expr.cast(.deref).expr, stopped),
        .unwrap_nz => return holdCodeIn(c, &expr.cast(.unwrap_nz).option, stopped),
        .unwrap_addr => return holdCodeIn(c, &expr.cast(.unwrap_addr).choice, stopped),
        .address_of => return holdCodeIn(c, &expr.cast(.address_of).expr, stopped),
        .trait => return holdCodeIn(c, &expr.cast(.trait).ref, stopped),
        .lift => return holdCodeIn(c, &expr.cast(.lift).child, stopped),
        .init_case => return holdCodeIn(c, &expr.cast(.init_case).child, stopped),
        .init => {
            const init = expr.cast(.init);
            for (0..init.nargs) |i| try holdCodePart(c, @constCast(&init.args[i]), stopped);
        },
        .call, .call_trait => {
            if (lateBorrowCall(c, expr)) {
                if (try cy.sema_alias.hasElemIndexesToHold(c, expr)) {
                    stopped.* = true;
                    return;
                }
                return holdCallSlot(c, slot);
            }
            if (expr.code == .call_trait) {
                stopped.* = true;
                return;
            }
            const call = expr.cast(.call);
            if (!cy.sema_alias.builtinIndex(c, call.func) or cy.sema_call.mapEntryRunsScript(call.func)) {
                stopped.* = true;
                return;
            }
            if (call.numArgs == 0) return;
            try holdCodeIn(c, @constCast(&call.args[0]), stopped);
            for (1..call.numArgs) |i| try holdCodePart(c, @constCast(&call.args[i]), stopped);
        },
        else => if (cy.sema_alias.runsCode(c, expr)) {
            stopped.* = true;
        },
    }
}

fn holdCodePart(c: *cy.Chunk, slot: **ir.Expr, stopped: *bool) !void {
    if (stopped.*) return;
    if (isBorrowValue(slot.*.type)) return holdCodeIn(c, slot, stopped);
    if (slot.*.type.isManaged()) {
        if (cy.sema_alias.runsCode(c, slot.*)) stopped.* = true;
        return;
    }
    if (partReadsValue(slot.*)) return holdLateValue(c, slot, null);
}

/// Whether `expr` is a call of the program that returns a borrow that is not managed. A hook that finds a place
/// (`@index_addr`) runs after the arguments (N-248).
fn lateBorrowCall(c: *cy.Chunk, expr: *ir.Expr) bool {
    if (expr.type.isManaged() or !isBorrowValue(expr.type)) return false;
    switch (expr.code) {
        .call => if (std.mem.startsWith(u8, expr.cast(.call).func.name(), "@")) return false,
        .call_trait => {},
        else => return false,
    }
    return cy.sema_alias.runsCode(c, expr);
}

fn holdLateCall(c: *cy.Chunk, idx: usize) !void {
    const e = c.seq_pending.items[idx];
    if (c.move_undo_depth > 0) try c.slot_undo.append(c.alloc, .{ .slot = e.slot, .orig = e.orig });
    const temp = try sema_local.declareHiddenLocal(c, "_seq", e.orig.type, sema.ExprResult.init2(e.orig), e.node);
    const local = &c.varStack.items[temp.id];
    const decl: *ir.Stmt = @ptrCast(local.inner.local.declIrStart);
    decl.cast(.declare_local).seq = true;
    local.type = .dead;
    const read = try c.ir.newExpr(.local, e.orig.type, e.node, .{ .id = local.inner.local.id });
    try c.alias_temp_src.append(c.alloc, .{ .local = read, .orig = e.orig });
    const entry = &c.seq_pending.items[idx];
    entry.slot.* = read;
    entry.decl = decl;
    entry.var_id = @intCast(temp.id);
    entry.runs = false;
}

/// The call that a borrow held in `_seq` came from (`holdLateCall`), or `expr` itself.
fn heldBorrowOrig(c: *cy.Chunk, expr: *ir.Expr) *ir.Expr {
    if (expr.code != .local or !isBorrowValue(expr.type) or expr.type.isManaged()) return expr;
    const local = seqLocal(c, expr.cast(.local).id);
    if (!local.inner.local.hidden or !std.mem.eql(u8, local.name(), "_seq")) return expr;
    return cy.sema_alias.tempCallOf(c, expr) orelse expr;
}

/// Evaluates the values that the late operand `idx` reads (`readsValue`) into locals, when an operand after it can
/// change them. The operand itself stays where it is, but it then reads the values of its turn
/// (`eat(&zs[k], bump(&&k))`). Before a block, every value is held, since none can be held once the block is analyzed
/// (`seqFlushBlock`).
fn holdLateValues(c: *cy.Chunk, idx: usize, block: bool) !void {
    // The declarations can grow `seq_pending`.
    const e = c.seq_pending.items[idx];
    if (e.runs or e.keys) return;
    const since: ?*const SeqEntry = if (block) null else &e;
    if (isPlainPlace(e.slot.*)) return holdLateValue(c, e.slot, since);
    return holdValuesIn(c, e.slot, since);
}

/// Holds the values that `slot` reads and that an operand after `e` can change. Without `e`, all of them.
fn holdValuesIn(c: *cy.Chunk, slot: **ir.Expr, e: ?*const SeqEntry) anyerror!void {
    const expr = slot.*;
    switch (expr.code) {
        .field => return holdValuesIn(c, &expr.cast(.field).rec, e),
        .deref => return holdValuesIn(c, &expr.cast(.deref).expr, e),
        .unwrap_nz => return holdValuesIn(c, &expr.cast(.unwrap_nz).option, e),
        .unwrap_addr => return holdValuesIn(c, &expr.cast(.unwrap_addr).choice, e),
        .address_of => return holdValuesIn(c, &expr.cast(.address_of).expr, e),
        .trait => return holdValuesIn(c, &expr.cast(.trait).ref, e),
        .lift => return holdValuesIn(c, &expr.cast(.lift).child, e),
        .init_case => return holdValuesIn(c, &expr.cast(.init_case).child, e),
        .init => {
            const init = expr.cast(.init);
            for (0..init.nargs) |i| try holdPart(c, @constCast(&init.args[i]), e);
        },
        .call => {
            const call = expr.cast(.call);
            if (call.numArgs == 0) return;
            // The place that the call goes through is found first.
            try holdValuesIn(c, @constCast(&call.args[0]), e);
            for (1..call.numArgs) |i| try holdPart(c, @constCast(&call.args[i]), e);
        },
        else => {},
    }
}

fn holdPart(c: *cy.Chunk, slot: **ir.Expr, e: ?*const SeqEntry) !void {
    if (isBorrowValue(slot.*.type)) return holdValuesIn(c, slot, e);
    if (partReadsValue(slot.*)) return holdLateValue(c, slot, e);
}

fn holdLateValue(c: *cy.Chunk, slot: **ir.Expr, e: ?*const SeqEntry) !void {
    const expr = slot.*;
    if (expr.code == .local and cy.sema_alias.isHiddenLocal(c, expr)) return;
    if (e != null and !valueChanged(c, expr, e.?)) return;
    if (c.move_undo_depth > 0) try c.slot_undo.append(c.alloc, .{ .slot = slot, .orig = expr });
    const temp = try sema_local.declareHiddenLocal(c, "_seq", expr.type, sema.ExprResult.init2(expr), expr.node);
    const local = &c.varStack.items[temp.id];
    local.inner.local.declIrStart.cast(.declare_local).seq = true;
    local.type = .dead;
    slot.* = try c.ir.newExpr(.local, expr.type, expr.node, .{ .id = local.inner.local.id });
}

/// Whether an operand after `e` can change the local `id`, which holds a plain value.
fn localChangedSince(c: *cy.Chunk, id: u8, e: *const SeqEntry) bool {
    return cy.sema_alias.localChanged(c, id, .{ .from_writes = e.writes, .from_borrows = e.borrows });
}

/// Whether an operand after `e` can change the plain value `expr`.
fn valueChanged(c: *cy.Chunk, expr: *ir.Expr, e: *const SeqEntry) bool {
    if (isConstValue(expr)) return false;
    switch (expr.code) {
        .local => return localChangedSince(c, expr.cast(.local).id, e),
        .field => return !expr.type.isManaged() and placeChanged(c, expr, e),
        .lift => return valueChanged(c, expr.cast(.lift).child, e),
        .init_case => return valueChanged(c, expr.cast(.init_case).child, e),
        .init => {
            const init = expr.cast(.init);
            for (init.args[0..init.nargs]) |part| if (valueChanged(c, part, e)) return true;
            return false;
        },
        inline .add, .sub, .imul => |code| return valueChanged(c, expr.cast(code).left, e) or
            valueChanged(c, expr.cast(code).right, e),
        .call => return !cy.sema_alias.isPlainLen(c, expr.cast(.call)) or placeChanged(c, expr.cast(.call).args[0], e),
        else => return true,
    }
}

/// Whether an operand after `e` can change the place `expr`, seen from its local (`st` of `st.k` and `st.xs.len()`).
fn placeChanged(c: *cy.Chunk, expr: *ir.Expr, e: *const SeqEntry) bool {
    var cur = expr;
    while (true) switch (cur.code) {
        .field => cur = cur.cast(.field).rec,
        .address_of => cur = cur.cast(.address_of).expr,
        .local => {
            if (ir.isIndirectType(cur.type)) return true;
            return localChangedSince(c, cur.cast(.local).id, e);
        },
        else => return true,
    };
}

/// Registers an operand result. A place (a local, a field) is not registered: its consumer can take its address.
pub fn seqPushRes(c: *cy.Chunk, res: *sema.ExprResult, node: *ast.Node) !void {
    if (res.resType != .value) return;
    if (res.addressable) return seqPushLate(c, &res.ir, node);
    try seqPush(c, &res.ir, res.owned, node);
}

/// Registers the receiver of a trait call that is a place, the argument `idx` of `args` and the only one of `irs`. It is
/// evaluated early when a later argument or the method can change it.
pub fn seqPushPlaceValue(c: *cy.Chunk, irs: []*ir.Expr, args: sema_func.CallArgs, idx: usize, node: *ast.Node) !void {
    const slot = &irs[0];
    if (placeRoot(slot.*) == .none) return;
    const len = c.seq_pending.items.len;
    try seqPushEntry(c, slot, false, true, node);
    if (c.seq_pending.items.len == len) return;
    c.seq_pending.items[len].receiver = slot.*.type.kind() == .ref_trait;
    try seqHoldNow(c, args.after(idx), earlierBorrows(c, irs, args, idx));
}

/// Registers an argument that is a place (a local, a field, an element, a global), the argument `idx` of `args`. It is
/// the last one of `irs`, the arguments that are analyzed.
/// - A `^T` or a function value in a local is passed without counting it (`sema_func.ownOrManageArg`). When a later
///   argument or the function can replace it (`show(r, set(&&r))`, `show(r, w)` of `w := W{p: &&r}`), the call gets a
///   copy, which keeps the object alive (N-211).
/// - A plain value is read in its order, unless a later argument adds a statement. It is then evaluated before that
///   statement when an argument in between can change it (`f(y, inc(&y), g() ?else 2)`, N-212).
pub fn seqPushPlaceArg(c: *cy.Chunk, irs: []*ir.Expr, args: sema_func.CallArgs, idx: usize, node: *ast.Node) !void {
    const len = c.seq_pending.items.len;
    try seqPushPlaceArg2(c, irs, args, idx, node);
    if (c.seq_pending.items.len != len) return;
    const slot = &irs[irs.len - 1];
    // A plain value matters only when a later argument runs code.
    if (!isBorrowValue(slot.*.type)) for (args.after(idx)) |n| {
        if (runsCode(c, n, false)) break;
    } else return;
    try seqPushLate(c, slot, node);
}

fn seqPushPlaceArg2(c: *cy.Chunk, irs: []*ir.Expr, args: sema_func.CallArgs, idx: usize, node: *ast.Node) !void {
    const slot = &irs[irs.len - 1];
    const expr = slot.*;
    if (expr.type.isManaged() and !isLocalRef(expr)) {
        // A value read through a raw pointer is lent without a copy (`sema_func.isRawPointerRead`). It is copied when a
        // later operand calls a function, which can write through the pointer (`two(p.*, replace(p))`).
        if (sema_func.isRawPointerReadIr(expr)) {
            const len = c.seq_pending.items.len;
            try seqPushEntry(c, slot, false, true, node);
            if (c.seq_pending.items.len > len) try seqHoldNow(c, args.after(idx), false);
        }
        return;
    }
    const len = c.seq_pending.items.len;
    try seqPushTakeArg(c, slot, node);
    if (c.seq_pending.items.len > len) return;
    const root = placeRoot(expr);
    if (root == .none) return;
    const later = args.after(idx);
    if (expr.type.isManaged()) {
        const borrows = earlierBorrows(c, irs, args, idx);
        if (later.len == 0 and !borrows and !borrowedBefore(c, root.local, true)) return;
        try seqPushEntry(c, slot, false, true, node);
        if (c.seq_pending.items.len > len) try seqHoldNow(c, later, borrows);
    } else {
        // A value read through a builtin index keeps the order of its panic to an argument that adds a statement
        // (`f(xs[i], ys[j..][0])`, `xs[i].fmt(.dec, {width: ys[j]})`, `SeqEntry.panics`).
        // A receiver that is passed by value is held as a whole, and the keys of its place are then not pending operands
        // of their own (`heldForPanic`). One that is lent stays a place that is found after the arguments.
        const receiver = idx < args.pre.len and args.pre[idx].type == .receiver;
        const panics = !c.place_trial and pathIndexes(c, expr) and !(receiver and (isBorrowValue(expr.type) or holdsRawPtr(expr.type)));
        const changes = laterMayChange(c, expr, root, later);
        if (!panics and !changes) return;
        try seqPushEntry(c, slot, false, true, node);
        if (c.seq_pending.items.len > len) {
            c.seq_pending.items[len].panics = panics;
            c.seq_pending.items[len].for_panic = !changes;
        }
    }
}

/// Whether an argument that is analyzed already holds an exclusive borrow of the reference in the last one of `irs`
/// (`show(w, r)`, `show(W{p: &&r}, r)`), or a pointer to it (`show(*r, r)`). The function can then replace the reference
/// while it runs.
fn earlierBorrows(c: *cy.Chunk, irs: []*ir.Expr, args: sema_func.CallArgs, idx: usize) bool {
    const expr = irs[irs.len - 1];
    if (!isLocalRef(expr)) return false;
    // A receiver can come with arguments that are analyzed before the call (`t + b`).
    if (idx + 1 >= args.pre.len) {
        for (irs[0 .. irs.len - 1]) |arg| {
            if (arg.type.info.ex_borrow or holdsRawPtr(arg.type)) break;
        } else return false;
    }
    const id = expr.cast(.local).id;
    const name = seqLocal(c, id).name();
    const holders = if (borrowedBefore(c, id, true)) HolderCtx{ .c = c, .target_t = expr.type } else null;
    for (args.pre, 0..) |arg, i| {
        if (i != idx and earlierBorrowsIn(holders, name, expr.type, arg.node)) return true;
    }
    for (args.end[0..@min(idx -| args.pre.len, args.end.len)]) |n| {
        if (earlierBorrowsIn(holders, name, expr.type, n)) return true;
    }
    return false;
}

fn earlierBorrowsIn(holders: ?HolderCtx, name: []const u8, t: *cy.Type, node: *ast.Node) bool {
    if (holders) |ctx| {
        if (namesHolder(ctx, node)) return true;
    }
    return replacesLocal(name, t, node);
}

/// `replacesVar` for a local of the type `t`. A member of a `str` or a struct that the caller lends (`Type.lentValue`)
/// is part of the value that is lent (`changesValue`): `show(x, View{p: &&x.name})`.
fn replacesLocal(name: []const u8, t: *cy.Type, node: *ast.Node) bool {
    if (t.lentValue()) return changesValue(.{ .name = name, .t = t }, node);
    return replacesVar(name, node);
}

/// Whether a value of the type is a raw pointer or a struct or an option with one in it.
pub fn holdsRawPtr(type_: *cy.Type) bool {
    return switch (type_.kind()) {
        .pointer => !type_.cast(.pointer).ref,
        .option => holdsRawPtr(type_.cast(.option).child_t),
        .struct_t => for (type_.cast(.struct_t).fields()) |field| {
            if (holdsRawPtr(field.type)) break true;
        } else false,
        else => false,
    };
}

/// Holds the managed place that was registered last when one of the `later` operands can change it, or `always`. The
/// copy then exists before their calls are built, so the cancel pads of these calls destruct it
/// (`sema_call.semaCancelPad`).
fn seqHoldNow(c: *cy.Chunk, later: []const *ast.Node, always: bool) !void {
    if (c.seq_flushing) return;
    const idx = c.seq_pending.items.len - 1;
    const e = &c.seq_pending.items[idx];
    if (!e.weak or e.owned or !e.orig.type.isManaged() or !e.orig.type.is_copyable()) return;
    if (!always and !laterMayChange(c, e.orig, e.root, later)) {
        e.unchanged = true;
        return;
    }
    e.early = true;
    // The declaration of the local evaluates the operands before it first (`seqFlush`), but not this one.
    c.seq_flushing = true;
    defer c.seq_flushing = false;
    try seqFlushEntries(c, idx, false);
    try seqHold(c, idx);
}

/// Reads the left operand of an `&self` operator method (`Name + f()`) before the right one when the right one can
/// change it: a `str`, `^T` or `Func` in a global or behind a `^T`, which no borrow check guards (N-80). A `NoCopy`
/// value is not copied, so it is still read after the right one. A local is
/// guarded by the exclusive borrow check instead (`s + f(&&s)`), as for a method receiver.
pub fn seqHoldOperatorLeft(c: *cy.Chunk, left: *sema.ExprResult, right_n: *ast.Node, node: *ast.Node) !void {
    if (isTempValue(left.*) or !left.type.isManaged() or !left.type.lentByCaller()) return;
    if (left.resType != .varSym) switch (placeRoot(left.ir)) {
        .indirect => {},
        .behind => |id| if (!isSharedPointer(c, id)) return,
        else => return,
    };
    const start = c.seq_pending.items.len;
    defer seqPop(c, start);
    try seqPushValue(c, left, &.{right_n}, node);
}

/// Registers an operand that the consumer reads by value (the left operand of a binary expression). A place is
/// registered too: it is evaluated early when a later operand can change it (`seqMayChange`). `later` are the operands
/// that are analyzed after it.
pub fn seqPushValue(c: *cy.Chunk, res: *sema.ExprResult, later: []const *ast.Node, node: *ast.Node) !void {
    if (isTempValue(res.*)) return seqPush(c, &res.ir, res.owned, node);
    switch (res.resType) {
        .value, .value_local, .value_field => {},
        // A managed global is read before a later operand changes it when a copy costs a retain (`str`, `^T`, N-80).
        // The borrow of another one is guarded where it is taken (`sema_alias`).
        .varSym => if (res.type.isManaged() and !res.type.lentByCaller()) return,
        else => return,
    }
    if (placeRoot(res.ir) == .none) return seqPushLate(c, &res.ir, node);
    const len = c.seq_pending.items.len;
    try seqPushEntry(c, &res.ir, res.owned, true, node);
    if (c.seq_pending.items.len > len) {
        // A value read through a builtin index keeps the order of its panic (`xs[i] == cs[j].v`, `SeqEntry.panics`).
        c.seq_pending.items[len].panics = !res.owned and pathIndexes(c, res.ir);
        try seqHoldNow(c, later, false);
    }
}

/// Resets the entry `e` when the local that was declared for it is gone. An overload candidate that does not match
/// discards the locals and statements of its attempt (`sema_func.matchRtOverload`), and a local that was declared for a
/// pending operand goes with them.
pub fn seqValidate(c: *cy.Chunk, e: *SeqEntry) void {
    if (e.var_id == cy.NullId) return;
    if (e.var_id < c.varStack.items.len) {
        const local = &c.varStack.items[e.var_id];
        if (@as(?*ir.Stmt, @ptrCast(local.inner.local.declIrStart)) == e.decl) return;
    }
    e.slot.* = e.orig;
    e.var_id = cy.NullId;
    e.decl = null;
    // A late call held in its own local (`holdLateCall`) runs code again where it is used.
    if (e.late and !e.runs) e.runs = cy.sema_alias.runsCode(c, e.orig);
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

/// Whether a weak operand is held before a block that is not known to change it: a value that costs nothing to copy. A
/// managed place is still read after the block. One that the source of the block can change is held already
/// (`seqHoldNow`), before the condition of the block is built.
fn seqHoldsForBlock(c: *cy.Chunk, e: *const SeqEntry) bool {
    if (e.root == .none) return false;
    // No operand can change a hidden local (the result of a branch, `f() ?else 0`).
    if (e.orig.code == .local and cy.sema_alias.isHiddenLocal(c, e.orig)) return false;
    return !e.orig.type.isManaged() and !ir.isIndirectType(e.orig.type);
}

fn seqFlush2(c: *cy.Chunk, block: bool) anyerror!void {
    if (c.seq_flushing) return;
    c.seq_flushing = true;
    defer c.seq_flushing = false;
    return seqFlushEntries(c, c.seq_pending.items.len, block);
}

/// Evaluates the pending operands before `end`.
fn seqFlushEntries(c: *cy.Chunk, end: usize, block: bool) !void {
    var late_code = false;
    for (0..end) |i| {
        seqValidate(c, &c.seq_pending.items[i]);
        const e = &c.seq_pending.items[i];
        if (e.late and seqInBlock(c, e)) {
            // The code of an operand that stays where it is runs later, and can change the values of those after it.
            // A call that returns a borrow is evaluated now instead (`holdLateCall`, N-223).
            if (!late_code and e.runs and !try holdLateCode(c, i)) {
                late_code = true;
            } else if (!late_code) try holdLateValues(c, i, block);
            continue;
        }
        if (!seqPendingHere(c, e)) continue;
        if (e.weak and !seqMayChange(c, e)) {
            // Held for its panic before the later operands are analyzed, one of which can still change the place
            // (`gs[i] == cs[0] + 1` with a user `+`): a managed value is copied.
            if (!e.panics and (!block or !seqHoldsForBlock(c, e))) continue;
            e.early = true;
        }
        if (!seqCanHold(c, e)) continue;
        try seqHold(c, i);
    }
    for (c.seq_pending.items[0..end]) |*e| {
        if (e.var_id == cy.NullId and seqInBlock(c, e)) e.passed = true;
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
        if (seqReadLate(c, e) and seqCanHold(c, e)) last = i;
    }
    const end = last orelse return;
    var late_code = false;
    for (0..end + 1) |i| {
        seqValidate(c, &c.seq_pending.items[i]);
        const e = &c.seq_pending.items[i];
        if (e.late and seqInBlock(c, e)) {
            if (!late_code and e.runs and !try holdLateCode(c, i)) {
                late_code = true;
            } else if (!late_code) try holdLateValues(c, i, false);
            continue;
        }
        if (!seqPendingHere(c, e)) continue;
        if (i != end and e.weak and !seqMayChange(c, e)) continue;
        if (!seqCanHold(c, e)) continue;
        try seqHold(c, i);
    }
}

/// `seqSettle` for the arguments of a call. They are passed in their order, so only a reference that a later argument
/// can have replaced has to be held. `seqHoldNow` has held it already when the source shows the borrow.
pub fn seqSettleArgs(c: *cy.Chunk, start: usize) !void {
    for (c.seq_pending.items[start..]) |*e| {
        if (e.weak and seqPendingHere(c, e) and e.orig.type.isManaged() and seqMayChange(c, e)) return seqSettle(c, start);
    }
}

/// Whether the entry is not held yet and belongs to the current statement block and proc.
fn seqPendingHere(c: *cy.Chunk, e: *const SeqEntry) bool {
    return !e.late and e.var_id == cy.NullId and seqInBlock(c, e);
}

fn seqInBlock(c: *cy.Chunk, e: *const SeqEntry) bool {
    return !e.dropped and e.depth == c.ir.stmtBlockStack.items.len and e.proc_depth == c.semaProcs.items.len;
}

/// Whether the operand is held as a copy (`seqHold`): a managed value that a later operand can replace. A `NoCopy`
/// value cannot be copied, so it is read where it is used.
fn seqCopies(c: *cy.Chunk, e: *const SeqEntry) bool {
    return !e.owned and e.orig.type.isManaged() and (e.early or seqMayChange(c, e));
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
            local.seq_owned = true;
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
    } else {
        local.seq_owned = true;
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
    // The place itself is registered already. Only the code besides its keys runs where it is used.
    var k = c.seq_pending.items.len;
    while (k > 0) {
        k -= 1;
        const e = &c.seq_pending.items[k];
        if (e.orig != expr) continue;
        if (e.late) {
            e.keys = true;
            e.runs = cy.sema_alias.runsCodeBesidesKeys(c, expr);
        }
        break;
    }
    // The innermost call is evaluated first.
    var i = calls.items.len;
    while (i > 0) {
        i -= 1;
        const call = calls.items[i];
        for (1..call.numArgs) |n| {
            const slot: **ir.Expr = @constCast(&call.args[n]);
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
            // once, so it would take the key twice. A `^T`, a function or a `str` is not taken: the caller releases it
            // (`sema_func.ownOrManageArg`).
            const taken = key.type.isManaged() and !key.type.lentByCaller();
            // A `str` key in a local is lent to the call. A later read of the place finds it again from a copy that
            // no write of the local changes (`r := via(&g.m[s])`, `sema_alias.livePlace`).
            const lent_str = lentKeyToHold(c, key);
            if (seqOrderFree(key) and !(key.code == .local and (taken or lent_str))) continue;
            if (key.type.kind() == .borrow or key.type.kind() == .ex_borrow or key.type.info.borrow_only) continue;
            if (c.move_undo_depth > 0) try c.slot_undo.append(c.alloc, .{ .slot = slot, .orig = key });
            var init = sema.ExprResult.init2(key);
            if (lent_str) {
                const id = cy.sema_alias.liveLocalOfIr(c, key.cast(.local).id).?;
                init = try sema_expr.sema_copy(c, try sema_expr.semaLocal(c, id, node), node);
            }
            const held = try sema_local.declareHiddenLocal(c, "_key", key.type, init, node);
            c.varStack.items[held.id].lifetime = .initTemp();
            var read = try sema_expr.semaLocal(c, held.id, node);
            // Each use of the place takes its own copy of a key that the call takes.
            if (taken) read = try sema_expr.sema_copy(c, read, node);
            slot.* = read.ir;
        }
    }
}

/// Whether `key` is a `str` key in a local that is lent to an index call and is not yet held (`holdPlaceKeys`).
pub fn lentKeyToHold(c: *cy.Chunk, key: *ir.Expr) bool {
    if (key.type.id() != bt.Str or key.code != .local) return false;
    const id = cy.sema_alias.liveLocalOfIr(c, key.cast(.local).id) orelse return false;
    return !cy.sema_alias.isKeptKey(c.varStack.items[id]);
}

/// Ends the registrations since `start`. The consumer now owns the values held for it.
pub fn seqPop(c: *cy.Chunk, start: usize) void {
    for (c.seq_pending.items[start..]) |*e| {
        seqValidate(c, e);
        if (e.var_id != cy.NullId and !e.copied) {
            c.varStack.items[e.var_id].type = .dead;
        }
        if (e.passed and e.var_id == cy.NullId) c.cancel_pads_passed = true;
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
/// of one (`total(xs)`, `Box{v: s.xs}`). A later use of the local is an error that names this place. A value that `move`
/// could not take is left to the copy error. See `docs/decisions/project_last_use.md`.
pub fn canMoveImplicitly(c: *cy.Chunk, expr: sema.ExprResult) bool {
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
    if (local.inner.local.isParam and local.inner.local.lent) return false;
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
pub fn semaMove(c: *cy.Chunk, res: sema.ExprResult, child: *ast.Node) !sema.ExprResult {
    return semaMove2(c, res, true, child);
}

/// Ends the local that `res` reads as a move does, but nothing takes its value (`sema_local.semaConsumeLocal`).
pub fn semaEndLocal(c: *cy.Chunk, res: sema.ExprResult, node: *ast.Node) !void {
    _ = try semaMove2(c, res, false, node);
}

/// `copy_lent`: a move of a parameter that the caller lends returns a copy of it.
fn semaMove2(c: *cy.Chunk, res_: sema.ExprResult, copy_lent: bool, child: *ast.Node) !sema.ExprResult {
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
    // The caller destructs a lent parameter, so a move of it moves a copy. The parameter ends here all the same.
    const lent = local.inner.local.isParam and local.inner.local.lent;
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
        try cy.sema_alias.noteMovedBorrows(c, c.temp_access_path.var_id);
        const moved_id = c.temp_access_path.var_id;
        try noteMovedRef(c, moved_id);
        const copy: ?sema.ExprResult = if (lent and copy_lent) try semaOwn(c, res, child) else null;
        c.temp_access_path.var_id = moved_id;
        c.varStack.items[moved_id].type = .dead;
        try c.moved_sites.put(c.alloc, c.temp_access_path.var_id, child);
        if (cross) try c.branch_moves.append(c.alloc, c.temp_access_path.var_id);
        if (copy) |cp| return cp;
        if (res.ir.code == .local) {
            res.ir.cast(.local).moved = true;
        }
        // A value like a call result, not a read of a local: the local is dead.
        return sema.ExprResult.initOwned(res.ir);
    }

    // move member.
    if (lent) {
        // `sema_local.lendParams` copies a parameter whose member the body moves (`changesValue`).
        return c.reportError("Internal error: a lent parameter is written.", child);
    }
    // A member whose own member moved is moved whole only as the rest of it (`move w.in` after `move w.in.a`): the
    // moved part would be destructed again (N-254).
    try cy.sema_access.checkPartialMoveWhole(c, res, "move", child);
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
    try c.member_moves.put(c.alloc, @intFromPtr(res.ir), .{
        .var_id = c.temp_access_path.var_id,
        .offset = @intCast(start),
        .len = @intCast(c.temp_access_path.state_len),
    });

    res.owned = true;
    // Not a place any more: the member is inactive in its local, so a use that reads it in place (`(move w.a).n`) would
    // leave it to nobody. Like a moved local, it is a value that its consumer takes or a temporary destructs (N-253).
    res.addressable = false;
    // The moved value is whole: the access path of its local, where the member is now inactive, does not apply to its
    // parts (`(move w.b).n` after `move w.a`, N-254).
    res.check_struct_field_access = false;
    return res;
}

/// A member that a move made inactive in the state of its local (`Chunk.member_moves`).
pub const MemberMove = struct {
    var_id: sema.LocalId,
    offset: u32,
    len: u32,
};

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
/// A move of the local `id` replaces it for the operands before it, which read a `^T`, a function value or a `str` from
/// it without a copy (`isLocalRef`, `replacedSince`): `two(x, eat(move x))` holds a copy of the first `x` before the
/// move.
pub fn noteMovedRef(c: *cy.Chunk, id: sema.LocalId) !void {
    const local = c.varStack.items[id];
    if (local.type != .local or local.inner.local.id > std.math.maxInt(u8)) return;
    if (!local.decl_t.lentByCaller() and local.decl_t.kind() != .ref_trait) return;
    try c.ir.noteBorrow(.{ .id = @intCast(local.inner.local.id), .replaces = true });
}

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
    // A late operand whose parts a failed candidate held runs code again where it is used (`holdLateCode`).
    if (c.slot_undo.items.len > mark.slots) {
        for (c.seq_pending.items) |*e| {
            if (e.late and !e.runs and !e.keys and e.var_id == cy.NullId) e.runs = cy.sema_alias.runsCode(c, e.slot.*);
        }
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
    /// The address of a place in the memory of another value (`G[k]`, `holdPlaceKeys`). It is found once after the
    /// arguments and again after the call, since the arguments and the call can change that value, each time into a
    /// hidden local (`ptr`) and from its own copy of this expression (`sema_call.clonePlace`).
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

/// The names that the place `node` starts with: `s.xs` of `s.xs`, `g` of `(g)`, `p` of `p.*`, `xs` of `xs[0].ys`. In the
/// body of `s.xs?.append(...)` the receiver stands for the payload of `s.xs`.
fn placePath(c: *cy.Chunk, node: *ast.Node) ?*ast.Node {
    var cur = node;
    var chains = c.opt_chains.items.len;
    while (!isNameChain(cur)) {
        cur = switch (cur.type()) {
            .group => cur.cast(.group).child,
            .deref => cur.cast(.deref).left,
            .index_expr => cur.cast(.index_expr).left,
            .accessExpr => cur.cast(.accessExpr).left,
            .unwrap => cur.cast(.unwrap).opt,
            .unwrap_choice => cur.cast(.unwrap_choice).left,
            .callExpr => cur.cast(.callExpr).callee,
            .opt_chain_ref => b: {
                if (chains == 0) return null;
                // The option of an inner chain can read the payload of the chain around it (`a?.xs?.append(...)`).
                chains -= 1;
                break :b c.opt_chains.items[chains].opt;
            },
            else => return null,
        };
    }
    return cur;
}

/// Whether the expression `node` reads the place `path` (`g`, `s.xs`), a part of it (`s.xs.len`), or a value that holds
/// it (`s`). A different field (`s.n`) does not read it. A method call on a parent (`s.sum()`) can read it.
fn mentionsPlace(path: *ast.Node, node: *ast.Node) bool {
    switch (node.type()) {
        .ident, .accessExpr => {
            if (isNameChain(node)) return chainsOverlap(path, node);
            const access = node.cast(.accessExpr);
            return mentionsPlace(path, access.left) or
                (access.right.type() != .ident and mentionsPlace(path, access.right));
        },
        .callExpr => {
            // The last name is a method. It can read every part of its receiver.
            const call = node.cast(.callExpr);
            const read = switch (call.callee.type()) {
                .ident => false,
                .accessExpr => mentionsPlace(path, call.callee.cast(.accessExpr).left),
                else => mentionsPlace(path, call.callee),
            };
            if (read) return true;
            for (call.args.slice()) |arg| {
                if (mentionsPlace(path, arg)) return true;
            }
            return false;
        },
        else => return cy.format.anyChild(node, path, mentionsPlace),
    }
}

/// Whether the node is a name or a name with fields (`a`, `a.b.c`).
fn isNameChain(node: *ast.Node) bool {
    var cur = node;
    while (cur.type() == .accessExpr) {
        if (cur.cast(.accessExpr).right.type() != .ident) return false;
        cur = cur.cast(.accessExpr).left;
    }
    return cur.type() == .ident;
}

/// Whether two name chains start with the same names, up to the length of the shorter one.
fn chainsOverlap(a: *ast.Node, b: *ast.Node) bool {
    var a_buf: [8][]const u8 = undefined;
    var b_buf: [8][]const u8 = undefined;
    const a_names = chainNames(a, &a_buf);
    const b_names = chainNames(b, &b_buf);
    for (0..@min(a_names.len, b_names.len)) |i| {
        if (!std.mem.eql(u8, a_names[i], b_names[i])) return false;
    }
    return true;
}

/// The names of a chain, from the first one on. The names that do not fit in `buf` are left out.
fn chainNames(node: *ast.Node, buf: [][]const u8) []const []const u8 {
    var last = node;
    var len: usize = 0;
    if (node.type() == .accessExpr) {
        len = chainNames(node.cast(.accessExpr).left, buf).len;
        last = node.cast(.accessExpr).right;
    }
    if (len < buf.len) {
        buf[len] = last.cast(.ident).name.slice();
        len += 1;
    }
    return buf[0..len];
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
    // The place was analyzed before the arguments and is found here, after them: a cancel inside a call that finds it
    // destructs the locals of the arguments too (N-237).
    try cy.sema_call.semaPlacePads(c, addr.ir);
    // `restoreGlobal` finds a place in the memory of another value again.
    if (take.through_call) take.place_addr = addr.ir;
    // The address is taken once for the statements here, which run nothing in between. For another place the way back
    // uses it too.
    take.ptr = (try sema_local.declareHiddenLocal(c, "_place", ptr_t, addr, node)).id;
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

    const path = placePath(c, node) orelse return;
    for (args, nodes) |arg_, arg_n| {
        // A borrow that a call returned and that is held in `_seq` (N-223) is still that call.
        const arg = heldBorrowOrig(c, arg_);
        if (argReadsNoGlobal(arg)) continue;
        if (mentionsPlace(path, arg_n)) {
            const read_src = c.nodeString(path);
            // The payload in `s.xs?.append(...)` has no name in the source.
            const taken = if (node.type() == .opt_chain_ref) read_src else c.nodeString(node);
            return c.reportErrorFmt("The method takes `{}` out while it runs, so this argument cannot read `{}`. Read it into a local first.", &.{v(taken), v(read_src)}, arg_n);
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
        if (!mayRunScript(c, heldBorrowOrig(c, arg))) continue;
        return c.reportErrorFmt("`{}` borrows into a list or a map that a global holds, but this argument can run code that changes the global and moves what the borrow points to. Read the argument into a local first.", &.{v(c.nodeString(nodes[0]))}, arg_n);
    }
}

/// The address of the place that `take` took: a read of the hidden local that holds it.
fn takeAddr(c: *cy.Chunk, take: GlobalTake, node: *ast.Node) !*ir.Expr {
    return (try sema_expr.semaLocal(c, take.ptr, node)).ir;
}

/// Adds the statement of `@no_suspend` that starts (`on`) or ends the part of a statement where the fiber cannot
/// suspend while a global is put back (`core.zig` `no_suspend_global`).
fn noSuspend(c: *cy.Chunk, on: bool, node: *ast.Node) !void {
    const delta: i64 = @as(i64, cy.core.no_suspend_global);
    const arg = try cy.sema_lit.semaConst(c, @bitCast(if (on) delta else -delta), c.sema.i64_t, node);
    const args = try c.ir.allocArray(*ir.Expr, 1);
    args[0] = arg.ir;
    const call = try cy.sema_call.sema_call_ir(c, c.sema.no_suspend_fn, args, node);
    _ = try c.ir.pushStmt(.discard, node, .{ .expr = call.ir });
}

/// Runs the call `res` that took a place (`takeGlobal`) and moves the value back. The result of the call is kept in a
/// hidden local, so the place holds its value again when the result is used.
pub fn restoreGlobal(c: *cy.Chunk, take_: GlobalTake, res: sema.ExprResult, node: *ast.Node) !sema.ExprResult {
    var take = take_;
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
    if (take.place_addr) |addr| {
        // The call can have moved a place in the memory of another value, so it is found again, once for the
        // statements here, which run nothing of the program before `_place` is written: the empty value that the
        // place holds is destructed after the taken value is back. This use of the place has its own calls: their
        // cancel pads destruct the locals that are alive here (the result, the taken value), not those of the first
        // use (N-237).
        //
        // The fiber cannot suspend while the place is found again (`core.zig` `no_suspend_global`): a fiber cancelled
        // there would destruct the taken value and leave the place empty, so the global would lose it. The two
        // `@no_suspend` statements are a plain pair: the place is found by a call that returns a pointer or panics, so
        // nothing leaves between them but a panic, which ends the thread.
        const again = try cy.sema_call.clonePlace(c, addr);
        try cy.sema_call.semaPlacePads(c, again);
        try noSuspend(c, true, node);
        take.ptr = (try sema_local.declareHiddenLocal(c, "_place", again.type, sema.ExprResult.init(again, again.type), node)).id;
        try noSuspend(c, false, node);
    }
    if (take.check) try checkTakenEmpty(c, take, node);
    // Move the empty value out and the taken value back, then destruct the empty value. Its destruction is last, so code
    // that it could run does not move the place between the two writes.
    const read = try c.ir.newExpr(.deref, take.type, node, .{ .expr = try takeAddr(c, take, node) });
    const cur = try sema_local.declareHiddenLocal(c, "_temp", take.type, sema.ExprResult.init(read, take.type), node);
    const taken = try sema_expr.semaLocal(c, take.local, node);
    _ = try c.ir.pushStmt(.set_deref, node, .{ .ptr = try takeAddr(c, take, node), .right = taken.ir });
    c.varStack.items[take.local].type = .dead;
    try sema_local.semaDestructLocal(c, &c.varStack.items[cur.id], node);
    c.varStack.items[cur.id].type = .dead;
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
