const std = @import("std");
const cy = @import("cyber.zig");
const ir = cy.ir;
const bt = cy.types.BuiltinTypes;
const sema_func = cy.sema_func;
const ct_inline = cy.ct_inline;
const Argument = cy.sema_func.Argument;
const fmt = cy.fmt;
const v = fmt.v;
const ast = cy.ast;
const log = cy.log.scoped(.sema);
const sema = cy.sema;
const sema_local = cy.sema_local;
const sema_borrow = cy.sema_borrow;
const sema_call = cy.sema_call;
const sema_expr = cy.sema_expr;
const sema_assign = cy.sema_assign;
const sema_access = cy.sema_access;
const sema_switch = cy.sema_switch;
const sema_move = cy.sema_move;
const sema_init = cy.sema_init;
const sema_lit = cy.sema_lit;

pub fn semaStmts(c: *cy.Chunk, stmts: []const *ast.Node) anyerror!void {
    const saved_ctx = c.stmt_ctx;
    defer c.stmt_ctx = saved_ctx;
    const comp = c.compiler;
    if (comp.recover and comp.recover_chunk == c) {
        // The first statements checked in a pass are those of the body.
        if (comp.recover_stmt_depth == null) comp.recover_stmt_depth = c.resolve_stack.items.len;
        if (comp.recover_skip.count() > 0) {
            var ends: BorrowEnds = .empty;
            defer ends.deinit(c.alloc);
            if (stmts.len > 0) try addCaptureEnd(c, &ends, stmts);
            try cy.sema_alias.addBlockHoldSlots(c, stmts);
            for (stmts, 0..) |stmt, i| {
                const var_start = c.varStack.items.len;
                c.stmt_ctx = .{ .stmts = stmts, .idx = i, .block = c.semaBlocks.items.len - 1 };
                try semaStmt(c, stmt);
                // A skipped declaration ends the block: the rest would report its names as undeclared.
                if (comp.recover_skip.contains(stmt) and declaresLocal(stmt)) return;
                try endBorrowsAfter(c, &ends, stmts, i, var_start);
            }
            return;
        }
    }
    var ends: BorrowEnds = .empty;
    defer ends.deinit(c.alloc);
    if (stmts.len > 0) try addCaptureEnd(c, &ends, stmts);
    try cy.sema_alias.addBlockHoldSlots(c, stmts);
    for (stmts, 0..) |stmt, i| {
        const var_start = c.varStack.items.len;
        c.stmt_ctx = .{ .stmts = stmts, .idx = i, .block = c.semaBlocks.items.len - 1 };
        try semaStmt(c, stmt);
        try endBorrowsAfter(c, &ends, stmts, i, var_start);
    }
}

/// Reports a variable of the generator that is borrowed while the generator waits at a `yield`. The frame is saved at
/// the `yield` and restored where the consumer calls `next`, which can be another place of the stack. The borrow would
/// still point to the old place. Two cases are allowed:
/// - The variable is a `^T`. It is not the value itself, and what it points to does not move.
/// - The `yield` statement is the last one that names the borrow (`yield p.*`). The borrow is read before the generator
///   waits.
fn checkNoBorrowAcrossYield(c: *cy.Chunk, node: *ast.Node) !void {
    var id: usize = c.proc().varStart;
    while (id < c.varStack.items.len) : (id += 1) {
        const local = &c.varStack.items[id];
        if (local.type != .local) continue;
        const borrows = @as(usize, local.active_borrows) + local.active_ex_borrows;
        if (borrows == 0) continue;
        if (local.decl_t.isObjectLike()) continue;
        if (borrowsEndAtStmt(c, @intCast(id)) == borrows) continue;
        if (borrowedByForLoop(c, @intCast(id))) {
            return c.reportErrorFmt("`{}` is borrowed by the `for` loop across a `yield`. A generator moves its variables while it waits, so the loop could not go on after `yield`. Loop over the indexes instead (`for 0..{}.len() |i|:`, then `yield {}[i]`), or keep the value in a `^T`.", &.{v(local.name()), v(local.name()), v(local.name())}, node);
        }
        return c.reportErrorFmt("`{}` is borrowed across a `yield`. A generator moves its variables while it waits, so a borrow of one cannot be used after `yield`. Borrow it again after the `yield`, or keep the value in a `^T`.", &.{v(local.name())}, node);
    }
}

/// Whether a `for` loop holds a borrow of `owner`: the hidden `_iterable` local of `for owner |x|:`.
fn borrowedByForLoop(c: *cy.Chunk, owner: sema.LocalId) bool {
    var id: usize = c.proc().varStart;
    while (id < c.varStack.items.len) : (id += 1) {
        const holder = c.varStack.items[id];
        if (holder.type != .local or !holder.inner.local.hidden) continue;
        if (holder.parent_local != owner) continue;
        if (std.mem.eql(u8, holder.name(), "_iterable")) return true;
    }
    return false;
}

/// How many borrows of `owner` end with the current statement. They are held by locals of the current block that no
/// later statement names (`endBorrowsAfter` ends them).
fn borrowsEndAtStmt(c: *cy.Chunk, owner: sema.LocalId) usize {
    const ctx = c.stmt_ctx;
    if (ctx.block != c.semaBlocks.items.len - 1) return 0;
    var n: usize = 0;
    var id: usize = c.block().varStart;
    while (id < c.varStack.items.len) : (id += 1) {
        const holder = c.varStack.items[id];
        if (holder.type != .local or holder.inner.local.hidden) continue;
        if (holder.parent_local != owner) continue;
        if (!holder.decl_t.info.borrow_only or holder.decl_t.isManaged()) continue;
        const last = lastNamingStmt(c, ctx.stmts, ctx.idx, holder.name()) orelse continue;
        if (last != ctx.idx or sema_borrow.isPointedInto(c, @intCast(id))) continue;
        n += 1;
    }
    return n;
}

const BorrowEnd = struct {
    local: sema.LocalId,
    /// The index of the last statement of the block that names the local.
    last: usize,
};

const BorrowEnds = std.ArrayListUnmanaged(BorrowEnd);

/// Ends the borrows whose last use is the statement `stmts[i]` (non-lexical borrow lifetimes). A local of the block
/// that can hold a borrow stops counting as a borrow of its owner after the last statement of the block that names it,
/// not at the end of the block. Only a local without a destructor ends early, because a destructor runs at the end of
/// the block and could read the borrow. A statement names the local when its source text has the name as a word, so a
/// mention in a nested block, a lambda or a string interpolation counts.
/// See `docs/decisions/project_borrow_model.md` "비어휘적 수명".
fn endBorrowsAfter(c: *cy.Chunk, ends: *BorrowEnds, stmts: []const *ast.Node, i: usize, var_start: usize) !void {
    // A local of the REPL's top level is read by later inputs.
    if (c.vm.config.persist_main and c.proc().func == null and c.semaBlocks.items.len == 1) return;
    // The locals that the statement declared in this block.
    var id = var_start;
    while (id < c.varStack.items.len) : (id += 1) {
        const local = c.varStack.items[id];
        if (local.type != .local or local.inner.local.hidden) continue;
        if (!local.decl_t.info.borrow_only or local.decl_t.isManaged()) continue;
        const last = lastNamingStmt(c, stmts, i, local.name()) orelse continue;
        try ends.append(c.alloc, .{ .local = @intCast(id), .last = last });
    }
    // A local that another live local points into (`hr := &h`) keeps its borrows while the other one lives, because a
    // borrow that is read through the other one (`hr.b`) needs them. Such a local ends after a later statement.
    var progress = true;
    while (progress) {
        progress = false;
        var j: usize = 0;
        while (j < ends.items.len) {
            const end = ends.items[j];
            if (end.last != i or sema_borrow.isPointedInto(c, end.local)) {
                j += 1;
                continue;
            }
            const local = &c.varStack.items[end.local];
            sema_borrow.unbindBorrowLocal(c, local);
            local.borrow_ended = true;
            _ = ends.swapRemove(j);
            progress = true;
        }
    }
    var j: usize = 0;
    while (j < ends.items.len) {
        if (ends.items[j].last != i) {
            j += 1;
            continue;
        }
        if (i + 1 < stmts.len) {
            ends.items[j].last = i + 1;
            j += 1;
        } else {
            // The end of the block ends it.
            _ = ends.swapRemove(j);
        }
    }
    // The runtime marks of the places behind a reference whose owner no local borrows now.
    try cy.sema_alias.endFreeHolds(c, stmts[i]);
}

/// Adds the borrow capture of a `switch` case (`Block.end_capture`) to `ends`. The capture is declared before the
/// statements of the case and ends after the last statement that names it. The case can then change what the capture
/// borrowed: `case .s |&x|: n := x.len(); c.s = Ch.n(n)`.
fn addCaptureEnd(c: *cy.Chunk, ends: *BorrowEnds, stmts: []const *ast.Node) !void {
    const id = c.block().end_capture;
    if (id == cy.NullId) return;
    c.block().end_capture = cy.NullId;
    const local = c.varStack.items[id];
    if (!local.decl_t.info.borrow_only or local.decl_t.isManaged()) return;
    const last = lastNamingStmt(c, stmts, 0, local.name()) orelse return;
    try ends.append(c.alloc, .{ .local = id, .last = last });
}

/// Whether a statement of `stmts` can name `name`.
pub fn namesLocal(c: *cy.Chunk, stmts: []const *ast.Node, name: []const u8) bool {
    if (stmts.len == 0) return false;
    if ((lastNamingStmt(c, stmts, 0, name) orelse return true) > 0) return true;
    const code = c.alloc.dupe(u8, stmtText(c, stmts, 0) orelse return true) catch return true;
    defer c.alloc.free(code);
    sema_borrow.codeText(code);
    return namesWord(code, name);
}

/// The index of the last statement from `i` on whose source text names `name`, or null when it cannot be told.
pub fn lastNamingStmt(c: *cy.Chunk, stmts: []const *ast.Node, i: usize, name: []const u8) ?usize {
    const src_id = stmts[i].src();
    var last = i;
    var k = i + 1;
    while (k < stmts.len) : (k += 1) {
        if (stmts[k].src() != src_id) return null;
        if (isStaticDecl(stmts[k])) continue;
        const text = stmtText(c, stmts, k) orelse return null;
        if (!namesWord(text, name)) continue;
        // Not a name in a comment or in the literal part of a string (`-- r is done`, `'r'`).
        const code = c.alloc.dupe(u8, text) catch return null;
        defer c.alloc.free(code);
        sema_borrow.codeText(code);
        if (namesWord(code, name)) last = k;
    }
    return last;
}

/// Whether a statement after `i` that has a block of its own (`if`, a loop, `switch`, ...) can assign the local `name`
/// (`if c: best = &xs[0][0]`, `w.p = &xs[0][0]`, `best, k = ...`). True when it cannot be told.
pub fn laterBlockNames(c: *cy.Chunk, stmts: []const *ast.Node, i: usize, name: []const u8, whole: bool) bool {
    return blockNamesFrom(c, stmts, i + 1, name, whole);
}

/// `laterBlockNames` for the statements from `first` on.
pub fn blockNamesFrom(c: *cy.Chunk, stmts: []const *ast.Node, first: usize, name: []const u8, whole: bool) bool {
    if (first >= stmts.len) return false;
    const src_id = stmts[first].src();
    var k = first;
    while (k < stmts.len) : (k += 1) {
        if (stmts[k].src() != src_id) return true;
        if (isStaticDecl(stmts[k])) continue;
        switch (stmts[k].type()) {
            .assign_stmt, .op_assign_stmt, .var_decl, .returnStmt, .returnExprStmt, .breakStmt, .continueStmt,
            .passStmt => continue,
            else => {},
        }
        // A statement that the parser made (the capture of `|&&x|`) can sit before the one it follows.
        const text = stmtText(c, stmts, k) orelse ownText(c, stmts[k]) orelse return true;
        if (!namesWord(text, name)) continue;
        const code = c.alloc.dupe(u8, text) catch return true;
        defer c.alloc.free(code);
        sema_borrow.codeText(code);
        if (assignsWord(code, name, whole)) return true;
    }
    return false;
}

/// The source text of `stmt` from its start to the end of its last line.
pub fn ownText(c: *cy.Chunk, stmt: *ast.Node) ?[]const u8 {
    const src = c.compiler.chunks.items[stmt.src()].src;
    const start = stmt.pos();
    var end = stmt.end();
    if (start == cy.NullId or end == cy.NullId or start > end or end > src.len) return null;
    while (end < src.len and src[end] != '\n') end += 1;
    return src[start..end];
}

/// Whether a line of `code` names `name` as a word before a `=` that assigns. With `whole`, only an assignment of the
/// whole local counts (`best = v`, `best, k = v`, `k, best = v`). Otherwise a write through it (`w.p = v`) counts too.
fn assignsWord(code: []const u8, name: []const u8, whole: bool) bool {
    var pos: usize = 0;
    while (std.mem.indexOfPos(u8, code, pos, name)) |idx| {
        pos = idx + 1;
        const after = idx + name.len;
        if (after < code.len and sema_move.isIdentChar(code[after])) continue;
        if (idx > 0) {
            const prev = code[idx - 1];
            if (sema_move.isIdentChar(prev)) continue;
            if (prev == '.' and !(idx > 1 and code[idx - 2] == '.')) continue;
        }
        if (whole) {
            var a = after;
            while (a < code.len and code[a] == ' ') a += 1;
            var b = idx;
            while (b > 0 and code[b - 1] == ' ') b -= 1;
            const in_list = (a < code.len and code[a] == ',') or (b > 0 and code[b - 1] == ',');
            const assigns_here = a < code.len and code[a] == '=' and isAssignAt(code, a);
            if (!assigns_here and !in_list) continue;
            if (assigns_here) return true;
        }
        var k = after;
        while (k < code.len and code[k] != '\n') : (k += 1) {
            if (code[k] == '=' and isAssignAt(code, k)) return true;
        }
    }
    return false;
}

fn isAssignAt(code: []const u8, k: usize) bool {
    const before: u8 = if (k > 0) code[k - 1] else ' ';
    const next: u8 = if (k + 1 < code.len) code[k + 1] else ' ';
    return !(before == '=' or before == '!' or before == '<' or before == '>' or next == '=' or next == '>');
}

/// Whether a statement is a declaration of the top level that cannot read the locals of the main block. A function
/// does not capture them, and a type, a `const`, a `global` or an import is evaluated apart from them. Without this
/// check, `fn later(): r := 5` after `r := &h.xs[0]` would keep the borrow of `r` to the end (N-44).
fn isStaticDecl(stmt: *ast.Node) bool {
    return switch (stmt.type()) {
        .funcDecl, .template, .struct_decl, .cstruct_decl, .cunion_decl, .custom_type_decl, .enumDecl, .impl_decl,
        .trait_decl, .type_alias_decl, .type_const_decl, .const_decl, .global_decl, .use_alias, .import_stmt => true,
        else => false,
    };
}

/// Whether `text` has `name` as a word. A word after one `.` is a member (`h.r`), not a local. One after `..` is.
fn namesWord(text: []const u8, name: []const u8) bool {
    return countNames(text, name) > 0;
}

/// How many times `text` has `name` as a word (`namesWord`).
pub fn countNames(text: []const u8, name: []const u8) usize {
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
        n += 1;
    }
    return n;
}

/// The source text of the statement `stmts[i]`, up to the next statement or the end of its last line.
pub fn stmtText(c: *cy.Chunk, stmts: []const *ast.Node, i: usize) ?[]const u8 {
    const stmt = stmts[i];
    const src = c.compiler.chunks.items[stmt.src()].src;
    const start = stmt.pos();
    var end: usize = undefined;
    if (i + 1 < stmts.len) {
        if (stmts[i + 1].src() != stmt.src()) return null;
        end = stmts[i + 1].pos();
    } else {
        end = stmt.end();
        if (end == cy.NullId) return null;
        while (end < src.len and src[end] != '\n') end += 1;
    }
    if (start == cy.NullId or start > end or end > src.len) return null;
    return src[start..end];
}

/// Whether a statement declares a name for the statements after it in its block.
fn declaresLocal(stmt: *ast.Node) bool {
    return switch (stmt.type()) {
        .var_decl => true,
        .multi_stmt => stmt.cast(.multi_stmt).decl,
        .ct_stmt => stmt.cast(.ct_stmt).child.type() == .var_decl,
        else => false,
    };
}

/// Checks a statement. With error recovery, a statement that failed in an earlier pass of the body is skipped
/// (`BodyRecover`). The block then counts as not reaching its end, so that a skipped `return` does not make the
/// function look like one without a `return`.
/// When the statement fails, the innermost statement of the body that failed is recorded for the next pass.
pub fn semaStmt(c: *cy.Chunk, node: *ast.Node) !void {
    try sema.enterNest(c, node);
    defer c.compiler.sema_nest -= 1;
    // A statement starts without the mark of an operand that an earlier statement left, and a nested statement (in a
    // lambda) does not take the mark of the statement around it (`sema_call.semaOperandPads`).
    const saved_pads_passed = c.cancel_pads_passed;
    c.cancel_pads_passed = false;
    defer c.cancel_pads_passed = saved_pads_passed;
    // The marks that a write of an outer statement passes are not of this statement (`sema_alias.pushCheck`).
    const saved_own = c.alias_own;
    c.alias_own = &.{};
    defer c.alias_own = saved_own;
    const saved_consumer = c.alias_pad_consumer;
    c.alias_pad_consumer = null;
    defer c.alias_pad_consumer = saved_consumer;
    if (!isStaticDecl(node)) try cy.sema_alias.prepareBranchTag(c, node);
    const mark = cy.sema_alias.stmtMark(c);
    errdefer cy.sema_alias.resetStmt(c, mark);
    try cy.sema_alias.checkHeadHolds(c, mark);
    const saved_created = c.alias_stmt_created;
    c.alias_stmt_created = mark.created;
    defer c.alias_stmt_created = saved_created;
    const saved_keeps = c.alias_stmt_keeps;
    c.alias_stmt_keeps = c.compiler.scope_keeps.items.len;
    defer c.alias_stmt_keeps = saved_keeps;
    const saved_scope_marks = c.alias_stmt_scope_marks;
    c.alias_stmt_scope_marks = mark.scope_marks;
    defer c.alias_stmt_scope_marks = saved_scope_marks;
    const saved_global_created = c.alias_stmt_global_created;
    c.alias_stmt_global_created = mark.global_created;
    defer c.alias_stmt_global_created = saved_global_created;
    const saved_local_writes = c.alias_stmt_local_writes;
    c.alias_stmt_local_writes = mark.local_writes;
    defer c.alias_stmt_local_writes = saved_local_writes;
    const saved_borrow_roots = c.alias_stmt_borrow_roots;
    c.alias_stmt_borrow_roots = mark.borrow_roots;
    defer c.alias_stmt_borrow_roots = saved_borrow_roots;
    const saved_pending = c.alias_stmt_pending;
    c.alias_stmt_pending = mark.pending;
    defer c.alias_stmt_pending = saved_pending;
    const saved_block = c.alias_stmt_block;
    c.alias_stmt_block = c.semaBlocks.items.len;
    defer c.alias_stmt_block = saved_block;
    const saved_srcs = c.alias_stmt_branch_srcs;
    c.alias_stmt_branch_srcs = mark.branch_srcs;
    defer c.alias_stmt_branch_srcs = saved_srcs;
    try semaStmt1(c, node);
    // The borrows of places behind a reference that the statement kept in locals.
    try cy.sema_alias.endStmtHolds(c, mark);
}

fn semaStmt1(c: *cy.Chunk, node: *ast.Node) !void {
    const comp = c.compiler;
    if (!comp.recover or comp.recover_chunk == null) return semaStmt2(c, node);
    if (comp.recover_skip.contains(node)) {
        if (c.semaBlocks.items.len > 0) c.block().endReachable = false;
        return;
    }
    const lens = comp.refLens();
    semaStmt2(c, node) catch |err| {
        if (comp.recover_failed_stmt == null and comp.recover_chunk == c and node.src() == c.id and
            comp.recover_stmt_depth == c.resolve_stack.items.len)
        {
            comp.recover_failed_stmt = node;
            comp.recover_failed_lens = lens;
        }
        return err;
    };
    // A failure inside the statement that was handled is not a failure of the body.
    comp.recover_failed_stmt = null;
}

fn semaExprStmt(c: *cy.Chunk, node: *ast.Node) !void {
    if (node.type() == .unwrap_res_or_block) {
        return semaElseBlockStmt(c, node.cast(.unwrap_res_or_block), node);
    }
    const var_start = c.varStack.items.len;
    const expr = try c.semaExpr(node, .{});
    try semaExprStmtEnd(c, expr, var_start, node);
}

/// Checks `f() !else |err|: block` as a statement. It means `try: f()!` with `else |err|: block`. A statement needs no
/// value after the block, so the block may reach its end, and the program goes on after the statement:
/// `os.remove_file(p) !else |err|: print(err)`. In an expression the block must still leave (`return`, `break`, ...),
/// because the expression needs a value.
fn semaElseBlockStmt(c: *cy.Chunk, unwrap: *ast.UnwrapResOrBlock, node: *ast.Node) !void {
    // The call is checked first, outside of the block. A `!` in its arguments leaves the function or goes to an
    // enclosing `try`, not to the block.
    const var_start = c.varStack.items.len;
    const res = try c.sema_expr_cstr_template(unwrap.res, c.sema.result_tmpl);
    const res_local = try sema_local.declareHiddenLocal(c, "_else_res", res.type, res, unwrap.res);

    const tree = &c.parser.ast;
    const unwrap_res = try tree.newNode(.unwrap_res, .{
        .res = unwrap.res,
        // The whole statement, so that a message that quotes it (`_ = g() !else return`) keeps the `!else`.
        .end = node.end(),
        .outer_res = true,
    });
    const expr_stmt = try tree.newNode(.exprStmt, .{ .child = @ptrCast(unwrap_res) });
    const body = try tree.dupeNodes(&.{@ptrCast(expr_stmt)});
    const catch_stmt = try tree.newNode(.catchStmt, .{
        .errorVar = unwrap.capture,
        .stmts = @constCast(unwrap.else_stmts),
        .src = node.src(),
        .pos = node.pos(),
    });
    const try_stmt = try tree.newNode(.tryStmt, .{
        .stmts = body,
        .catchStmt = catch_stmt,
        .pos = node.pos(),
    });
    c.updateAstView(tree.view());
    try c.else_stmt_results.append(c.alloc, res_local.id);
    defer c.else_stmt_results.items.len -= 1;
    try sema_try_stmt(c, try_stmt);
    try sema_local.popLocals(c, var_start, node);
}

/// The statement part of an expression statement, after the expression itself was analyzed.
pub fn semaExprStmtEnd(c: *cy.Chunk, expr: sema.ExprResult, var_start: usize, node: *ast.Node) !void {
    if (expr.resType == .ct_value and expr.data.ct_value.type.id() == bt.Void) {
        // A call that took a global ran already and left hidden locals (`restoreGlobal`).
        try sema_local.popLocals(c, var_start, node);
        return;
    }

    if (expr.type.id() != bt.Void and expr.type.id() != bt.Never) {
        const name = try c.sema.allocTypeName(expr.type);
        defer c.alloc.free(name);

        try sema_call.checkDroppedSliceResult(c, expr.type, node);
        if (expr.type.kind() == .result) {
            return c.reportErrorFmt("The error case of `{}` is not handled. Add `!` after the call to unwrap it, or handle the error with `!else` or `try`.", &.{v(name)}, node);
        } else {
            // Shows the fix with the text of the statement when that text is short (`xs.pop()`).
            if (node.src() == c.id) {
                const text = c.ast.nodeString(node);
                if (text.len <= 60 and std.mem.indexOfScalar(u8, text, '\n') == null) {
                    return c.reportErrorFmt("A value of the type `{}` is not used. Write `_ = {}` to drop it.", &.{v(name), v(text)}, node);
                }
            }
            return c.reportErrorFmt("A value of the type `{}` is not used. Write `_ = ...` to drop it.", &.{v(name)}, node);
        }
    }

    _ = try c.ir.pushStmt(.discard, node, .{ .expr = expr.ir });
    if (expr.type.id() == bt.Never) {
        c.block().endReachable = false;
        // A `never` call does not return, so destructing its temporaries would be dead code.
        try sema_local.popLocals2(c, var_start, false, node);
        return;
    }
    try sema_local.popLocals(c, var_start, node);
}

fn semaStmt2(c: *cy.Chunk, node: *ast.Node) !void {
    // The borrow owners that the statement notes end with it (`noteBorrowOwner`).
    const saved_pending_start = c.borrow_pending_start;
    c.borrow_pending_start = @intCast(c.borrow_pending.items.len);
    defer {
        c.borrow_pending.items.len = c.borrow_pending_start;
        c.borrow_pending_start = saved_pending_start;
    }
    c.curNode = node;

    // Expected start in `varStack` for each statement.
    var exp_var_start: usize = undefined;
    if (cy.Trace) {
        exp_var_start = c.varStack.items.len;
        const node_str = c.encoder.formatTrunc(node);
        log.tracev("stmt.{s}: \"{s}\"", .{@tagName(node.type()), node_str});
    }
    c.cur_cont_expr = null;

    // A statement after an unreachable one (after `return`, `break`, `panic`) is allowed, like in Python and JS.

    switch (node.type()) {
        .exprStmt => {
            const stmt = node.cast(.exprStmt);
            try semaExprStmt(c, stmt.child);
        },
        .breakStmt => {
            const var_start = c.varStack.items.len;
            try semaScopeExitJoin(c, c.loopBlock(c.proc().block_start), node);
            try semaBreak(c, node);
            try sema_local.popLocals2(c, var_start, false, node);
        },
        .continueStmt => {
            const var_start = c.varStack.items.len;
            try semaScopeExitJoin(c, c.loopBlock(c.proc().block_start), node);
            try semaContinue(c, node);
            try sema_local.popLocals2(c, var_start, false, node);
        },
        .ct_stmt => {
            // Only allow ad hoc evaluation in a function context.
            // Top level ct stmts are evaluated separately.
            if (c.proc().func != null) {
                const ct_stmt = node.cast(.ct_stmt);
                _ = try ct_inline.evalStmt(c, ct_stmt);
            }
        },
        .var_decl => {
            try sema_local.localDecl(c, node.cast(.var_decl), );
            return;
        },
        .op_assign_stmt => {
            const stmt = node.cast(.op_assign_stmt);
            switch (stmt.op) {
                .bitwiseOr,
                .bitwiseAnd,
                .bitwiseLeftShift,
                .bitwiseRightShift,
                .bitwiseXor,
                .star,
                .slash,
                .percent,
                .pow,
                .plus,
                .minus => {},
                else => {
                    return c.reportErrorFmt("This compound assignment is not supported: {}.", &.{v(stmt.op)}, node);
                }
            }
            if (try sema_call.semaOpAssignMethod(c, node)) return;
            try sema_assign.semaAssignStmt(c, node, stmt.left, node, .{ .rhsOpAssignBinExpr = true });
            return;
        },
        .assign_stmt => {
            const stmt = node.cast(.assign_stmt);
            try sema_assign.semaAssignStmt(c, node, stmt.left, stmt.right, .{});
            return;
        },
        .multi_stmt => {
            try sema_assign.semaMultiStmt(c, node);
            return;
        },
        .trait_decl,
        .struct_decl,
        .cstruct_decl,
        .cunion_decl,
        .const_decl => {
            // A top-level constant of the main script is a module constant already.
            const proc = c.proc();
            if (proc.func != null or proc.block_depth > 1) {
                try sema_local.declareLocalConst(c, node.cast(.const_decl));
            }
        },
        .passStmt,
        .global_decl,
        .custom_type_decl,
        .type_alias_decl,
        .type_const_decl,
        .use_alias,
        .import_stmt,
        .template,
        .enumDecl,
        .funcDecl => {
            // Nop.
        },
        .for_iter_stmt => {
            const stmt = node.cast(.for_iter_stmt);

            const wrap = try pushLoopWrap(c, node);
            const hidden = try sema_local.pushBlock(c, node);
            c.block().move_branch = .plain;
            {
                const iterable_n: *ast.Node = @ptrCast(stmt.iterable);
                const created = c.alias_created.items.len;
                const global_created = c.alias_global_created.items.len;
                var iterable_init = try c.semaExpr(stmt.iterable, .{});
                const iter_ir = iterable_init.ir;
                const branch_iter = try cy.sema_alias.markLoopBranches(c, iterable_init.ir, created, global_created, iterable_n);
                mark_global: {
                    // The loop iterates what a global list or map holds (`for M['a'].span() |x|:`, N-49). The body can
                    // change the global by its name, so the global is marked while the loop runs. There is no place
                    // to mark when the iterable comes through a hidden local (`M.get_or_put(k, v)`). For a branch
                    // value, `markLoopBranches` has marked what the branches borrowed.
                    var root: ?*ir.Expr = null;
                    if (sema_borrow.globalBufferRoot(c, iterable_init.ir, &root)) {
                        const g = root orelse if (branch_iter and !sema_borrow.borrowsIntoUnmarkedBranch(c, iterable_init.ir))
                            break :mark_global
                        else
                            return sema_borrow.reportGlobalBufferBorrow(c, iterable_n);
                        const marked = (try cy.sema_alias.markLoopGlobalCall(c, iterable_init.ir, iterable_n)) orelse break :mark_global;
                        if (!marked) {
                            const copy = try c.ir.newExpr(.global, g.type, iterable_n, .{ .sym = g.cast(.global).sym });
                            _ = try cy.sema_alias.markLoop(c, copy, iterable_n);
                        }
                    }
                }
                if (!branch_iter) try cy.sema_alias.markLoopCalls(c, iter_ir, false);
                // A literal that the loop reads (`for HP{s: h.xs.span()}.s |x|:`, N-175), also beside a branch value.
                try cy.sema_alias.markLiteralBorrows(c, iter_ir, false);
                if (iterable_init.type.kind() == .borrow or iterable_init.type.kind() == .ex_borrow) {
                    // A borrowed iterable (`a &[]int`) is iterated in place, like `for a.* |x|:`. A borrow of the
                    // borrow would ask for `iterator(&&[]int)`.
                    iterable_init = try sema_expr.semaDeref(c, iterable_init, iterable_n);
                }
                var iterable_expr = iterable_init;
                if (iterable_init.type.isRefPointer()) {
                    // The hidden local releases the ref at the end of the loop, so an existing local must be retained.
                    iterable_expr = try sema_move.semaOwn(c, iterable_expr, iterable_n);
                } else {
                    if (iterable_expr.type.info.borrow_only and iterable_expr.resType == .value and
                        iterable_expr.data.value.parent_local != null)
                    {
                        // A borrow container that a call returns (`for xs[..] |p|:`) is kept in a hidden local. The
                        // local borrows from the owner that the container borrows from, so an element borrows from
                        // that owner and not from a temporary value.
                        const owned = try sema_move.semaOwn(c, iterable_expr, iterable_n);
                        const span_v = try sema_local.declareHiddenLocal(c, "_span", owned.type, owned, iterable_n);
                        try sema_borrow.bindBorrowLocal(c, span_v.id, iterable_expr);
                        iterable_expr = try sema_expr.semaLocal(c, span_v.id, iterable_n);
                    }
                    iterable_expr = try sema_borrow.semaBorrow(c, iterable_expr, node);
                }
                // A place reached through a global or a reference can be changed by another name in the loop.
                var loop_mark: ?sema.LocalId = null;
                var slice_marks: [2]sema.LocalId = .{ 0, 0 };
                // The mark under which no element of the iterated buffer is replaced while the loop runs.
                var buffer_mark: ?sema.LocalId = null;
                // The buffer of a slice whose path cannot be read again is marked through the hidden local below.
                var late_buffer = false;
                if (iterable_expr.ir.code == .address_of) {
                    loop_mark = try cy.sema_alias.markLoop(c, iterable_expr.ir.cast(.address_of).expr, iterable_n);
                    // A capture that borrows an element (`for xs |&x|`) points into the buffer that copies of the
                    // slice share. So does the element of a value capture (`for xs |x|`) while the body runs: writing
                    // an element through a copy of the slice is checked against the mark (N-56). The mark of a global
                    // or a reference (`markLoop`) covers the slice and not its buffer, which another global can share.
                    if (stmt.each != null) {
                        slice_marks[0] = @intCast(c.varStack.items.len);
                        // A value capture of an element that is not managed is a copy (N-229).
                        const by_value = stmt.each.?.type() != .borrow;
                        const place = iterable_expr.ir.cast(.address_of).expr;
                        buffer_mark = try cy.sema_alias.markLoopSlice(c, place, by_value, iterable_n);
                        slice_marks[1] = @intCast(c.varStack.items.len);
                        late_buffer = cy.sema_alias.loopSliceUnmarked(c, place);
                    }
                }
                const deep_iter = if (iterable_init.type.isRefPointer())
                    cy.sema_alias.deepIterable(c, iterable_init.ir)
                else
                    iterable_expr.ir.code == .address_of and cy.sema_alias.deepIterable(c, iterable_expr.ir);
                // The marks of the loop were declared since the calls of the iterable were analyzed, and the iterable is
                // evaluated after them. A fiber cancelled in such a call (an `@index_addr` of the program) ends the marks
                // before it destructs what they mark (N-247).
                try cy.sema_call.semaPlacePads(c, iterable_expr.ir);
                const iterable_v = try sema_local.declareHiddenLocal(c, "_iterable", iterable_expr.type, iterable_expr, iterable_n);
                if (!branch_iter) try cy.sema_alias.markLoopCalls(c, iter_ir, true);
                try cy.sema_alias.markLiteralBorrows(c, iter_ir, true);
                if (late_buffer) {
                    // The hidden local borrows the slice (`for rows[k - 1] |&r|`, `for firstl(&ys) |&it|`, N-324). Its
                    // marks join the range of the marks above, which holds only marks besides the hidden local.
                    const ref = try sema_expr.semaLocal(c, iterable_v.id, iterable_n);
                    const child_t = iterable_expr.type.getRefLikeChild().?;
                    const target = try c.ir.newExpr(.deref, child_t, iterable_n, .{ .expr = ref.ir });
                    const by_value = stmt.each.?.type() != .borrow;
                    buffer_mark = try cy.sema_alias.markLoopSlice(c, target, by_value, iterable_n);
                    slice_marks[1] = @intCast(c.varStack.items.len);
                }
                if (iterable_init.type.isRefPointer()) {
                    // The target of a reference (`for l |x|` of `l ^[]str`) can be changed by another name in the loop.
                    const ref = try sema_expr.semaLocal(c, iterable_v.id, iterable_n);
                    const target = try c.ir.newExpr(.deref, iterable_init.type.cast(.pointer).child_t, iterable_n, .{ .expr = ref.ir });
                    loop_mark = try cy.sema_alias.markLoop(c, target, iterable_n);
                }
                // The loop borrows the iterable until it ends.
                try sema_borrow.bindBorrowLocal(c, iterable_v.id, iterable_expr);
                // The iterator can keep a pointer into the value, so the value cannot be replaced in the loop.
                c.varStack.items[iterable_v.id].borrow_inline = false;
                const iterable = try sema_expr.semaLocal(c, iterable_v.id, node);

                const iterator_sym = try c.accessResolvedSymOrFail(iterable_init.type, "iterator", iterable_n);
                var func_sym = try sema_call.requireFuncSym(c, iterator_sym, iterable_n);
                const iterator_init = try c.semaCallFuncSymRec(func_sym, iterable_n, iterable, &.{}, false, iterable_n);
                const iterator_v = try sema_local.declareHiddenLocal(c, "iterator", iterator_init.type, iterator_init, iterable_n);
                const iterator = try sema_expr.semaLocal(c, iterator_v.id, node);
                const iterator_borrow = try sema_borrow.semaBorrow(c, iterator, node);

                if (stmt.count) |count| {
                    if (count.type() != .ident) {
                        return c.reportError("Expected a variable name for the index.", count);
                    }
                }
                const counter_init = try c.semaConst(0, c.sema.i64_t, node);
                const counterv = try sema_local.declareHiddenLocal(c, "_counter", c.sema.i64_t, counter_init, node);

                const ClosureData = struct {
                    stmt: *ast.ForIterStmt,
                    counterv: sema_local.LocalResult,
                    outer: usize,
                    /// The name of the capture when the loop of a `scope` function iterates a place behind a
                    /// reference that the caller does not check (`sema_alias.deepIterable`).
                    deep_capture: ?[]const u8 = null,
                    /// The name of the capture when it copies an element of a list (`Local.elem_copy`).
                    elem_capture: ?[]const u8 = null,
                    /// The mark of the buffer of the list whose elements `elem_capture` copies
                    /// (`ir.DeclareLocal.elem_mark`).
                    elem_mark: ?sema.LocalId = null,
                    /// The mark of the iterable, when the capture `borrow_capture` borrows an element of it. The capture
                    /// can also copy an element that is a borrow, without this mark.
                    loop_mark: ?sema.LocalId = null,
                    iterable: *ir.Expr,
                    borrow_capture: ?[]const u8 = null,
                    /// The marks of the elements of a managed slice that the capture borrows (`markLoopSlice`).
                    slice_marks: [2]sema.LocalId = .{ 0, 0 },
                };

                // Loop block.
                const outer = try sema_local.pushBlock(c, node);
                beginLoopBlock(c, wrap);
                {
                    // if iterator.next() -> i, each
                    const S = struct {
                        fn body(c_: *cy.Chunk, opt_id: u32, opt_local: sema.ExprResult, data_: *anyopaque) !void {
                            _ = opt_id;
                            _ = opt_local;
                            c_.block().move_branch = .plain;
                            const data: *ClosureData = @ptrCast(@alignCast(data_));
                            if (data.deep_capture) |name| {
                                var id = c_.varStack.items.len;
                                while (id > c_.block().varStart) {
                                    id -= 1;
                                    if (std.mem.eql(u8, c_.varStack.items[id].name(), name)) {
                                        cy.sema_alias.noteDeepCapture(c_, @intCast(id));
                                        break;
                                    }
                                }
                            }
                            if (data.elem_capture) |name| {
                                var id = c_.varStack.items.len;
                                while (id > c_.block().varStart) {
                                    id -= 1;
                                    if (std.mem.eql(u8, c_.varStack.items[id].name(), name)) {
                                        c_.varStack.items[id].elem_copy = true;
                                        if (data.elem_mark) |m| {
                                            const decl = c_.varStack.items[id].inner.local.declIrStart.cast(.declare_local);
                                            decl.elem_mark = c_.varStack.items[m].inner.local.id;
                                        }
                                        break;
                                    }
                                }
                            }
                            if (data.borrow_capture) |name| {
                                var id = c_.varStack.items.len;
                                while (id > c_.block().varStart) {
                                    id -= 1;
                                    if (std.mem.eql(u8, c_.varStack.items[id].name(), name)) {
                                        try cy.sema_alias.noteLoopCapture(c_, @intCast(id), data.iterable, data.loop_mark);
                                        try cy.sema_alias.noteSliceMarks(c_, @intCast(id), data.slice_marks[0], data.slice_marks[1]);
                                        break;
                                    }
                                }
                            }
                            var counter_: sema.ExprResult = undefined;
                            if (data.stmt.count) |count| {
                                counter_ = try sema_expr.semaLocal(c_, data.counterv.id, @ptrCast(data.stmt));

                                // _count = _counter
                                const count_name = count.cast(.ident).name.slice();
                                _ = try sema_local.declareLocalInit(c_, count_name, c_.sema.i64_t, counter_, @ptrCast(data.stmt));
                            }

                            const block_idx = try sema_local.pushBlock(c_, @ptrCast(data.stmt));
                            c_.block().move_branch = .plain;
                            c_.semaBlocks.items[data.outer].pre_continue_block = @intCast(block_idx);
                            {
                                try semaStmts(c_, data.stmt.stmts);
                            }
                            if (!c_.block().endReachable) {
                                // The moves of the body are not on the way to the next iteration.
                                restoreMoves(c_, c_.block().moves_start);
                            }
                            // A move of the capture or of the index is a move in their block, which ends with the
                            // iteration.
                            endPlainBlockMoves(c_, block_idx);
                            // The capture and the index end with the body. A `continue` that jumps to the end of
                            // this block destructs them too (`semaContinue`). When a path that moved one of them
                            // meets a path that did not, nothing is left to destruct.
                            if (c_.block().endReachable) {
                                try sema_local.semaDestructBlock2(c_, &c_.semaBlocks.items[block_idx - 1]);
                            }
                            const block = try sema_local.popBlock2(c_, false);
                            _ = try c_.ir.pushStmt(.block, @ptrCast(data.stmt), .{ .bodyHead = block.first });
                            for (c_.varStack.items[c_.block().varStart..]) |*local| {
                                local.type = .dead;
                            }

                            // Continue epilogue.

                            if (data.stmt.count) |count| {
                                // _counter += 1
                                _ = count;
                                const one = try c_.semaConst(1, c_.sema.i64_t, @ptrCast(data.stmt));
                                const right = try c_.ir.newExpr(.add, c_.sema.i64_t, @ptrCast(data.stmt), .{
                                    .left = counter_.ir,
                                    .right = one.ir,
                                });

                                const info = c_.varStack.items[data.counterv.id].inner.local;
                                _ = try c_.ir.pushStmt(.set_local, @ptrCast(data.stmt), .{
                                    .id = info.id,
                                    .right = right,
                                });
                            }

                            try semaContinueTo(c_, data.outer, @ptrCast(data.stmt));
                        }
                    }; 

                    // `for a |&r|` iterates by borrow: `next_borrow` returns `?&T` and no element is copied.
                    var each_n = stmt.each;
                    var next_name: []const u8 = "next";
                    if (stmt.each) |each| {
                        if (each.type() == .borrow) {
                            const child = each.cast(.borrow).child;
                            if (child.type() != .ident) {
                                return c.reportError("Expected a variable name after `&`.", child);
                            }
                            each_n = child;
                            next_name = "next_borrow";
                            const iterable_sym = iterable_init.type.sym();
                            if ((try c.getResolvedSym(@ptrCast(iterable_sym), next_name, iterable_n)) == null) {
                                const type_name = try c.sema.allocTypeName(iterable_init.type);
                                defer c.alloc.free(type_name);
                                return c.reportErrorFmt("`{}` cannot be iterated by borrow. It has no `next_borrow` method.", &.{v(type_name)}, each);
                            }
                        }
                    }
                    const next_sym = try c.accessResolvedSymOrFail(iterable_init.type, next_name, iterable_n);
                    func_sym = try sema_call.requireFuncSym(c, next_sym, iterable_n);
                    // Only the loop sees the iterator, so `next` can take it as `&&S` and replace a managed cursor
                    // in it (`fn (&List[]) next(cur &&?^Node[T])`).
                    var cursor = iterator_borrow;
                    // Any overload with a cursor parameter decides it (`next()` can be declared next to it).
                    var cand: ?*cy.Func = func_sym.first;
                    while (cand) |f| : (cand = f.next) {
                        const next_params = f.sig.params();
                        if (next_params.len != 2) continue;
                        if (next_params[1].get_type().kind() == .ex_borrow) {
                            cursor = try sema_borrow.sema_ex_borrow(c, iterator, node);
                        }
                        break;
                    }
                    const args = [2]sema_func.Argument{
                        sema_func.Argument.initReceiver(iterable_n, iterable),
                        sema_func.Argument.initPreResolved(iterable_n, cursor),
                    };
                    var next = try c.semaCallFuncSymRec2(func_sym, &args, iterable_n);
                    if (next.type.kind() == .result and next.type.cast(.result).child_t.kind() == .option) {
                        // `next` returns `!?T`: an error ends the loop in the `else |err|:` block.
                        const else_stmt = stmt.else_stmt orelse {
                            const type_name = try c.sema.allocTypeName(next.type);
                            defer c.alloc.free(type_name);
                            return c.reportErrorFmt("The iterator can fail: `{}` returns `{}`. Handle its error with an `else |err|:` block after the body of `for`.", &.{v(next_name), v(type_name)}, iterable_n);
                        };
                        next = try sema_expr.semaUnwrapResElse(c, next, iterable_n, else_stmt.errorVar, else_stmt.stmts, .break_loop, @ptrCast(else_stmt));
                    } else if (stmt.else_stmt) |else_stmt| {
                        const type_name = try c.sema.allocTypeName(next.type);
                        defer c.alloc.free(type_name);
                        return c.reportErrorFmt("An `else` block of `for` handles the error of an iterator that can fail, and `{}` returns `{}`. Remove the `else` block.", &.{v(next_name), v(type_name)}, @ptrCast(else_stmt));
                    }
                    if (each_n != null and stmt.each.?.type() != .borrow and next.type.kind() == .option) {
                        // `for a |r|` copies each element (`next` of `Array` does), so a `NoCopy` element is reported
                        // here. The capture of an `if` or `while` unwrap would take the payload, and the error would
                        // then come from `next`.
                        const elem_t = next.type.cast(.option).child_t;
                        if (elem_t.info.no_copy) {
                            const name = try c.sema.allocTypeName(elem_t);
                            defer c.alloc.free(name);
                            const each_name = c.nodeString(each_n.?);
                            return c.reportErrorFmt("`{}` cannot be copied into `{}` (`NoCopy`). Borrow each element instead: write `&{}` in the capture.", &.{v(name), v(each_name), v(each_name)}, each_n.?);
                        }
                    }

                    var closure_data = ClosureData{
                        .stmt = stmt,
                        .counterv = counterv,
                        .outer = outer,
                        // The iterable as written. By now `v[..]` is read out of a hidden local.
                        .iterable = iter_ir,
                        .deep_capture = if (each_n != null and each_n.?.type() == .ident and deep_iter) c.nodeString(each_n.?) else null,
                    };
                    // `next` of a vector or a span copies an element: the capture points where the element points.
                    const copies = std.mem.eql(u8, next_name, "next") and
                        (iterable_init.type.isInstanceOf(c.sema.vector_tmpl) or sema.isSpanLike(c, iterable_init.type));
                    const elem_of: ?sema.LocalId = if (copies) iterable_v.id else null;
                    if (each_n != null and each_n.?.type() == .ident and next.type.info.borrow_only) {
                        // A copied element (`for v |x|` of `v [1]&int`) holds what the vector holds, not a place in it.
                        if (!copies) closure_data.loop_mark = loop_mark;
                        closure_data.borrow_capture = c.nodeString(each_n.?);
                        closure_data.slice_marks = slice_marks;
                    }
                    // The capture of `|x|` is a copy of the element, so a write to one of its fields is a mistake.
                    // `|&&x|` changes the elements of a list or of a vector in place.
                    if (each_n != null and stmt.each.?.type() == .ident and std.mem.eql(u8, next_name, "next") and
                        (copies or iterable_init.type.isInstanceOf(c.sema.slice_tmpl) or iterable_init.type.isInstanceOf(c.sema.array_tmpl)))
                    {
                        closure_data.elem_capture = c.nodeString(each_n.?);
                        if (iterable_init.type.isInstanceOf(c.sema.slice_tmpl)) closure_data.elem_mark = buffer_mark;
                    }
                    _ = try semaIfUnwrapBlock2(c, next, node, each_n, elem_of, S.body, &closure_data, outer, true, @ptrCast(stmt));
                }
                restoreMoves(c, c.block().moves_start);
                const block = try sema_local.popBlock(c);
                _ = try c.ir.pushStmt(.loop_block, node, .{
                    .body_head = block.first,
                });
            }
            endPlainBlockMoves(c, hidden);
            const block = try sema_local.popBlock(c);
            _ = try c.ir.pushStmt(.block, @ptrCast(stmt), .{ .bodyHead = block.first });
            try popLoopWrap(c, wrap, node);
        },
        .for_range_stmt => {
            const stmt = node.cast(.for_range_stmt);

            const wrap = try pushLoopWrap(c, node);
            const var_start = c.varStack.items.len;

            if (stmt.ex_iterable) |iterable| try checkExIterable(c, iterable);
            const loop_slices = c.alias_loop_slices.items.len;
            defer c.alias_loop_slices.items.len = loop_slices;
            if (stmt.ex_iterable) |iterable| _ = try cy.sema_alias.markExLoopSlice(c, iterable);
            var range_start = try c.semaExprTarget(stmt.start, c.sema.i64_t);
            if (range_start.type.kind() != .int) {
                return c.reportError("Expected an integer type.", stmt.start);
            }
            // The start is evaluated before the end and the step (`sema_move.seqSettle`).
            const seq_start = c.seq_pending.items.len;
            errdefer sema_move.seqPop(c, seq_start);
            try sema_move.seqPushValue(c, &range_start, &.{stmt.end}, stmt.start);
            var range_end = try c.semaExprCstr(stmt.end, range_start.type);
            try sema_move.seqPushValue(c, &range_end, if (stmt.step) |step| &.{step} else &.{}, stmt.end);
            const range_step = if (stmt.step) |step| try semaRangeStep(c, step, range_start.type) else null;
            try sema_move.seqSettle(c, seq_start);
            sema_move.seqPop(c, seq_start);

            const loop_idx = try sema_local.pushBlock(c, node);
            beginLoopBlock(c, wrap);

            var eachLocal: ?u8 = null;
            if (stmt.each) |each| {
                if (each.type() == .ident) {
                    const varId = try sema_local.declareLocal(c, each, range_start.type, false);
                    eachLocal = c.varStack.items[varId].inner.local.id;
                } else {
                    return c.reportErrorFmt("Expected a variable name in `|x|`, found {}.", &.{v(each.type())}, each);
                }
            }

            const declHead = c.ir.getAndClearStmtBlock();

            try semaStmts(c, stmt.stmts);
            try checkLoopMoves(c, loop_idx, node);
            restoreMoves(c, c.block().moves_start);
            const stmtBlock = try sema_local.popBlock(c);

            _ = try c.ir.pushStmt(.forRangeStmt, node, .{
                .has_each_local = eachLocal != null,
                .eachLocal = eachLocal orelse undefined,
                .start = range_start.ir,
                .end = range_end.ir,
                .step = range_step,
                .bodyHead = stmtBlock.first,
                .increment = stmt.increment,
                .end_inclusive = stmt.end_inclusive,
                .declHead = declHead,
            });
            try sema_local.popLocals(c, var_start, @ptrCast(stmt));
            try popLoopWrap(c, wrap, node);
        },
        .whileInfStmt => {
            const stmt = node.cast(.whileInfStmt);
            const wrap = try pushLoopWrap(c, node);
            _ = try sema_local.pushBlock(c, node);
            beginLoopBlock(c, wrap);
            {
                try semaStmts(c, stmt.stmts);
                try semaContinue(c, node);
            }
            const loop_has_break = c.block().loop_has_break;
            restoreMoves(c, c.block().moves_start);
            const stmtBlock = try sema_local.popBlock2(c, false);
            if (!loop_has_break) {
                c.block().endReachable = false;
            }
            _ = try c.ir.pushStmt(.loop_block, node, .{
                .body_head = stmtBlock.first,
            });
            try popLoopWrap(c, wrap, node);
        },
        .whileCondStmt => {
            const stmt = node.cast(.whileCondStmt);

            const wrap = try pushLoopWrap(c, node);
            _ = try sema_local.pushBlock(c, node);
            beginLoopBlock(c, wrap);
            {
                const cond = try semaCondExpr(c, stmt.cond);
                try checkLoopCondMoves(c, c.semaBlocks.items.len - 1, stmt.cond);
                _ = try sema_local.pushBlock(c, node);
                c.block().move_branch = .plain;
                {
                    try semaStmts(c, stmt.stmts);
                    try semaContinue(c, node);
                }
                const block = try sema_local.popBlock2(c, false);
                _ = try c.ir.pushStmt(.if_block, node, .{
                    .cond_expr = cond.ir,
                    .body_head = block.first,
                });
            }
            restoreMoves(c, c.block().moves_start);
            const block = try sema_local.popBlock(c);
            _ = try c.ir.pushStmt(.loop_block, node, .{
                .body_head = block.first,
            });
            try popLoopWrap(c, wrap, node);
        },
        .while_unwrap_stmt => {
            const stmt = node.cast(.while_unwrap_stmt);

            const wrap = try pushLoopWrap(c, node);
            const outer = try sema_local.pushBlock(c, node);
            beginLoopBlock(c, wrap);
            {
                const S = struct {
                    fn body(c_: *cy.Chunk, opt_id: u32, opt_local: sema.ExprResult, data: *anyopaque) !void {
                        _ = opt_id;
                        _ = opt_local;
                        c_.block().move_branch = .plain;
                        const stmt_: *ast.WhileUnwrapStmt = @ptrCast(@alignCast(data));
                        // By now the option expression is checked and owned.
                        try checkLoopCondMoves(c_, c_.semaBlocks.items.len - 2, stmt_.opt);
                        try semaStmts(c_, stmt_.stmts);
                        try semaContinue(c_, @ptrCast(stmt_));
                    }
                }; 
                const opt = try c.sema_expr_cstr_template(stmt.opt, c.sema.option_tmpl);
                _ = try semaIfUnwrapBlock2(c, opt, stmt.opt, stmt.capture, null, S.body, stmt, outer, true, @ptrCast(stmt));
            }
            restoreMoves(c, c.block().moves_start);
            const stmtBlock = try sema_local.popBlock(c);
            _ = try c.ir.pushStmt(.loop_block, node, .{
                .body_head = stmtBlock.first,
            });
            try popLoopWrap(c, wrap, node);
        },
        .switch_stmt => {
            try sema_switch.semaSwitchStmt(c, node.cast(.switch_stmt));
        },
        .if_stmt => {
            try semaIfStmt(c, node.cast(.if_stmt));
        },
        .begin_stmt => {
            try sema_begin_stmt(c, node.cast(.begin_stmt));
        },
        .if_unwrap_stmt => {
            try semaIfUnwrapStmt(c, node.cast(.if_unwrap_stmt));
        },
        .tryStmt => {
            try sema_try_stmt(c, node.cast(.tryStmt));
        },
        .scope_stmt => {
            try sema_scope_stmt(c, node.cast(.scope_stmt));
        },
        .suspend_stmt => {
            // Gives control back to the `resume` call of the running fiber. The frames stay on the fiber's
            // stack, so nothing is copied or destructed here.
            try sema_call.checkScriptSite(c, null, node);
            const stmt = try c.ir.pushStmt(.suspend_, node, .{});
            try sema_call.semaCancelPad(c, @intFromPtr(stmt), node);
        },
        .yield_stmt => {
            const yield = node.cast(.yield_stmt);
            const proc_func = c.proc().func;
            if (proc_func == null or !proc_func.?.info.generator) {
                // Without this, the return type below is cast as a generator pointer and the VM crashes at runtime.
                return c.reportError("`yield` is only allowed in a `generator fn`.", node);
            }
            const gen_t = c.proc().getReturnType(c.sema).cast(.pointer).child_t;
            const funcptr_t = gen_t.sym().instance.?.params[0].asPtr(*cy.Type);
            const val_t = funcptr_t.cast(.func_ptr).sig.ret;
            const opt_t = try sema.getOptionType(c, val_t);
            try checkNoBorrowAcrossYield(c, node);
            if (yield.child) |child| {
                const var_start = c.varStack.items.len;
                var expr = try c.semaExprCstr(child, val_t);
                // The yielded value is handed to the consumer, which destructs it. A local stays alive in the
                // generator, so it is copied like a returned value.
                expr = try sema_move.semaOwn(c, expr, child);
                if (opt_t.cast(.option).zero_union) {
                    expr = try sema_expr.semaBitcast(c, expr, opt_t, child);
                } else {
                    const tag = try c.semaConst(1, c.sema.i64_t, child);
                    expr = try sema_init.semaInit2(c, opt_t, tag, expr, child);
                }
                _ = try c.ir.pushStmt(.set_ret, node, .{
                    .right = expr.ir,
                });
                // Emit deinit block.
                try c.ir.pushStmtBlock(c.alloc);
                {
                    const b = c.procBlock();
                    try sema_local.semaDestructBlock2(c, b);
                    if (c.ir.stmtBlockStack.items[c.ir.stmtBlockStack.items.len-1].first != null) {
                        _ = try c.ir.pushStmt(.yield, node, .{
                            .deinit_head = null,
                            .ret_opt_t = opt_t,
                            .end = true,
                        });
                    }
                }
                const block = c.ir.popStmtBlock();
                _ = try c.ir.pushStmt(.yield, node, .{
                    .deinit_head = block.first,
                    .ret_opt_t = opt_t,
                    .end = false,
                });
                // Temporaries of the yield expression are alive while the generator is suspended here (the
                // deinit block above destructs them when the generator is dropped). After the resume they end.
                try sema_local.popLocals2(c, var_start, true, node);
            } else {
                return c.reportErrorFmt("TODO", &.{}, node);
            }
        },
        .returnStmt => {
            const proc = c.proc();
            if (proc.func == null) {
                return c.reportErrorFmt("The main block cannot return.", &.{}, node);
            }
            try semaScopeExitJoin(c, null, node);
            if (noteInferRetExit(c, .ret)) return;
            _ = try semaReturn(c, node);
        },
        .returnExprStmt => {
            const child = node.cast(.returnExprStmt).child;
            const proc = c.proc();
            if (proc.func == null) {
                return c.reportErrorFmt("The main block cannot return.", &.{}, node);
            }
            // The fibers are done before the result is evaluated.
            try semaScopeExitJoin(c, null, node);
            if (proc.infer_ret_block and !proc.func.?.isResolved()) {
                try noteInferRetValue(c, child);
            }
            if (noteInferRetExit(c, .ret)) return;
            const retType = proc.getReturnType(c.sema);
            _ = try semaReturnExprStmt2(c, child, retType, proc.soft_ret_fits, node);
        },
        else => return c.reportErrorFmt("This statement is not supported: {}.", &.{v(node.type())}, node),
    }

    if (cy.Trace) {
        if (node.type() != .ct_stmt) {
            try check_locals(c, exp_var_start, node);
        }
    }
}

pub fn check_locals(c: *cy.Chunk, exp_var_start: usize, node: *ast.Node) !void {
    // The statement releases some of its temporaries after this (`sema_alias.keepTemps`).
    if (c.alias_kept_temps.items.len > 0) return;
    if (exp_var_start != c.varStack.items.len) {
        return c.reportErrorFmt("Expected var_start {}, found {}.", &.{v(exp_var_start), v(c.varStack.items.len)}, node);
    }
}

pub fn semaBreakTo(c: *cy.Chunk, block_idx: usize, node: *ast.Node) !void {
    const start = c.proc().block_start;
    try sema_assign.checkAssignMoveJump(c, block_idx, node);
    const b = &c.semaBlocks.items[block_idx];
    cy.sema_alias.markDeinitLater(c, b.varStart);
    try sema_local.semaDestructBlock2(c, b);
    _ = try c.ir.pushStmt(.break_, node, .{ .block_offset = @intCast(block_idx - start) });
    c.block().endReachable = false;
}

/// `k` of `for (a..b).step_by(k)`. A constant below 1 is a compile error. Any other value goes through
/// `@range_step`, which panics when it is below 1, once before the loop.
fn semaRangeStep(c: *cy.Chunk, node: *ast.Node, range_t: *cy.Type) !*ir.Expr {
    const step = try c.semaExprCstr(node, range_t);
    if (step.ir.code == .const64) {
        const k: i64 = @bitCast(step.ir.cast(.const64).val);
        if (k < 1) {
            return c.reportErrorFmt("Expected a step of 1 or more, found {}.", &.{v(k)}, node);
        }
        return step.ir;
    }
    const call = try cy.sema_call.semaCallFuncSym1(c, c.sema.range_step_sym, node, step, node);
    return call.ir;
}

/// Begins the block that wraps a loop statement. A `break` that leaves the loop after it moved outer locals jumps
/// to the end of this block, past the destructors that `popLoopWrap` puts after the loop for the other ways out.
fn pushLoopWrap(c: *cy.Chunk, node: *ast.Node) !usize {
    const idx = try sema_local.pushBlock(c, node);
    c.block().move_branch = .plain;
    c.block().break_moves_start = @intCast(c.break_moves.items.len);
    c.block().moved_breaks_start = @intCast(c.moved_breaks.items.len);
    return idx;
}

/// Marks the current block as the loop block of the wrap block `wrap`.
fn beginLoopBlock(c: *cy.Chunk, wrap: usize) void {
    c.block().loop = true;
    c.block().move_branch = .plain;
    c.block().loop_wrap = @intCast(wrap);
}

/// Ends the wrap block of a loop (the current block), after the loop statement. An outer local that a `break` moved
/// must be dead after the loop on every path. For the other ways out of the loop (its end, a `break` that moved
/// nothing) it is destructed here. A `break` that moved other locals destructs it before it jumps.
/// See `docs/decisions/project_last_use.md`.
fn popLoopWrap(c: *cy.Chunk, wrap: usize, node: *ast.Node) !void {
    const b = c.semaBlocks.items[wrap];
    const fall = b.endReachable;
    const all = try c.alloc.dupe(sema.LocalId, c.break_moves.items[b.break_moves_start..]);
    defer c.alloc.free(all);
    c.break_moves.items.len = b.break_moves_start;
    const breaks = try c.alloc.dupe(sema.MovedBreak, c.moved_breaks.items[b.moved_breaks_start..]);
    defer c.alloc.free(breaks);
    c.moved_breaks.items.len = b.moved_breaks_start;
    var moved_list: std.ArrayListUnmanaged(sema.LocalId) = .empty;
    defer moved_list.deinit(c.alloc);
    for (all) |id| {
        if (std.mem.indexOfScalar(sema.LocalId, moved_list.items, id) == null) try moved_list.append(c.alloc, id);
    }
    const moved = moved_list.items;
    // The youngest first.
    std.mem.sort(sema.LocalId, moved, {}, std.sort.desc(sema.LocalId));
    for (breaks) |br| {
        const own = all[br.start - b.break_moves_start..br.end - b.break_moves_start];
        if (own.len == moved.len) continue;
        // The `break` destructed the locals of the wrap block before the slot.
        try c.ir.pushStmtBlock(c.alloc);
        {
            errdefer _ = c.ir.popStmtBlock();
            try destructBranchEnd(c, moved, own, b.varStart, node);
        }
        br.slot.cast(.block).bodyHead = c.ir.popStmtBlock().first;
    }
    for (moved) |id| {
        if (fall) try sema_local.semaDestructLocal(c, &c.varStack.items[id], node);
        c.varStack.items[id].type = .dead;
    }
    endPlainBlockMoves(c, wrap);
    const block = try sema_local.popBlock(c);
    _ = try c.ir.pushStmt(.block, node, .{ .bodyHead = block.first });
    if (!fall and breaks.len == 0) {
        c.block().endReachable = false;
    }
    // A local of a block further out is a move of the enclosing branch or loop.
    for (moved) |id| {
        if (id < c.block().varStart) try c.branch_moves.append(c.alloc, id);
    }
}

/// Ends a block whose moves of outer locals count as moves of the block around it (`MoveBranch.plain`). A local of the
/// surrounding block is then moved as if a statement of that block had moved it, so its entry is removed.
fn endPlainBlockMoves(c: *cy.Chunk, idx: usize) void {
    const parent_start = c.semaBlocks.items[idx - 1].varStart;
    var i: usize = c.semaBlocks.items[idx].moves_start;
    while (i < c.branch_moves.items.len) {
        if (c.branch_moves.items[i] >= parent_start) {
            _ = c.branch_moves.orderedRemove(i);
        } else i += 1;
    }
}

/// Makes the outer locals that were moved since `start` alive again. The paths that moved them left with `return` or a
/// `break` and do not reach this point.
fn restoreMoves(c: *cy.Chunk, start: usize) void {
    for (c.branch_moves.items[start..]) |id| {
        c.varStack.items[id].type = .local;
    }
    c.branch_moves.items.len = start;
}

/// Reports a local that is declared outside the loop and was moved on the way to this point. The body of the loop
/// block `idx` goes on to the next iteration here, which would read the local again.
fn checkLoopMoves(c: *cy.Chunk, idx: usize, node: *ast.Node) !void {
    const b = c.semaBlocks.items[idx];
    if (b.loop_wrap == cy.NullId or !c.block().endReachable) return;
    const wrap_start = c.semaBlocks.items[b.loop_wrap].varStart;
    for (c.branch_moves.items[b.moves_start..]) |id| {
        if (id >= wrap_start) continue;
        const name = c.varStack.items[id].name();
        return c.reportErrorFmt("Cannot move `{}` here: it is declared outside the loop, and the next iteration reads it. A loop body can move it where it then leaves the loop with `break` or `return`, or gives it a value again. Borrow it with `&{}`.", &.{v(name), v(name)}, c.moved_sites.get(id) orelse node);
    }
}

/// Reports a move of an outer local in the condition of a `while` loop (or in the option of `while opt |v|`), which was
/// checked in the loop block `idx`. The condition runs before every iteration, and also when it ends the loop, so a
/// local that is declared outside the loop cannot move in it. If the move stayed in `Chunk.branch_moves`, it would
/// count as a move of a body that then leaves the loop.
fn checkLoopCondMoves(c: *cy.Chunk, idx: usize, node: *ast.Node) !void {
    const b = c.semaBlocks.items[idx];
    const wrap_start = c.semaBlocks.items[b.loop_wrap].varStart;
    for (c.branch_moves.items[b.moves_start..]) |id| {
        if (id >= wrap_start) continue;
        const name = c.varStack.items[id].name();
        return c.reportErrorFmt("Cannot move `{}` in the condition of a `while` loop: it is declared outside the loop, and the condition is evaluated before every iteration. Borrow it with `&{}`, or write `while:` and move it in the body where the body then leaves the loop with `break` or `return`.", &.{v(name), v(name)}, c.moved_sites.get(id) orelse node);
    }
}

/// Generates a `break` of the loop block `idx` after the body moved outer locals. It jumps to the end of the wrap block
/// of the loop. Returns false when nothing was moved. The moved locals are dead after the loop: `popLoopWrap` destructs
/// them on the other ways out. The slot before this `break` is for the locals that only another such `break` moved.
fn semaMovedBreak(c: *cy.Chunk, idx: usize, node: *ast.Node) !bool {
    const wrap = c.semaBlocks.items[idx].loop_wrap;
    if (wrap == cy.NullId or !c.block().endReachable) return false;
    const wb = &c.semaBlocks.items[wrap];
    var pending: std.ArrayListUnmanaged(sema.LocalId) = .empty;
    defer pending.deinit(c.alloc);
    for (c.branch_moves.items[c.semaBlocks.items[idx].moves_start..]) |id| {
        if (id >= wb.varStart) continue;
        if (std.mem.indexOfScalar(sema.LocalId, pending.items, id) == null) try pending.append(c.alloc, id);
    }
    if (pending.items.len == 0) return false;
    const start = c.proc().block_start;
    try sema_assign.checkAssignMoveJump(c, wrap, node);
    try sema_local.semaDestructBlock2(c, wb);
    const slot = try c.ir.pushStmt(.block, node, .{ .bodyHead = null });
    const moves_start = c.break_moves.items.len;
    try c.break_moves.appendSlice(c.alloc, pending.items);
    try c.moved_breaks.append(c.alloc, .{ .slot = slot, .start = @intCast(moves_start),
        .end = @intCast(c.break_moves.items.len) });
    _ = try c.ir.pushStmt(.break_, node, .{ .block_offset = @intCast(wrap - start) });
    c.block().endReachable = false;
    return true;
}

pub fn semaBreak(c: *cy.Chunk, node: *ast.Node) !void {
    const start = c.proc().block_start;
    const idx = c.loopBlock(start) orelse {
        return c.reportError("`break` and `continue` are only allowed in a loop.", node);
    };
    try sema_assign.checkAssignMoveJump(c, idx, node);
    if (try semaMovedBreak(c, idx, node)) return;
    const b = &c.semaBlocks.items[idx];
    b.loop_has_break = true;
    try sema_local.semaDestructBlock2(c, b);
    _ = try c.ir.pushStmt(.break_, node, .{ .block_offset = @intCast(idx - start) });
    c.block().endReachable = false;
}

fn semaContinueTo(c: *cy.Chunk, block_idx: usize, node: *ast.Node) !void {
    const start = c.proc().block_start;
    try sema_assign.checkAssignMoveJump(c, block_idx, node);
    try checkLoopMoves(c, block_idx, node);
    const b = &c.semaBlocks.items[block_idx];
    try sema_local.semaDestructBlock2(c, b);
    _ = try c.ir.pushStmt(.continue_, node, .{ .block_offset = @intCast(block_idx - start) });
    c.block().endReachable = false;
}

fn semaContinue(c: *cy.Chunk, node: *ast.Node) !void {
    const start = c.proc().block_start;
    const idx = c.loopBlock(start) orelse {
        return c.reportError("`break` and `continue` are only allowed in a loop.", node);
    };
    for (c.semaBlocks.items[idx..]) |b| {
        if (b.for_else) {
            return c.reportError("`continue` cannot go on with an iterator that failed. The `else` block of `for` ends the loop, so leave out `continue`.", node);
        }
    }
    try sema_assign.checkAssignMoveJump(c, idx, node);
    try checkLoopMoves(c, idx, node);
    const b = &c.semaBlocks.items[idx];
    if (b.pre_continue_block != cy.NullId) {
        // Also destructs the locals of the block around the body (the capture and the index of `for xs |i, x|`). They
        // are dead after the body, whichever path moved them.
        const pre_cont_block = &c.semaBlocks.items[b.pre_continue_block - 1];
        try sema_local.semaDestructBlock2(c, pre_cont_block);
        _ = try c.ir.pushStmt(.break_, node, .{ .block_offset = @intCast(b.pre_continue_block - start) });
    } else {
        try sema_local.semaDestructBlock2(c, b);
        _ = try c.ir.pushStmt(.continue_, node, .{ .block_offset = @intCast(idx - start) });
    }
    c.block().endReachable = false;
}

/// Reports an `!else` or `?else` block that reaches its end. The message says how the block can end here: `return` only
/// in a function, `break` and `continue` only in a loop. The main block cannot `return`, so its message gives the other
/// forms.
pub fn reportElseBlockEnd(c: *cy.Chunk, kind: enum { result, option }, node: *ast.Node) anyerror {
    const op: []const u8 = if (kind == .result) "!else" else "?else";
    const in_func = c.proc().func != null;
    const in_loop = c.loopBlock(c.proc().block_start) != null;
    const ends: []const u8 = if (in_func and in_loop)
        "`return`, `panic(...)`, `break` or `continue`"
    else if (in_func)
        "`return` or `panic(...)`"
    else if (in_loop)
        "`panic(...)`, `break` or `continue`"
    else
        "`panic(...)`";
    const other: []const u8 = if (in_func)
        ""
    else if (kind == .result)
        " To go on after the error at the top level, give a default value (`f() !else default`) or handle the error in a `try:` block with an `else:` block."
    else
        " To go on at the top level, give a default value (`x ?else default`) or unwrap it with `if x |v|:`.";
    return c.reportErrorFmt("An `{}` block must not reach its end. End it with {}.{}", &.{v(op), v(ends), v(other)}, node);
}

/// Assumes `expr` is owned or has unmanaged type.
pub fn semaReturnExpr(c: *cy.Chunk, expr: sema.ExprResult, node: *ast.Node) !void {
    return semaReturnExpr2(c, expr, null, node);
}

/// `value_start` is where the hidden locals of `expr` start when `expr` is the value of a `return` that the program
/// wrote. It is null for an error that leaves the function (`f()!`).
fn semaReturnExpr2(c: *cy.Chunk, expr: sema.ExprResult, value_start: ?usize, node: *ast.Node) !void {
    const b = c.procBlock();
    // A destructor of a local can suspend, and a cancel there must release the value too. So the value waits in a
    // hidden local that the pads of the destructors destruct, and goes to the return slot after them (N-65).
    if (c.proc().func != null and expr.type.isManaged() and !expr.type.info.borrow_only and destructsManaged(c, b)) {
        const held = try sema_local.declareHiddenLocal(c, "_ret", expr.type, expr, node);
        {
            const saved = c.cancel_pad_ret;
            const saved_proc = c.cancel_pad_ret_proc;
            c.cancel_pad_ret = held.id;
            c.cancel_pad_ret_proc = c.semaProcs.items.len;
            defer {
                c.cancel_pad_ret = saved;
                c.cancel_pad_ret_proc = saved_proc;
            }
            try sema_local.semaDestructBlock3(c, b, held.id);
        }
        const read = try sema_expr.semaLocal(c, held.id, node);
        c.varStack.items[held.id].type = .dead;
        _ = try c.ir.pushStmt(.set_ret, node, .{ .right = read.ir });
        _ = try c.ir.pushStmt(.ret, node, .{ .return_value = true });
        c.block().endReachable = false;
        return;
    }
    var late: std.ArrayListUnmanaged(sema.LocalId) = .empty;
    defer late.deinit(c.alloc);
    // A value that holds borrows too (`V{r: x, s: ...}` of a `scope` function, N-373). The marks of its borrows are
    // made after it, and the locals are destructed before them (`holdReturn`).
    if (value_start != null and c.proc().func != null and expr.type.isManaged() and destructsManaged(c, b)) {
        const held = try sema_local.declareHiddenLocal(c, "_ret", expr.type, expr, node);
        // The value itself is no local whose release can change the places (`holdReturn`).
        c.varStack.items[held.id].type = .dead;
        cy.sema_alias.holdReturn(c, expr.ir, b.varStart, value_start.?, &late) catch |err| {
            c.varStack.items[held.id].type = .local;
            return err;
        };
        c.varStack.items[held.id].type = .local;
        {
            const saved = c.cancel_pad_ret;
            const saved_proc = c.cancel_pad_ret_proc;
            c.cancel_pad_ret = held.id;
            c.cancel_pad_ret_proc = c.semaProcs.items.len;
            defer {
                c.cancel_pad_ret = saved;
                c.cancel_pad_ret_proc = saved_proc;
            }
            if (late.items.len > 0) {
                // A pad destructs `_ret` with the other locals that are alive.
                try cy.sema_alias.destructBeforeMarks(c, b.varStart, late.items, node, held.id);
            } else {
                try destructAllBut(c, b, held.id);
            }
        }
        const read = try sema_expr.semaLocal(c, held.id, node);
        c.varStack.items[held.id].type = .dead;
        _ = try c.ir.pushStmt(.set_ret, node, .{ .right = read.ir });
        _ = try c.ir.pushStmt(.ret, node, .{ .return_value = true });
        c.block().endReachable = false;
        return;
    }
    _ = try c.ir.pushStmt(.set_ret, node, .{
        .right = expr.ir,
    });

    if (value_start) |start| {
        if (c.proc().func != null and expr.type.info.borrow_only) {
            try cy.sema_alias.holdReturn(c, expr.ir, b.varStart, start, &late);
        }
    }
    if (late.items.len > 0) {
        try cy.sema_alias.destructBeforeMarks(c, b.varStart, late.items, node, null);
    } else {
        try sema_local.semaDestructBlock2(c, b);
    }

    if (c.proc().func == null) {
        try sema.sema_program_deinit(c);
    }

    _ = try c.ir.pushStmt(.ret, node, .{
        .return_value = true,
    });
    c.block().endReachable = false;
}

/// Destructs the locals of `b` from the youngest down, except `held`. A pad of a destructor above `held` destructs it with
/// the locals below, and one below it as the value of the `return` (`Chunk.cancel_pad_ret`).
fn destructAllBut(c: *cy.Chunk, b: *sema.Block, held: sema.LocalId) !void {
    const saved_end = c.cancel_pad_var_end;
    const saved_proc = c.cancel_pad_var_proc;
    defer {
        c.cancel_pad_var_end = saved_end;
        c.cancel_pad_var_proc = saved_proc;
    }
    var i: usize = c.varStack.items.len;
    while (i > b.varStart) {
        i -= 1;
        if (i == held) continue;
        c.cancel_pad_var_end = i;
        c.cancel_pad_var_proc = c.semaProcs.items.len;
        try sema_local.semaDestructLocal(c, &c.varStack.items[i], b.node);
    }
}

/// Whether the function block `b` has a local whose destructor can run code of the program (`semaReturnExpr2`).
fn destructsManaged(c: *cy.Chunk, b: *sema.Block) bool {
    for (c.varStack.items[b.varStart..]) |local| {
        if (local.type != .local or local.inner.local.lent) continue;
        if (local.decl_t.isManaged()) return true;
    }
    return false;
}

/// Ends a generator without a value: `next` returns `none` and the generator is done.
pub fn semaGeneratorEnd(c: *cy.Chunk, node: *ast.Node) !void {
    const proc = c.proc();
    const b = c.procBlock();
    try sema_local.semaDestructBlock2(c, b);

    const gen_t = proc.func.?.sig.ret.cast(.pointer).child_t;
    const funcptr_t = gen_t.instanceOf(c.sema.generator_tmpl).?.params[0].asPtr(*cy.Type);
    const val_t = funcptr_t.cast(.func_ptr).sig.ret;
    const opt_t = try sema.getOptionType(c, val_t);
    const none = try c.semaNone(opt_t, node);
    _ = try c.ir.pushStmt(.set_ret, node, .{
        .right = none.ir,
    });
    _ = try c.ir.pushStmt(.yield, node, .{
        .deinit_head = null,
        .ret_opt_t = opt_t,
        .end = true,
    });
    c.block().endReachable = false;
}

/// A `return` without a value. It returns from a function that returns `void` or `!void` (as a success), and it ends
/// a generator. Any other return type needs a value.
pub fn semaReturn(c: *cy.Chunk, node: *ast.Node) !void {
    const proc = c.proc();
    const b = c.procBlock();
    const var_start = c.varStack.items.len;

    if (proc.func != null and proc.func.?.info.generator) {
        return semaGeneratorEnd(c, node);
    }

    const ret_t = proc.getReturnType(c.sema);
    if (ret_t.id() == bt.Void) {
        try sema_local.semaDestructBlock2(c, b);

        if (c.proc().func == null) {
            try sema.sema_program_deinit(c);
        }

        _ = try c.ir.pushStmt(.ret, node, .{ .return_value = false });
    } else if (ret_t.kind() == .result and ret_t.cast(.result).child_t.id() == bt.Void) {
        const voidv = try c.semaVoid(node);
        const expr = try sema_init.semaInitChoice(c, ret_t, 1, 1, voidv, node);
        try semaReturnExpr(c, expr, node);
    } else if (proc.soft_ret_fits) |fits| {
        // The lambda is the argument of an overload. The missing value is a mismatch of the overload, like a value of
        // another type (`semaReturnExprStmt2`).
        fits.* = false;
    } else {
        const ret_name = try c.sema.allocTypeName(ret_t);
        defer c.alloc.free(ret_name);
        const hint: []const u8 = if (ret_t.kind() == .option) " Use `return none` for no value." else "";
        return c.reportErrorFmt("Expected a return value of type `{}`. A `return` without a value is for a function that returns `void` or `!void`.{}", &.{v(ret_name), v(hint)}, node);
    }
    try sema_local.popLocals2(c, var_start, false, node);
    c.block().endReachable = false;
}

pub fn semaReturnExprStmt(c: *cy.Chunk, child: *ast.Node, ret_opt: ?*cy.Type, node: *ast.Node) !*cy.Type {
    return semaReturnExprStmt2(c, child, ret_opt, null, node);
}

/// Checks a `return` with the value `child`. Returns the type of the value after it is fitted to `ret_opt`, or the
/// option type that `next` returns in a generator. With `opt_fits`, an expression whose type does not fit `ret_opt` is
/// not reported. Instead `opt_fits` is set to false, no return is generated, and the type of the expression is
/// returned. The caller then drops the function (`sema_local.dropLambdaProc`). `opt_fits` is never set to true, because
/// the `return`s of a block share it. An error inside the expression is reported as usual.
pub fn semaReturnExprStmt2(c: *cy.Chunk, child: *ast.Node, ret_opt: ?*cy.Type, opt_fits: ?*bool, node: *ast.Node) !*cy.Type {
    const proc = c.proc();
    if (proc.func != null and proc.func.?.info.generator) {
        const gen_t = c.proc().getReturnType(c.sema).cast(.pointer).child_t;
        const funcptr_t = gen_t.sym().instance.?.params[0].asPtr(*cy.Type);
        const val_t = funcptr_t.cast(.func_ptr).sig.ret;
        const opt_t = try sema.getOptionType(c, val_t);

        const var_start = c.varStack.items.len;
        var expr = try c.semaExprCstr(child, val_t);
        // Same as `yield`: the generator's locals are destructed below, so the result is a copy.
        expr = try sema_move.semaOwn(c, expr, child);
        if (opt_t.cast(.option).zero_union) {
            expr = try sema_expr.semaBitcast(c, expr, opt_t, child);
        } else {
            const tag = try c.semaConst(1, c.sema.i64_t, child);
            expr = try sema_init.semaInit2(c, opt_t, tag, expr, child);
        }
        _ = try c.ir.pushStmt(.set_ret, node, .{
            .right = expr.ir,
        });
        const b = c.procBlock();
        try sema_local.semaDestructBlock2(c, b);
        // `next` returns the value, and the generator stays open for one more `next`. That one returns `none` and ends
        // the generator, so a `for` loop or `collect()` stops there. The locals are already destructed, so the `yield`
        // has no deinit code.
        _ = try c.ir.pushStmt(.yield, node, .{
            .deinit_head = null,
            .ret_opt_t = opt_t,
            .end = false,
        });
        const none = try c.semaNone(opt_t, node);
        _ = try c.ir.pushStmt(.set_ret, node, .{
            .right = none.ir,
        });
        _ = try c.ir.pushStmt(.yield, node, .{
            .deinit_head = null,
            .ret_opt_t = opt_t,
            .end = true,
        });
        try sema_local.popLocals2(c, var_start, false, node);
        c.block().endReachable = false;
        return opt_t;
    }

    const var_start = c.varStack.items.len;
    // The borrow owners that the expression notes are checked against the `scope` parameter (`checkReturnOwners`).
    // A lambda body is checked inside the statement that has the lambda, which notes its own owners.
    const saved_pending_start = c.borrow_pending_start;
    c.borrow_pending_start = @intCast(c.borrow_pending.items.len);
    defer {
        c.borrow_pending.items.len = c.borrow_pending_start;
        c.borrow_pending_start = saved_pending_start;
    }

    var expr: sema.ExprResult = undefined;
    // For a plain name, fit the return type after the move check so that wrapping a local
    // (`T` -> `?T`, `!T`) moves it too. Other expressions keep the usual constraint since
    // `fit_target` also steers how their children are checked.
    const defer_fit = ret_opt != null and child.type() == .ident;
    if (ret_opt) |ret_t| {
        if (defer_fit) {
            expr = try c.semaExpr(child, .{
                .target_t = ret_t,
                .reqTypeCstr = false,
                .fit_target = false,
            });
        } else if (opt_fits) |fits| {
            // Holds the result of this expression only. An earlier `return` of the block can have set `fits` to false.
            var expr_fits = true;
            expr = try sema_expr.semaExprCstrSoft(c, child, ret_t, &expr_fits);
            if (!expr_fits) {
                fits.* = false;
                return dropReturnExpr(c, expr, var_start, node);
            }
        } else {
            expr = try c.semaExprCstr(child, ret_t);
        }
    } else {
        expr = try c.semaExpr(child, .{});
    }

    // Returning a local moves it instead of copying it. A type without `@copy` is copied bitwise,
    // so a copy would run the local's destructor here and the caller's on the same state.
    // The local is only marked dead while the return's destructors are generated. Code after a return
    // is unreachable, so other paths that still use the local are unaffected.
    const moved_local = implicitReturnMoveLocal(c, expr);
    if (moved_local != null) {
        expr.owned = true;
    }
    if (defer_fit) {
        if (opt_fits) |fits| {
            if (expr.type != ret_opt.?) {
                if (try sema_lit.semaFitTarget(c, expr, ret_opt.?, child)) |new| {
                    expr = new;
                } else if (expr.type.id() != bt.Never) {
                    fits.* = false;
                    return dropReturnExpr(c, expr, var_start, node);
                }
            }
        } else {
            expr = try fitReturnType(c, expr, ret_opt.?, child);
        }
    }
    try sema_borrow.checkReturnOwners(c, expr, c.borrow_pending_start, node);

    if (moved_local) |local_id| {
        c.varStack.items[local_id].type = .dead;
        defer c.varStack.items[local_id].type = .local;
        try semaReturnExpr2(c, expr, var_start, node);
    } else {
        expr = try sema_move.semaOwn(c, expr, child);
        try semaReturnExpr2(c, expr, var_start, node);
    }
    try sema_local.popLocals2(c, var_start, false, node);
    return expr.type;
}

/// Ends `semaReturnExprStmt2` for an expression that does not fit the return type. Nothing is returned:
/// the caller drops the function.
fn dropReturnExpr(c: *cy.Chunk, expr: sema.ExprResult, var_start: usize, node: *ast.Node) !*cy.Type {
    try sema_local.popLocals2(c, var_start, false, node);
    c.block().endReachable = false;
    return expr.type;
}

/// The tail of `semaExpr` with `reqTypeCstr` and `fit_target` set.
fn fitReturnType(c: *cy.Chunk, expr: sema.ExprResult, ret_t: *cy.Type, node: *ast.Node) !sema.ExprResult {
    if (expr.type == ret_t) {
        return expr;
    }
    if (try sema_lit.semaFitTarget(c, expr, ret_t, node)) |new| {
        return new;
    }
    if (expr.type.id() == bt.Never) {
        return expr;
    }
    return sema_lit.reportExpectedType(c, ret_t, expr.type, node);
}

fn implicitReturnMoveLocal(c: *cy.Chunk, expr: sema.ExprResult) ?sema.LocalId {
    if (expr.owned or expr.resType != .value_local) {
        return null;
    }
    const proc = c.proc();
    if (proc.func == null) {
        return null;
    }
    const local_id = expr.data.value_local;
    const local = &c.varStack.items[local_id];
    if (local.type != .local or local.has_inactive_struct_fields) {
        return null;
    }
    // A local declared outside this function (a captured or static var) is not owned by this frame.
    if (local_id < proc.varStart) {
        return null;
    }
    if (!local.decl_t.isManaged()) {
        return null;
    }
    // The caller owns a param that it lends (`sema_local.lendParams`).
    if (local.inner.local.isParam and local.inner.local.lent) {
        return null;
    }
    return local_id;
}

/// Extracted `cond_n` and `stmts` to be compatible with IfStmt/ElseIfBlock.
fn semaIfBlock(c: *cy.Chunk, cond_n: *ast.Node, stmts: []const *ast.Node, outer: usize,
    is_last: bool, end_reachable: *bool, node: *ast.Node) !void {
    return semaIfBlock2(c, cond_n, stmts, outer, is_last, end_reachable, null, null, node);
}

/// Checks the condition of an `if` or `while` statement. The hidden locals that the condition declares (`_temp` of
/// `hh.items()`, the `_mark` of a `scope` call that returns a borrow) end with it, like those of a statement, so the
/// body can change what they borrowed (`while hh.items().len() < 4: h2.xs = ...`). The value of the condition is kept
/// in a hidden local of its own.
fn semaCondExpr(c: *cy.Chunk, cond_n: *ast.Node) !sema.ExprResult {
    const var_start = c.varStack.items.len;
    const cond = try c.semaExprCstr(cond_n, c.sema.bool_t);
    if (c.varStack.items.len == var_start or cond.resType == .ct_value) return cond;
    var any = false;
    for (c.varStack.items[var_start..]) |local| {
        if (local.type == .local) any = true;
    }
    if (!any) return cond;
    const res = try sema_local.declareHiddenLocal(c, "_cond", c.sema.bool_t, cond, cond_n);
    var i = c.varStack.items.len - 1;
    while (i > var_start) {
        i -= 1;
        sema_borrow.unbindBorrowLocal(c, &c.varStack.items[i]);
        if (c.varStack.items[i].type != .local) continue;
        // The destructor can grow `varStack`: the local is read again by its index.
        try sema_local.semaDestructLocal(c, &c.varStack.items[i], cond_n);
        c.varStack.items[i].type = .dead;
    }
    return sema_expr.semaLocal(c, res.id, cond_n);
}

/// `semaIfBlock` with two results: `if_stmt` receives the `if_block` statement, and `cond_moves_end` the length of
/// `Chunk.branch_moves` after the condition.
fn semaIfBlock2(c: *cy.Chunk, cond_n: *ast.Node, stmts: []const *ast.Node, outer: usize,
    is_last: bool, end_reachable: *bool, if_stmt: ?**ir.Stmt, cond_moves_end: ?*usize, node: *ast.Node) !void {

    const cond = try semaCondExpr(c, cond_n);
    if (c.semaBlocks.items[outer].move_branch == .if_cond or c.semaBlocks.items[outer].move_branch == .else_cond) {
        c.semaBlocks.items[outer].move_branch = .if_outer;
    }
    if (cond_moves_end) |out| out.* = c.branch_moves.items.len;
    const body_idx = try sema_local.pushBlock(c, node);
    c.semaBlocks.items[body_idx].move_branch = .branch;
    {
        try semaStmts(c, stmts);
        // NOTE: Set end_reachable before break.
        end_reachable.* = c.block().endReachable;
        if (!is_last) {
            try semaBreakTo(c, outer, node);
        }
    }
    const block = try sema_local.popBlock2(c, end_reachable.*);
    const stmt = try c.ir.pushStmt(.if_block, node, .{
        .cond_expr = cond.ir,
        .body_head = block.first,
    });
    if (if_stmt) |out| out.* = stmt;
}

/// `else cond:`, or `else opt |x|:` that unwraps an option like `if opt |x|:`.
fn semaElseIfBlock(c: *cy.Chunk, block: *ast.ElseIfBlock, outer: usize, is_last: bool, end_reachable: *bool,
    if_stmt: **ir.Stmt, node: *ast.Node) !void {
    if (block.unwrap) |unwrap| {
        var cond_moves_end: usize = undefined;
        return semaIfUnwrapBlock(c, block.cond, unwrap, block.stmts, outer, is_last, end_reachable, if_stmt,
            &cond_moves_end, node);
    }
    return semaIfBlock2(c, block.cond, block.stmts, outer, is_last, end_reachable, if_stmt, null, node);
}

/// Checks that `xs` of `for xs |&&x|` is a list or a vector that the program can borrow in place. These are reported:
/// - a map or an iterator, whose `len` and index the loop would call.
/// - a list that a global holds, whose elements a call in the body could move (N-47).
fn checkExIterable(c: *cy.Chunk, iterable: *ast.Node) !void {
    const res = try c.semaExprSkipSym(iterable, .{});
    var t = res.type;
    if (t.getRefLikeChild()) |child| t = child;
    const list = t.kind() == .vector or t.isInstanceOf(c.sema.slice_tmpl) or t.isInstanceOf(c.sema.array_tmpl) or
        sema.isSpanLike(c, t);
    if (!list) {
        const name = try c.sema.allocTypeName(res.type);
        defer c.alloc.free(name);
        return c.reportErrorFmt("`|&&x|` changes the elements of a list or a vector in place, but `{}` is neither. Iterate it with `|x|` or `|&x|`.", &.{v(name)}, iterable);
    }
    var root = res.ir;
    while (root.code == .field) root = root.cast(.field).rec;
    if (root.code == .global) {
        const place = c.nodeString(iterable);
        return c.reportErrorFmt("`|&&x|` cannot change the elements of `{}` in place: a global holds it, and a call in the loop could move them. Write each element by its index: `for 0..{}.len() |i|: {}[i].n = 1`.", &.{v(place), v(place), v(place)}, iterable);
    }
}

/// For `unwrap_or`, `unwrap_or_block`.
fn semaIfUnwrapBlock2(c: *cy.Chunk, opt: sema.ExprResult, opt_n: *ast.Node, opt_unwrap: ?*ast.Node,
    elem_of: ?sema.LocalId, body: *const fn (*cy.Chunk, u32, sema.ExprResult, *anyopaque) anyerror!void,
    body_data: *anyopaque, outer: usize, is_last: bool, node: *ast.Node) !void {

    const opt_owner = opt.recParentLocal();
    const owned_opt = try sema_move.semaOwn(c, opt, opt_n);
    // _opt = <opt>
    // A borrow payload at a computed index (`if (?&It(&ys[k + 0][0])) |r|:`) marks the inner list too (N-222).
    if (opt_unwrap != null and opt.type.cast(.option).child_t.info.borrow_only) try cy.sema_alias.holdElemIndexes(c, owned_opt.ir, opt_n);
    const opt_v = try sema_local.declareHiddenLocal(c, "_opt", opt.type, owned_opt, opt_n);
    const get_opt = try sema_expr.semaLocal(c, opt_v.id, opt_n);

    // if !isNone(_opt)
    var cond = try c.semaIsNone(get_opt, opt_n);
    const irIdx = try c.ir.newExpr(.unary_op, c.sema.bool_t, opt_n, .{
        .childT = c.sema.bool_t, .op = .lnot, .expr = cond.ir,
    });
    cond.ir = irIdx;

    _ = try sema_local.pushBlock(c, @ptrCast(node));
    {
        if (opt_unwrap) |unwrap| {
            try semaCaptureUnwrap(c, opt, opt_v.id, opt_owner orelse opt_v.id, elem_of, get_opt, unwrap);
        }

        try body(c, opt_v.id, get_opt, body_data);
        if (!is_last) {
            try semaBreakTo(c, outer, @ptrCast(node));
        }
    }
    const end_reachable = c.block().endReachable;
    const block = try sema_local.popBlock2(c, end_reachable);
    _ = try c.ir.pushStmt(.if_block, node, .{
        .cond_expr = cond.ir,
        .body_head = block.first,
    });

    if (!is_last) {
        if (c.varStack.items[opt_v.id].type != .local) {
            // If opt_v was consumed in the `body`, restore for the next block.
            c.varStack.items[opt_v.id].type = .local;
        }
    }
}

/// Whether a capture takes the payload `t` out of the option, since a copy would only count one more reference: a `str`,
/// a `^T`, a `^Dyn[T]` or a function value.
fn movesToCapture(t: *cy.Type) bool {
    return t.id() == bt.Str or t.isRefPointer() or switch (t.kind()) {
        .ref_trait, .func => true,
        else => false,
    };
}

/// Declares the capture of an option unwrap in the branch that has the payload.
/// - `opt_id` is the hidden local that owns the option. A `NoCopy` payload moves out of it to the capture, and so does
///   one whose copy would only count a reference (`movesToCapture`). The option is then dead in the branch, since it
///   has nothing left to destruct.
/// - `opt_owner` is the local that the option was read from, or `opt_id` for a new value. A borrow payload points to
///   what `opt_owner` borrows, so the capture borrows from `opt_owner` until the branch ends.
/// - `elem_of` is the local through which a `for` loop reads the elements of a vector or a span
///   (`sema_borrow.bindCaptureCopy`).
fn semaCaptureUnwrap(c: *cy.Chunk, opt: sema.ExprResult, opt_id: sema.LocalId, opt_owner: sema.LocalId,
    elem_of: ?sema.LocalId, get_opt: sema.ExprResult, capture: *ast.Node) !void {
    const opt_t = opt.type;
    // _unwrap = _opt.?
    const unwrap_t = opt_t.cast(.option).child_t;
    // A borrow payload into a list or a map that a global holds (`if ?&str(&G.xs[0]) |v|:`) would live through the
    // block, where a call or an assignment can change the global and move what it points to (N-47). A payload that
    // is a copy (`if G.m.get(k) |v|:`) holds no borrow.
    if (elem_of == null and unwrap_t.info.borrow_only and sema_borrow.borrowsIntoGlobalBuffer(c, opt.ir)) {
        return sema_borrow.reportGlobalBufferBorrow(c, opt.ir.node);
    }
    var unwrap_name: []const u8 = undefined;
    if (capture.type() == .ident) {
        unwrap_name = capture.cast(.ident).name.slice();
    } else if (capture.type() == .seqDestructure) {
        unwrap_name = "_unwrap";
    } else {
        return c.reportErrorFmt("Unsupported unwrap declaration: {}", &.{v(capture.type())}, capture);
    }
    var unwrap_init = try sema_access.semaUnwrapOptionNoCheck(c, get_opt, capture);
    if ((unwrap_t.info.no_copy or movesToCapture(unwrap_t)) and capture.type() == .ident) {
        unwrap_init.owned = true;
        c.varStack.items[opt_id].type = .dead;
    } else {
        unwrap_init = try sema_expr.sema_copy(c, unwrap_init, capture);
    }
    switch (unwrap_init.resType) {
        .value_field => unwrap_init.data.value_field.parent_local = opt_owner,
        .value => unwrap_init.data.value.parent_local = opt_owner,
        else => {},
    }
    const unwrap_v = try sema_local.declareLocalInit(c, unwrap_name, unwrap_t, unwrap_init, capture);
    try sema_borrow.bindCaptureLocal(c, unwrap_v.id, unwrap_init);
    try sema_borrow.bindCaptureCopy(c, unwrap_v.id, opt, elem_of);
    if (elem_of == null and unwrap_t.info.borrow_only) {
        try cy.sema_alias.holdCapture(c, unwrap_v.id, opt.ir);
    }
    const unwrap_local = try sema_expr.semaLocal(c, unwrap_v.id, capture);

    if (capture.type() == .seqDestructure) {
        const decls = capture.cast(.seqDestructure).args;
        for (decls, 0..) |decl, i| {
            {
                return c.reportErrorFmt("TODO", &.{}, capture);
            }
            const name = decl.cast(.ident).name;
            var index = try c.semaConst(@intCast(i), c.sema.i64_t, capture);
            index.ir = try c.ir.newExpr(.box, c.sema.object_t, capture, .{
                .expr = index.ir,
            });
            index.type = c.sema.object_t;
            const dvar_init = try sema_access.semaIndexExpr2(c, unwrap_local, capture, index, capture, capture);
            _ = try sema_local.declareLocalInit(c, name, dvar_init.type, dvar_init, capture);
        }
    }
}

/// Extracted `opt_n` and `stmts` to be compatible with IfUnwrapStmt/ElseIfUnwrapBlock.
/// `cond_moves_end` receives the length of `Chunk.branch_moves` after the option expression.
fn semaIfUnwrapBlock(c: *cy.Chunk, opt_n: *ast.Node, opt_unwrap: ?*ast.Node,
    stmts: []const *ast.Node, outer: usize, is_last: bool, end_reachable: *bool, if_stmt: **ir.Stmt,
    cond_moves_end: *usize, node: *ast.Node) !void {

    const opt = try c.sema_expr_cstr_template(opt_n, c.sema.option_tmpl);
    const opt_owner = opt.recParentLocal();

    // _opt = <opt>
    const owned_opt = try sema_move.semaOwn(c, opt, opt_n);
    c.semaBlocks.items[outer].move_branch = .if_outer;
    cond_moves_end.* = c.branch_moves.items.len;
    // A borrow payload at a computed index (`if (?&It(&ys[k + 0][0])) |r|:`) marks the inner list too (N-222).
    if (opt_unwrap != null and opt.type.cast(.option).child_t.info.borrow_only) try cy.sema_alias.holdElemIndexes(c, owned_opt.ir, opt_n);
    const opt_v = try sema_local.declareHiddenLocal(c, "_opt", opt.type, owned_opt, opt_n);
    const get_opt = try sema_expr.semaLocal(c, opt_v.id, opt_n);

    // if !isNone(_opt)
    var cond = try c.semaIsNone(get_opt, opt_n);
    const irIdx = try c.ir.newExpr(.unary_op, c.sema.bool_t, opt_n, .{
        .childT = c.sema.bool_t, .op = .lnot, .expr = cond.ir,
    });
    cond.ir = irIdx;

    _ = try sema_local.pushBlock(c, @ptrCast(node));
    c.block().move_branch = .branch;
    {
        if (opt_unwrap) |unwrap| {
            try semaCaptureUnwrap(c, opt, opt_v.id, opt_owner orelse opt_v.id, null, get_opt, unwrap);
        }

        try semaStmts(c, stmts);
        // NOTE: Set end_reachable before break.
        end_reachable.* = c.block().endReachable;
        if (!is_last) {
            try semaBreakTo(c, outer, @ptrCast(node));
        }
    }
    const block = try sema_local.popBlock2(c, end_reachable.*);
    if_stmt.* = try c.ir.pushStmt(.if_block, node, .{
        .cond_expr = cond.ir,
        .body_head = block.first,
    });
    if (!is_last and c.varStack.items[opt_v.id].type != .local) {
        // The capture took the payload. The option is `none` in the branches that follow.
        c.varStack.items[opt_v.id].type = .local;
    }
}

/// The branches move outer locals like the ones of an `if` statement (`semaIfStmt`). The option expression always
/// runs, like the first condition.
fn semaIfUnwrapStmt(c: *cy.Chunk, stmt: *ast.IfUnwrapStmt) !void {
    var blocks_end_reachable = false;
    var has_else = false;
    const outer = try sema_local.pushBlock(c, @ptrCast(stmt));
    c.semaBlocks.items[outer].move_branch = .if_cond;
    const outer_start = c.semaBlocks.items[outer].varStart;
    var moves_start: usize = c.branch_moves.items.len;
    var branches: std.ArrayListUnmanaged(IfBranch) = .empty;
    defer branches.deinit(c.alloc);
    var kept: std.ArrayListUnmanaged(sema.LocalId) = .empty;
    defer kept.deinit(c.alloc);
    {
        var end_reachable: bool = undefined;
        var if_stmt: *ir.Stmt = undefined;
        const first_is_last = stmt.else_blocks.len == 0;
        try semaIfUnwrapBlock(c, stmt.opt, stmt.unwrap, stmt.stmts, outer, first_is_last, &end_reachable, &if_stmt,
            &moves_start, @ptrCast(stmt));
        try endIfBranch(c, &branches, &kept, &if_stmt.cast(.if_block).body_head, end_reachable, moves_start, outer_start,
            branchVarEnd(c, outer_start, first_is_last));
        if (!blocks_end_reachable and end_reachable) {
            blocks_end_reachable = true;
        }

        for (stmt.else_blocks, 0..) |node, i| {
            switch (node.type()) {
                .elseif_block => {
                    const else_ = node.cast(.elseif_block);
                    const start = c.branch_moves.items.len;
                    const is_last = i + 1 == stmt.else_blocks.len;
                    c.semaBlocks.items[outer].move_branch = .else_cond;
                    try semaElseIfBlock(c, else_, outer, is_last, &end_reachable, &if_stmt, node);
                    try endIfBranch(c, &branches, &kept, &if_stmt.cast(.if_block).body_head, end_reachable, start,
                        outer_start, branchVarEnd(c, outer_start, is_last));
                    if (!blocks_end_reachable and end_reachable) {
                        blocks_end_reachable = true;
                    }
                },
                .else_block => {
                    has_else = true;
                    const else_ = node.cast(.else_block);
                    const start = c.branch_moves.items.len;
                    c.semaBlocks.items[outer].move_branch = .branch;
                    c.semaBlocks.items[outer].moves_start = @intCast(start);
                    try semaStmts(c, else_.stmts);
                    c.semaBlocks.items[outer].move_branch = .if_outer;
                    try endIfBranch(c, &branches, &kept, null, c.block().endReachable, start, outer_start,
                        c.varStack.items.len);
                    if (!blocks_end_reachable and c.block().endReachable) {
                        blocks_end_reachable = true;
                    }
                },
                else => {
                    return c.reportError("TODO", node);
                },
            }
        }
    }
    if (kept.items.len > 0) {
        try joinBranchMoves(c, @ptrCast(stmt), outer, branches.items, kept.items, has_else);
    }
    // A local of a block further out is a move of the enclosing branch.
    c.branch_moves.items.len = moves_start;
    const parent_start = c.semaBlocks.items[outer - 1].varStart;
    for (kept.items) |id| {
        if (id < parent_start) try c.branch_moves.append(c.alloc, id);
    }
    const block = try sema_local.popBlock(c);
    _ = try c.ir.pushStmt(.block, @ptrCast(stmt), .{ .bodyHead = block.first });
    if (!blocks_end_reachable and has_else) {
        c.block().endReachable = false;
    }
}

/// Notes an early exit of a lambda whose return type is not known yet, and returns true. Returns false for any other
/// function. A lambda whose return type is inferred from its body (`fn(x str) => expr`, or `|x| expr` for a function
/// type that infers its result, `fn(T) -> %U`) has no signature while the body is checked the first time. An early exit
/// needs the return type, so nothing is generated for it. The code of this check is dropped, and the body is checked
/// again with the return type that this check gives (`sema_expr.semaLambdaInferRetBody`).
fn noteInferRetExit(c: *cy.Chunk, kind: enum { bang, ret }) bool {
    const proc = c.proc();
    const func = proc.func orelse return false;
    if (func.isResolved()) return false;
    switch (kind) {
        .bang => proc.infer_ret_bang = true,
        .ret => proc.infer_ret_return = true,
    }
    c.block().endReachable = false;
    return true;
}

/// Notes the type of a `return` value in the first check of a lambda with a block that infers its return type
/// (`sema_expr.semaLambdaMultiInferRet`). The value is checked without a target:
/// - The first type is the result type. A `!T` after a `T` makes it `!T`, and an error (`return error.Failed`) makes it
///   `!U`.
/// - The other values are checked against the result type by the second check.
/// - A value that has no type without a target (`none`, `{...}`, `.name`) is only noted, and so is a `never` value
///   (`return panic(...)`).
fn noteInferRetValue(c: *cy.Chunk, child: *ast.Node) !void {
    const proc = c.proc();
    var value = child;
    while (value.type() == .group) value = value.cast(.group).child;
    switch (value.type()) {
        .noneLit => {
            proc.infer_ret_none = true;
            return;
        },
        .init_lit, .dot_lit => {
            proc.infer_ret_untyped = true;
            return;
        },
        else => {},
    }
    const res = try c.semaExpr(child, .{});
    // `semaExpr` can add procs. Get it again.
    const cur = c.proc();
    const ret_t = res.type;
    if (ret_t.id() == bt.Never) return;
    if (cy.types.isErrorValueType(ret_t)) {
        cur.infer_ret_bang = true;
        return;
    }
    if (cur.infer_ret_t) |prev| {
        if (prev.kind() != .result and ret_t.kind() == .result and ret_t.cast(.result).child_t == prev) {
            cur.infer_ret_t = ret_t;
        }
    } else {
        cur.infer_ret_t = ret_t;
    }
}

/// Notes a `!` that leaves a lambda whose inferred return type `U` is not a `!T` (`Proc.infer_ret_open`), and returns
/// true. The first check did not see this `!`, because it is in the value of a `return`. As with `noteInferRetExit`,
/// the body is checked again, here with `!U`.
fn noteInferRetBang(c: *cy.Chunk) bool {
    const proc = c.proc();
    if (!proc.infer_ret_open) return false;
    proc.infer_ret_bang = true;
    c.block().endReachable = false;
    return true;
}

/// Generates what a failing `!` does with its error. The error goes to the `else` block of the enclosing `try`.
/// Without a `try`, the function returns it, or the main block panics.
pub fn semaPropagateError(c: *cy.Chunk, err: sema.ExprResult, node: *ast.Node) !void {
    const proc = c.proc();
    if (proc.try_ctx) |*try_ctx| {
        // Inside a `try` block: hand the error to the `else` block instead of leaving the proc.
        if (try_ctx.check_ret) |ret_t| try cy.sema_err.checkPropagate(c, err.type, ret_t, node);
        try_ctx.err_t = try cy.sema_err.joinErrTypes(c, try_ctx.err_t, err.type, node);
        const err_local = &c.varStack.items[try_ctx.err_local];
        const open_err = try cy.sema_err.toOpenError(c, err, node);
        _ = try c.ir.pushStmt(.set_local, node, .{
            .id = @intCast(err_local.inner.local.id),
            .right = open_err.ir,
        });
        // A failing `!` notes the outer locals that the body moved on the way.
        try semaTryExit(c, try_ctx.body_block, node);
    } else if (proc.func != null) {
        if (noteInferRetExit(c, .bang)) return;
        const ret_t = proc.getReturnType(c.sema);
        if (cy.types.isErrorValueType(ret_t)) {
            // `-> error`, or `-> E` of a set that must have the names of `err`.
            const ret = (try cy.sema_err.fitTarget(c, err, ret_t, node)) orelse err;
            try semaReturnExpr(c, ret, node);
        } else if (ret_t.kind() == .result) {
            // `f()!` in a function that returns `E!T`: the errors of `f` must be in `E`.
            try cy.sema_err.checkPropagate(c, err.type, ret_t, node);
            // Always the error case: the error of `f()!` never becomes a payload.
            const err_case = try cy.sema_err.toErrType(c, err, ret_t.cast(.result).err_t, node);
            const ret = try sema_init.semaInitChoice(c, ret_t, 0, 0, err_case, node);
            try semaReturnExpr(c, ret, node);
        } else {
            if (noteInferRetBang(c)) return;
            if (proc.soft_ret_fits) |fits| {
                // The lambda is the argument of an overload whose function parameter does not return a `!T`. This is a
                // mismatch of the overload, like a `return` with another type. Nothing is generated.
                fits.* = false;
                c.block().endReachable = false;
                return;
            }
            const ret_name = try c.sema.allocTypeName(ret_t);
            defer c.alloc.free(ret_name);
            const func = proc.func.?;
            if (func.type == .userLambda) {
                return c.reportErrorFmt("Expected a `!T` or `error` return type for `!`. The lambda returns `{}`, so `!` cannot pass the error on. Declare it `-> !{}`, or handle the error here with `!else` or `try`.", &.{
                    v(ret_name), v(ret_name),
                }, node);
            }
            return c.reportErrorFmt("Expected a `!T` or `error` return type for `!`. The function `{}` returns `{}`, so `!` cannot pass the error on. Declare it `-> !{}`, or handle the error here with `!else` or `try`.", &.{
                v(func.name()), v(ret_name), v(ret_name),
            }, node);
        }
    } else {
        // Panic.
        const arg = Argument.initPreResolved(node, try cy.sema_err.toOpenError(c, err, node));
        const call = try c.semaCallFunc2(c.sema.panic_unwrap_error_fn, &.{arg}, &.{}, node);
        _ = try sema_local.declareHiddenLocal(c, "_res", c.sema.void_t, call, node);
    }
}

/// `scope |s|:` with a body. `s` is a `Scope` that lives for the body. The fibers that the body starts are
/// done when the statement is:
///
///     outer:
///         s := Scope.new()
///         mid:
///             _try_err
///             body:
///                 <body>            -- a failing `!` sets `_try_err` and breaks out of `body`
///                 break mid
///             s.abort()             -- the body failed: the fibers are cancelled
///             <the error goes on like at a `!`>
///         s.join()!                 -- the body reached its end: wait for the fibers
///
/// A `return`, `break` or `continue` that leaves the body destructs `s`, which joins the fibers first.
///
/// The error of `s.join()!` has the union of the error sets of the fibers and threads that the body starts with
/// `s.start` and `s.spawn`, and `error.TimedOut` when the body calls `s.timeout` (`OpenScopeBlock.fiber_err_t`). So the
/// block works in a function that returns `E!T`. The calls `s.active()` and `s.cancel_after(d)` add no error. When the
/// body names `s` in another way, other code can start a fiber with any error, so the error is an open `error`. The
/// error of the body at `mid` has the sets of its failing `!` and of the joins at its early exits.
fn sema_scope_stmt(c: *cy.Chunk, stmt: *ast.ScopeStmt) !void {
    const node: *ast.Node = @ptrCast(stmt);
    if (stmt.name.type() != .ident) {
        return c.reportError("Expected a name for the scope.", stmt.name);
    }
    {
        // An error of the body or of a fiber leaves the block like a failing `!`. A function that cannot return it is
        // reported here instead of at the `!` that the block is lowered to.
        const proc = c.proc();
        if (proc.try_ctx == null) {
            if (proc.func != null) {
                if (!proc.func.?.isResolved()) {
                    // Without a signature yet (`noteInferRetExit`), the block is what makes the lambda return `!T`.
                    proc.infer_ret_bang = true;
                } else {
                    const ret_t = proc.getReturnType(c.sema);
                    if (!cy.types.isErrorValueType(ret_t) and ret_t.kind() != .result) {
                        if (proc.infer_ret_open) {
                            proc.infer_ret_bang = true;
                        } else return c.reportError("A `scope` block needs a function that returns `!T` or `error`, or an enclosing `try` block. An error of its fibers leaves the block like a failing `!`.", node);
                    }
                }
            }
        }
    }
    const scope_t = c.sema.scope_new_fn.sig.ret;
    const borrow_t = try sema.get_ex_borrow_type(c, scope_t);

    var body_end_reachable = false;
    // The error type of the fibers (`scopeFiberErrType`), and whether an early exit joined them.
    var fiber_err_t: ?*cy.Type = null;
    var exit_joined = false;
    // The outer locals that the body moved on the way to its end. They are dead after the statement.
    var end_moves: std.ArrayListUnmanaged(sema.LocalId) = .empty;
    defer end_moves.deinit(c.alloc);
    const scope_idx = try sema_local.pushBlock(c, node);
    c.block().move_branch = .plain;
    const outer_start = c.block().varStart;
    {
        const new_call = try c.semaCallFunc2(c.sema.scope_new_fn, &.{}, &.{}, node);
        const scope_local = try sema_local.declareLocalInit(c, stmt.name.cast(.ident).name.slice(), scope_t, new_call, stmt.name);
        c.varStack.items[scope_local.id].scope_block = true;
        // The fibers are done when this block is left, on every path: the `Scope` is destructed here.
        const borrows_start = c.scope_borrows.items.len;
        defer endScopeBorrows(c, borrows_start);

        const mid = try sema_local.pushBlock(c, node);
        c.block().move_branch = .plain;
        // The locals that the body moved before some failing `!`. They are dead where the body failed.
        var fail_moves: std.ArrayListUnmanaged(sema.LocalId) = .empty;
        defer fail_moves.deinit(c.alloc);
        {
            const err_local = try sema_local.declareHiddenLocal(c, "_try_err", c.sema.error_t, null, node);
            c.varStack.items[err_local.id].type = .dead;

            const proc = c.proc();
            const body_block = try sema_local.pushBlock(c, node);
            c.block().move_branch = .plain;
            const body_start = c.block().varStart;
            const exits_start = c.try_exits.items.len;
            const exit_moves_start = c.try_moves.items.len;
            const prev_ctx = proc.try_ctx;
            const check_ret: ?*cy.Type = if (prev_ctx) |ctx| ctx.check_ret else b: {
                if (proc.func == null or !proc.func.?.isResolved()) break :b null;
                const ret_t = proc.getReturnType(c.sema);
                break :b if (cy.sema_err.procErrType(ret_t) != null) ret_t else null;
            };
            proc.try_ctx = .{ .body_block = @intCast(body_block), .err_local = err_local.id, .check_ret = check_ret };
            {
                try c.scope_blocks.append(c.alloc, .{
                    .local = scope_local.id,
                    .body_block = body_block,
                    .proc_depth = c.semaProcs.items.len,
                    .check_ret = check_ret,
                });
                defer c.scope_blocks.items.len -= 1;
                try semaStmts(c, stmt.stmts);
                const open = c.scope_blocks.items[c.scope_blocks.items.len - 1];
                fiber_err_t = scopeFiberErrType(c, open);
                exit_joined = open.exit_joined;
                if (open.check_ret != null and (open.captured or open.uses > open.known_uses)) {
                    const ret_name = try c.sema.allocTypeName(open.check_ret.?);
                    defer c.alloc.free(ret_name);
                    const name = stmt.name.cast(.ident).name.slice();
                    return c.reportErrorFmt("The fibers of the `scope` block can return any `error`: the block uses `{}` other than in `{}.start(...)`, `{}.spawn(...)`, `{}.active()`, `{}.timeout(...)` and `{}.cancel_after(...)`, so other code can start a fiber with it, and the function returns `{}`. Use `{}` only in these calls, or give the function an open `!T` return type.", &.{
                        v(name), v(name), v(name), v(name), v(name), v(name), v(ret_name), v(name),
                    }, node);
                }
                body_end_reachable = c.block().endReachable;
                const moves_start = c.block().moves_start;
                if (body_end_reachable) {
                    try appendOuterMoves(c, &end_moves, moves_start, outer_start);
                    try semaBreakTo(c, mid, node);
                }
                restoreMoves(c, moves_start);
            }
            var body_err_t = c.proc().try_ctx.?.err_t;
            c.proc().try_ctx = prev_ctx;
            if (exit_joined) {
                // The joins at the early exits left their error type out (`semaScopeExitJoin`).
                if (fiber_err_t) |err_t| body_err_t = try cy.sema_err.joinErrTypes(c, body_err_t, err_t, node);
            }
            const exits = try c.alloc.dupe(sema.MovedBreak, c.try_exits.items[exits_start..]);
            defer c.alloc.free(exits);
            c.try_exits.items.len = exits_start;
            const exit_moves = try c.alloc.dupe(sema.LocalId, c.try_moves.items[exit_moves_start..]);
            defer c.alloc.free(exit_moves);
            c.try_moves.items.len = exit_moves_start;
            for (exit_moves) |id| {
                if (std.mem.indexOfScalar(sema.LocalId, fail_moves.items, id) == null) try fail_moves.append(c.alloc, id);
            }
            std.mem.sort(sema.LocalId, fail_moves.items, {}, std.sort.desc(sema.LocalId));
            const body = try sema_local.popBlock2(c, false);
            _ = try c.ir.pushStmt(.block, node, .{ .bodyHead = body.first });

            // Each failing `!` destructs the locals of `fail_moves` that it did not move itself, in the slot before its
            // `break`.
            for (exits) |ex| {
                const own = exit_moves[ex.start - exit_moves_start..ex.end - exit_moves_start];
                if (own.len == fail_moves.items.len) continue;
                try c.ir.pushStmtBlock(c.alloc);
                {
                    errdefer _ = c.ir.popStmtBlock();
                    try destructBranchEnd(c, fail_moves.items, own, body_start, node);
                }
                ex.slot.cast(.block).bodyHead = c.ir.popStmtBlock().first;
            }

            // The body failed. For the surrounding statements (an enclosing `try`) the moves happened on the way of the
            // error. For a `return` of the error the locals are dead.
            const fail_moves_start = c.branch_moves.items.len;
            try c.branch_moves.appendSlice(c.alloc, fail_moves.items);
            for (fail_moves.items) |id| {
                c.varStack.items[id].type = .dead;
            }
            defer {
                for (fail_moves.items) |id| {
                    c.varStack.items[id].type = .local;
                }
                c.branch_moves.items.len = fail_moves_start;
            }
            const scope_v = try sema_expr.semaLocal(c, scope_local.id, node);
            const scope_addr = try sema_expr.semaAddressOf(c, scope_v, borrow_t, node);
            const abort_call = try c.semaCallFunc2(c.sema.scope_abort_fn, &.{Argument.initPreResolved(node, scope_addr)}, &.{}, node);
            _ = try sema_local.declareHiddenLocal(c, "_res", c.sema.void_t, abort_call, node);
            c.varStack.items[err_local.id].type = .local;
            const err = try sema_expr.semaLocal(c, err_local.id, node);
            c.varStack.items[err_local.id].type = .dead;
            try semaScopeError(c, err, body_err_t, node);
        }
        const mid_block = try sema_local.popBlock2(c, false);
        _ = try c.ir.pushStmt(.block, node, .{ .bodyHead = mid_block.first });
        c.block().endReachable = body_end_reachable;
        // Only the end of the body comes here.
        for (end_moves.items) |id| {
            c.varStack.items[id].type = .dead;
        }
        try c.branch_moves.appendSlice(c.alloc, end_moves.items);

        if (body_end_reachable) {
            // `s.join()!`
            try semaScopeJoinCheck(c, scope_local.id, fiber_err_t, false, node);
        }
    }
    endPlainBlockMoves(c, scope_idx);
    const block = try sema_local.popBlock(c);
    _ = try c.ir.pushStmt(.block, node, .{ .bodyHead = block.first });
    if (!body_end_reachable) {
        c.block().endReachable = false;
    }
}

pub const OpenScopeBlock = struct {
    local: sema.LocalId,
    /// Index of the body's block in `semaBlocks`.
    body_block: usize,
    proc_depth: usize,
    /// The union of the error sets of the fibers and threads that `s.start` and `s.spawn` started so far, with
    /// `error.TimedOut` after `s.timeout`. Null while none can fail, `error` when one returns an open `!T`.
    fiber_err_t: ?*cy.Type = null,
    /// The uses of the name `s`, and how many of them are a call of `s.start`, `s.spawn`, `s.active`, `s.cancel_after`
    /// or `s.timeout`. Any other use can hand the scope to code that starts a fiber with any error.
    uses: u32 = 0,
    known_uses: u32 = 0,
    /// A lambda names `s`.
    captured: bool = false,
    /// An early exit joined the fibers and handed the error to the block's own `mid` (`semaScopeExitJoin`).
    exit_joined: bool = false,
    /// The `E!T` return type through which the error of the block leaves (`TryCtx.check_ret`). `s.start`,
    /// `s.spawn` and `s.timeout` check the error that they add against it.
    check_ret: ?*cy.Type = null,
};

fn findScopeBlock(c: *cy.Chunk, local: sema.LocalId) ?*OpenScopeBlock {
    var i = c.scope_blocks.items.len;
    while (i > 0) {
        i -= 1;
        if (c.scope_blocks.items[i].local == local) return &c.scope_blocks.items[i];
    }
    return null;
}

/// Counts a lookup of the name of a `scope |s|:` block (`sema_local.lookupIdent`). `captured` is true when a lambda
/// names it.
pub fn countScopeNameUse(c: *cy.Chunk, local: sema.LocalId, captured: bool) void {
    const open = findScopeBlock(c, local) orelse return;
    open.uses += 1;
    if (captured) open.captured = true;
}

/// Counts `s.active()` or `s.cancel_after(d)` on the name of a `scope |s|:` block as a use that starts no fiber.
pub fn noteScopeNameUse(c: *cy.Chunk, rec: *ast.Node, rec_res: sema.ExprResult) void {
    _ = scopeBlockOf(c, rec, rec_res);
}

fn scopeBlockOf(c: *cy.Chunk, rec: *ast.Node, rec_res: sema.ExprResult) ?*OpenScopeBlock {
    if (rec.type() != .ident or rec_res.resType != .value_local) return null;
    const id = rec_res.data.value_local;
    if (!c.varStack.items[id].scope_block) return null;
    const open = findScopeBlock(c, id) orelse return null;
    open.known_uses += 1;
    return open;
}

/// Adds `error.TimedOut` to the errors of a `scope |s|:` block for `s.timeout(d)`.
pub fn noteScopeTimeout(c: *cy.Chunk, rec: *ast.Node, rec_res: sema.ExprResult, node: *ast.Node) !void {
    const open = scopeBlockOf(c, rec, rec_res) orelse return;
    const err_t = c.sema.timeout_error_t;
    if (open.check_ret) |check_t| try cy.sema_err.checkPropagate(c, err_t, check_t, node);
    open.fiber_err_t = try cy.sema_err.joinErrTypes(c, open.fiber_err_t, err_t, node);
}

/// The error type of the fibers of a `scope` block (`OpenScopeBlock.fiber_err_t`). It is null when none can fail, and
/// `error` when a lambda names `s` or the body names it in a way that `OpenScopeBlock.known_uses` does not count.
fn scopeFiberErrType(c: *cy.Chunk, open: OpenScopeBlock) ?*cy.Type {
    if (open.captured or open.uses > open.known_uses) return c.sema.error_t;
    return open.fiber_err_t;
}

/// Adds the errors of `func` to the errors of a `scope |s|:` block for `s.start(func, args)`.
fn addScopeFiber(c: *cy.Chunk, local: sema.LocalId, res: sema.ExprResult, node: *ast.Node) !void {
    const open = findScopeBlock(c, local) orelse return;
    try addScopeMember(c, open, res, false, node);
}

/// Adds the errors of a fiber (`s.start`) or a thread (`s.spawn`) to the errors of a `scope |s|:` block. The entry of a
/// fiber returns `void` or a result. The entry of a thread returns any value, and only a result can fail.
fn addScopeMember(c: *cy.Chunk, open: *OpenScopeBlock, res: sema.ExprResult, thread: bool, node: *ast.Node) !void {
    open.known_uses += 1;
    const known_ret: ?*cy.Type = b: {
        if (res.ir.code == .call) {
            const params = res.ir.cast(.call).func.sig.params();
            if (params.len >= 2) {
                const func_t = params[1].get_type();
                if (func_t.kind() == .func_ptr) break :b func_t.cast(.func_ptr).sig.ret;
            }
        }
        break :b null;
    };
    // When the return type is not known, the entry can fail with any error.
    const ret_t = known_ret orelse c.sema.error_t;
    if (ret_t.id() == bt.Void) return;
    // A thread fails only with a result. An `error` that it returns is its value.
    if (thread and known_ret != null and ret_t.kind() != .result) return;
    const err_t = if (ret_t.kind() == .result) ret_t.cast(.result).err_t else c.sema.error_t;
    // Reports a mismatch at the call instead of at the end of the block.
    if (open.check_ret) |check_t| try cy.sema_err.checkPropagate(c, err_t, check_t, node);
    open.fiber_err_t = try cy.sema_err.joinErrTypes(c, open.fiber_err_t, err_t, node);
}

/// Checks `s.spawn(func, {args})`, which starts a thread of the scope (`Scope.spawn`). The arguments are sent like
/// those of `spawn`, so they take no borrow on any `Scope` (`sema_func.semaCallFuncSym`). When `s` is the name of a
/// `scope |s|:` block, the errors of `func` are errors of the block.
pub fn semaScopeSpawn(c: *cy.Chunk, rec: *ast.Node, rec_res: sema.ExprResult, call: *ast.CallExpr, node: *ast.Node) !sema.ExprResult {
    const res = try c.semaCallFuncSymRec(c.sema.scope_spawn_sym, rec, rec_res, call.args.slice(), false, node);
    if (scopeBlockOf(c, rec, rec_res)) |open| {
        // `scopeBlockOf` counted the use already.
        open.known_uses -= 1;
        try addScopeMember(c, open, res, true, node);
    }
    return res;
}

/// Passes the error of a `scope` block on like a failing `!`, as an `err_t`. Without `err_t` nothing can fail, and the
/// generated code is not reached.
fn semaScopeError(c: *cy.Chunk, err: sema.ExprResult, err_t: ?*cy.Type, node: *ast.Node) !void {
    if (err_t) |t| {
        try semaPropagateError(c, try cy.sema_err.toErrType(c, err, t, node), node);
    } else {
        const arg = Argument.initPreResolved(node, err);
        const call = try c.semaCallFunc2(c.sema.panic_unwrap_error_fn, &.{arg}, &.{}, node);
        _ = try sema_local.declareHiddenLocal(c, "_res", c.sema.void_t, call, node);
    }
}

/// Generates `s.join()!` for the `Scope` in the local `scope_local`. The fibers run to their end, and an error of a
/// fiber goes on like at a failing `!`, as an `err_t` (`semaScopeError`). With `keep_ctx_type`, the error goes to the
/// block's own `mid`. The error type of the `try` context then stays as it was, because `mid` adds the type of the
/// fibers.
fn semaScopeJoinCheck(c: *cy.Chunk, scope_local: sema.LocalId, err_t: ?*cy.Type, keep_ctx_type: bool, node: *ast.Node) !void {
    const scope_t = c.sema.scope_new_fn.sig.ret;
    const borrow_t = try sema.get_ex_borrow_type(c, scope_t);
    const scope_v = try sema_expr.semaLocal(c, scope_local, node);
    const scope_addr = try sema_expr.semaAddressOf(c, scope_v, borrow_t, node);
    var join_res = try c.semaCallFunc2(c.sema.scope_join_fn, &.{Argument.initPreResolved(node, scope_addr)}, &.{}, node);
    join_res = try sema_move.semaEnsureAddressable(c, join_res, node);
    const res_borrow_t = try sema.getBorrowType(c, join_res.type);
    const res_addr = try sema_expr.semaAddressOf(c, join_res, res_borrow_t, node);
    const res_local = try sema_local.declareHiddenLocal(c, "_res_addr", res_borrow_t, res_addr, node);
    const res = try sema_expr.semaLocal(c, res_local.id, node);
    const cond = try c.semaIsError(res, node);
    _ = try sema_local.pushBlock(c, node);
    {
        const err = try sema_access.semaUnwrapResultErrorNoCheck(c, res, node);
        if (keep_ctx_type) {
            const ctx = &c.proc().try_ctx.?;
            const prev_err_t = ctx.err_t;
            const prev_check = ctx.check_ret;
            ctx.check_ret = null;
            try semaPropagateError(c, err, node);
            c.proc().try_ctx.?.err_t = prev_err_t;
            c.proc().try_ctx.?.check_ret = prev_check;
        } else {
            try semaScopeError(c, err, err_t, node);
        }
    }
    const err_block = try sema_local.popBlock2(c, false);
    _ = try c.ir.pushStmt(.if_block, node, .{
        .cond_expr = cond.ir,
        .body_head = err_block.first,
    });
}

/// Joins the `scope` blocks that a statement leaves, innermost first, before the statement runs. The statement is a
/// `return` (`loop_block` is null), or a `break` · `continue` of the loop at `loop_block`. When a fiber fails, its
/// error goes on like at a failing `!`, and the statement does not run. Without this the join would be left to
/// `Scope.@deinit`, where an error can only panic.
fn semaScopeExitJoin(c: *cy.Chunk, loop_block: ?usize, node: *ast.Node) !void {
    const proc_depth = c.semaProcs.items.len;
    var i = c.scope_blocks.items.len;
    while (i > 0) {
        i -= 1;
        const open = c.scope_blocks.items[i];
        if (open.proc_depth != proc_depth) break;
        if (loop_block) |idx| {
            // The loop is inside the block: the statement does not leave it.
            if (open.body_block < idx) break;
        }
        if (c.compiler.record_refs and i == c.scope_blocks.items.len - 1) cy.refs.recordScopeExit(c, node);
        // When the block's own `try` context takes the error, its `mid` gives the error the type of all the fibers of
        // the body once the body is done. In a loop, a fiber that comes after the exit in the source can have started
        // in an earlier round. Another context (an inner `try` or `scope`) is done before that and takes an open
        // `error`.
        const own = if (c.proc().try_ctx) |ctx| ctx.body_block == open.body_block else false;
        if (own) c.scope_blocks.items[i].exit_joined = true;
        _ = try sema_local.pushBlock(c, node);
        try semaScopeJoinCheck(c, open.local, c.sema.error_t, own, node);
        const block = try sema_local.popBlock(c);
        _ = try c.ir.pushStmt(.block, node, .{ .bodyHead = block.first });
    }
}

/// A borrow that an argument of `s.start` passes to a fiber of a `scope` block.
pub const ScopeBorrow = struct {
    /// The local that owns the borrowed value. Null when no local does (a global).
    owner: ?sema.LocalId,
    ex: bool,
    node: *ast.Node,
};

fn endScopeBorrows(c: *cy.Chunk, start: usize) void {
    for (c.scope_borrows.items[start..]) |borrow| {
        const owner = &c.varStack.items[borrow.owner.?];
        if (borrow.ex) {
            owner.active_ex_borrows -= 1;
        } else {
            owner.active_borrows -= 1;
        }
    }
    c.scope_borrows.items.len = start;
}

/// Checks `s.start(func, {args})`. A fiber of a `Scope` runs after the call, so in general its arguments cannot borrow
/// (`checkScopeStartCall`). The fibers of a `scope |s|:` block are done when the block is left, so there `s.start`
/// takes borrows of values that are declared before the block. A value that is declared in the block cannot be
/// borrowed, because it is destructed before the fibers are joined.
/// The borrow lasts until the end of the block. The owner counts it like a borrow that a local holds.
pub fn semaScopeStart(c: *cy.Chunk, rec: *ast.Node, rec_res: sema.ExprResult, call: *ast.CallExpr, node: *ast.Node) !sema.ExprResult {
    var scope_local: ?sema.LocalId = null;
    if (rec.type() == .ident and rec_res.resType == .value_local) {
        if (c.varStack.items[rec_res.data.value_local].scope_block) {
            scope_local = rec_res.data.value_local;
        }
    }
    const args = call.args.slice();
    const lit: ?*ast.Node = if (args.len == 2 and args[1].type() == .init_lit) args[1] else null;
    if (scope_local == null or lit == null) {
        const res = try c.semaCallFuncSymRec(c.sema.scope_start_sym, rec, rec_res, args, false, node);
        if (scope_local) |id| try addScopeFiber(c, id, res, node);
        return res;
    }

    const prev_call = c.scope_start_call;
    const prev_lit = c.scope_start_lit;
    const prev_lit_ir = c.scope_start_lit_ir;
    const start = c.scope_start_borrows.items.len;
    c.scope_start_call = node;
    c.scope_start_lit = lit;
    c.scope_start_lit_ir = null;
    defer {
        c.scope_start_call = prev_call;
        c.scope_start_lit = prev_lit;
        c.scope_start_lit_ir = prev_lit_ir;
        c.scope_start_borrows.items.len = start;
    }
    const res = try c.semaCallFuncSymRec(c.sema.scope_start_sym, rec, rec_res, args, false, node);
    try addScopeFiber(c, scope_local.?, res, node);
    // A borrow that a local would keep only with a runtime mark cannot be given to a fiber (N-374).
    if (c.scope_start_borrows.items.len > start) {
        if (c.scope_start_lit_ir) |lit_ir| try cy.sema_alias.keepFiberBorrows(c, scope_local.?, lit_ir);
    }

    for (c.scope_start_borrows.items[start..]) |borrow| {
        const owner_id = borrow.owner orelse continue;
        const owner = &c.varStack.items[owner_id];
        if (owner.lifetime.kind == .temp) {
            return c.reportError("A fiber cannot borrow from a temporary value.", borrow.node);
        }
        if (owner_id > scope_local.?) {
            return c.reportErrorFmt("A fiber of the `scope` block cannot borrow `{}`, which is declared inside the block and is gone before the fibers are done. Declare it before the block.", &.{v(owner.name())}, borrow.node);
        }
        // The borrows of the earlier arguments and of the earlier `start` calls of the open blocks count too.
        if (borrow.ex) {
            try sema_borrow.checkExclusiveBorrow(c, owner_id, borrow.node);
            owner.active_ex_borrows += 1;
        } else {
            try sema_borrow.checkSharedBorrow(c, owner_id, borrow.node);
            owner.active_borrows += 1;
        }
        try c.scope_borrows.append(c.alloc, borrow);
    }
    return res;
}

fn sema_begin_stmt(c: *cy.Chunk, node: *ast.BeginStmt) !void {
    const idx = try sema_local.pushBlock(c, @ptrCast(node));
    c.block().move_branch = .plain;
    {
        try semaStmts(c, node.stmts);
    }
    const end_reachable = c.block().endReachable;
    endPlainBlockMoves(c, idx);
    const block = try sema_local.popBlock(c);
    _ = try c.ir.pushStmt(.block, @ptrCast(node), .{ .bodyHead = block.first });
    if (!end_reachable) {
        c.block().endReachable = false;
    }
}

/// `try: body else |err|: handler` is lowered without new IR:
///
///     block outer:
///         block body:
///             <body>          -- `!` on failure: _try_err = err; break body
///             break outer
///         err := _try_err
///         <handler>
///
/// Only `!` in the body is redirected (see `.unwrap_res`). `return`, `!else` and panics keep their
/// meaning. Both paths continue after the statement, so the handler may reach its end.
///
/// The body and the handler can move outer locals (see `docs/decisions/project_last_use.md` "try 블록"). Each way
/// through the statement leaves such a local in the same state, so no runtime flag is needed:
/// - A local that the body moved before some failing `!` is dead in the handler. Each failing `!` that did not move the
///   local itself destructs it, in a slot before its `break` (`semaTryExit`).
/// - A local that one of the two ways to the end of the statement moved is dead after the statement. The other way
///   destructs it.
fn sema_try_stmt(c: *cy.Chunk, stmt: *ast.TryStmt) !void {
    const node: *ast.Node = @ptrCast(stmt);
    const proc = c.proc();

    var body_end_reachable = false;
    var handler_end_reachable = false;
    // The locals that are dead after the statement.
    var dead: std.ArrayListUnmanaged(sema.LocalId) = .empty;
    defer dead.deinit(c.alloc);
    const outer = try sema_local.pushBlock(c, node);
    c.block().move_branch = .plain;
    const outer_start = c.block().varStart;
    {
        // Declared in `outer`, below the body block, so a failing `!` keeps it while the body's locals
        // are destructed. `error` has no destructor; it is marked dead so the else block does not
        // release an uninitialized local.
        const err_local = try sema_local.declareHiddenLocal(c, "_try_err", c.sema.error_t, null, node);
        c.varStack.items[err_local.id].type = .dead;

        const body_block = try sema_local.pushBlock(c, node);
        c.block().move_branch = .plain;
        const body_start = c.block().varStart;
        const exits_start = c.try_exits.items.len;
        const exit_moves_start = c.try_moves.items.len;
        const prev_ctx = proc.try_ctx;
        proc.try_ctx = .{ .body_block = @intCast(body_block), .err_local = err_local.id };
        // The outer locals that the body moved on the way to its end, and the slot before its `break`.
        var end_moves: std.ArrayListUnmanaged(sema.LocalId) = .empty;
        defer end_moves.deinit(c.alloc);
        var end_slot: ?*ir.Stmt = null;
        {
            try semaStmts(c, stmt.stmts);
            body_end_reachable = c.block().endReachable;
            const moves_start = c.block().moves_start;
            if (body_end_reachable) {
                try appendOuterMoves(c, &end_moves, moves_start, outer_start);
                try sema_assign.checkAssignMoveJump(c, outer, node);
                try sema_local.semaDestructBlock2(c, &c.semaBlocks.items[outer]);
                end_slot = try c.ir.pushStmt(.block, node, .{ .bodyHead = null });
                _ = try c.ir.pushStmt(.break_, node, .{ .block_offset = @intCast(outer - proc.block_start) });
                c.block().endReachable = false;
            }
            restoreMoves(c, moves_start);
        }
        // The capture has the union of the error types of the body's `!`s.
        const body_err_t = c.proc().try_ctx.?.err_t orelse c.sema.error_t;
        proc.try_ctx = prev_ctx;
        const exits = try c.alloc.dupe(sema.MovedBreak, c.try_exits.items[exits_start..]);
        defer c.alloc.free(exits);
        c.try_exits.items.len = exits_start;
        const exit_moves = try c.alloc.dupe(sema.LocalId, c.try_moves.items[exit_moves_start..]);
        defer c.alloc.free(exit_moves);
        c.try_moves.items.len = exit_moves_start;
        // The locals that are dead in the handler.
        var fail_moves: std.ArrayListUnmanaged(sema.LocalId) = .empty;
        defer fail_moves.deinit(c.alloc);
        for (exit_moves) |id| {
            if (std.mem.indexOfScalar(sema.LocalId, fail_moves.items, id) == null) try fail_moves.append(c.alloc, id);
        }
        std.mem.sort(sema.LocalId, fail_moves.items, {}, std.sort.desc(sema.LocalId));
        const body = try sema_local.popBlock2(c, false);
        _ = try c.ir.pushStmt(.block, node, .{ .bodyHead = body.first });

        // For the surrounding statements these moves happened on the way of the handler. They count for a `break` or
        // `continue` of a loop and for a failing `!` of an enclosing `try`.
        const fail_moves_start = c.branch_moves.items.len;
        try c.branch_moves.appendSlice(c.alloc, fail_moves.items);
        for (fail_moves.items) |id| {
            c.varStack.items[id].type = .dead;
        }
        const catch_stmt = stmt.catchStmt;
        const catch_node: *ast.Node = @ptrCast(catch_stmt);
        _ = try sema_local.pushBlock(c, catch_node);
        c.block().move_branch = .plain;
        {
            if (catch_stmt.errorVar) |capture| {
                if (capture.type() != .ident) {
                    return c.reportErrorFmt("The error variable must be a name, found {}.", &.{v(capture.type())}, capture);
                }
                c.varStack.items[err_local.id].type = .local;
                const err = try sema_expr.semaLocal(c, err_local.id, capture);
                c.varStack.items[err_local.id].type = .dead;
                const capture_err = try sema_expr.sema_bitcast_nocheck(c, err, body_err_t, capture);
                _ = try sema_local.declareLocalInit(c, capture.cast(.ident).name.slice(), body_err_t, capture_err, capture);
            }
            try semaStmts(c, catch_stmt.stmts);
            handler_end_reachable = c.block().endReachable;
            const moves_start = c.block().moves_start;
            if (handler_end_reachable) {
                try dead.appendSlice(c.alloc, fail_moves.items);
                try appendOuterMoves(c, &dead, moves_start, outer_start);
                if (body_end_reachable) {
                    // The locals that only the body moved, on its way to the end.
                    std.mem.sort(sema.LocalId, end_moves.items, {}, std.sort.desc(sema.LocalId));
                    for (end_moves.items) |id| {
                        if (std.mem.indexOfScalar(sema.LocalId, dead.items, id) != null) continue;
                        try sema_local.semaDestructLocal(c, &c.varStack.items[id], catch_node);
                        c.varStack.items[id].type = .dead;
                        try dead.append(c.alloc, id);
                    }
                }
            } else if (body_end_reachable) {
                try dead.appendSlice(c.alloc, end_moves.items);
            }
            restoreMoves(c, moves_start);
        }
        c.branch_moves.items.len = fail_moves_start;
        const handler = try sema_local.popBlock(c);
        _ = try c.ir.pushStmt(.block, catch_node, .{ .bodyHead = handler.first });
        // The else block falls through to the end of `outer`, where the body's `break outer` lands.
        c.block().endReachable = body_end_reachable or handler_end_reachable;

        // Fills the slots. Where the statements of a slot run, the locals are alive except for the ones that the exit
        // of the slot moved (`destructBranchEnd`).
        for (fail_moves.items) |id| {
            c.varStack.items[id].type = .local;
        }
        for (dead.items) |id| {
            c.varStack.items[id].type = .local;
        }
        for (exits) |ex| {
            const own = exit_moves[ex.start - exit_moves_start..ex.end - exit_moves_start];
            if (own.len == fail_moves.items.len) continue;
            try c.ir.pushStmtBlock(c.alloc);
            {
                errdefer _ = c.ir.popStmtBlock();
                try destructBranchEnd(c, fail_moves.items, own, body_start, node);
            }
            ex.slot.cast(.block).bodyHead = c.ir.popStmtBlock().first;
        }
        if (end_slot) |slot| {
            if (handler_end_reachable and end_moves.items.len < dead.items.len) {
                std.mem.sort(sema.LocalId, dead.items, {}, std.sort.desc(sema.LocalId));
                try c.ir.pushStmtBlock(c.alloc);
                {
                    errdefer _ = c.ir.popStmtBlock();
                    try destructBranchEnd(c, dead.items, end_moves.items, outer_start, node);
                }
                slot.cast(.block).bodyHead = c.ir.popStmtBlock().first;
            }
        }
        for (dead.items) |id| {
            c.varStack.items[id].type = .dead;
        }
    }
    const block = try sema_local.popBlock(c);
    _ = try c.ir.pushStmt(.block, node, .{ .bodyHead = block.first });
    if (!body_end_reachable and !handler_end_reachable) {
        c.block().endReachable = false;
    }
    // A local of a block further out is a move of the enclosing branch or loop.
    for (dead.items) |id| {
        if (id < c.block().varStart) try c.branch_moves.append(c.alloc, id);
    }
}

/// Adds the locals below `outer_start` that were moved since `moves_start` of `Chunk.branch_moves` to `list`, each
/// once.
fn appendOuterMoves(c: *cy.Chunk, list: *std.ArrayListUnmanaged(sema.LocalId), moves_start: usize, outer_start: usize) !void {
    for (c.branch_moves.items[moves_start..]) |id| {
        if (id >= outer_start) continue;
        if (std.mem.indexOfScalar(sema.LocalId, list.items, id) == null) try list.append(c.alloc, id);
    }
}

/// Generates the jump of a failing `!` from the body block `body_block` of a `try` or `scope` statement to the handler.
/// The outer locals that the body moved on the way are noted (`Chunk.try_exits`). `sema_try_stmt` or `sema_scope_stmt`
/// later fills the slot before the `break` with the destructors of the locals that only the other failing `!` of the
/// body moved.
fn semaTryExit(c: *cy.Chunk, body_block: usize, node: *ast.Node) !void {
    try sema_assign.checkAssignMoveJump(c, body_block, node);
    const b = &c.semaBlocks.items[body_block];
    try sema_local.semaDestructBlock2(c, b);
    const slot = try c.ir.pushStmt(.block, node, .{ .bodyHead = null });
    const start = c.try_moves.items.len;
    const outer_start = c.semaBlocks.items[body_block - 1].varStart;
    for (c.branch_moves.items[b.moves_start..]) |id| {
        if (id >= outer_start) continue;
        if (std.mem.indexOfScalar(sema.LocalId, c.try_moves.items[start..], id) == null) try c.try_moves.append(c.alloc, id);
    }
    try c.try_exits.append(c.alloc, .{ .slot = slot, .start = @intCast(start), .end = @intCast(c.try_moves.items.len) });
    _ = try c.ir.pushStmt(.break_, node, .{ .block_offset = @intCast(body_block - c.proc().block_start) });
    c.block().endReachable = false;
}

/// A branch of an `if` statement or expression, or of a `switch`, for the moves of outer locals (`joinBranchMoves`).
pub const IfBranch = struct {
    /// The head of the body of the branch (of an `if_block` or a `switch_case`), or null for the `else` statements
    /// of an `if` statement, which run in its outer block.
    body: ?*?*ir.Stmt,
    end_reachable: bool,
    /// The outer locals that the branch moved, a range of the `kept` list of `endIfBranch` (`moved` of
    /// `joinBranchMoves`). Empty when the branch does not reach its end.
    moves_start: u32,
    moves_end: u32,
    /// The end of the locals that are alive where the branch ends (`destructBranchEnd`).
    var_end: u32,
};

fn semaIfStmt(c: *cy.Chunk, node: *ast.IfStmt) !void {
    var blocks_end_reachable = false;
    var has_else = false;
    const outer = try sema_local.pushBlock(c, @ptrCast(node));
    // The first condition always runs, so it can move a local like any statement of the block that has the `if`.
    c.semaBlocks.items[outer].move_branch = .if_cond;
    const outer_start = c.semaBlocks.items[outer].varStart;
    // Set to the end of the moves of the first condition. Those are moves of the enclosing branch, not of a branch of
    // this statement.
    var moves_start: usize = c.branch_moves.items.len;
    var branches: std.ArrayListUnmanaged(IfBranch) = .empty;
    defer branches.deinit(c.alloc);
    // The moves of the branches are kept after `moves_start` while the next branch is checked, without the moved state.
    var kept: std.ArrayListUnmanaged(sema.LocalId) = .empty;
    defer kept.deinit(c.alloc);
    {
        var end_reachable: bool = undefined;
        var if_stmt: *ir.Stmt = undefined;
        const first_is_last = node.else_blocks.len == 0;
        try semaIfBlock2(c, node.cond, node.stmts, outer, first_is_last, &end_reachable, &if_stmt, &moves_start, @ptrCast(node));
        try endIfBranch(c, &branches, &kept, &if_stmt.cast(.if_block).body_head, end_reachable, moves_start, outer_start,
            branchVarEnd(c, outer_start, first_is_last));
        if (!blocks_end_reachable and end_reachable) {
            blocks_end_reachable = true;
        }

        for (node.else_blocks, 0..) |else_block, i| {
            switch (else_block.type()) {
                .elseif_block => {
                    const elseif = else_block.cast(.elseif_block);
                    const start = c.branch_moves.items.len;
                    const is_last = i + 1 == node.else_blocks.len;
                    c.semaBlocks.items[outer].move_branch = .else_cond;
                    try semaElseIfBlock(c, elseif, outer, is_last, &end_reachable, &if_stmt, else_block);
                    try endIfBranch(c, &branches, &kept, &if_stmt.cast(.if_block).body_head, end_reachable, start,
                        outer_start, branchVarEnd(c, outer_start, is_last));
                    if (!blocks_end_reachable and end_reachable) {
                        blocks_end_reachable = true;
                    }
                },
                .else_block => {
                    has_else = true;
                    const else_ = else_block.cast(.else_block);
                    const start = c.branch_moves.items.len;
                    c.semaBlocks.items[outer].move_branch = .branch;
                    c.semaBlocks.items[outer].moves_start = @intCast(start);
                    try semaStmts(c, else_.stmts);
                    c.semaBlocks.items[outer].move_branch = .if_outer;
                    try endIfBranch(c, &branches, &kept, null, c.block().endReachable, start, outer_start,
                        c.varStack.items.len);
                    if (!blocks_end_reachable and c.block().endReachable) {
                        blocks_end_reachable = true;
                    }
                },
                else => {
                    return c.reportError("TODO", else_block);
                }
            }
        }
    }
    if (kept.items.len > 0) {
        try joinBranchMoves(c, @ptrCast(node), outer, branches.items, kept.items, has_else);
    }
    // A local of a block further out is a move of the enclosing branch.
    c.branch_moves.items.len = moves_start;
    const parent_start = c.semaBlocks.items[outer - 1].varStart;
    for (kept.items) |id| {
        if (id < parent_start) try c.branch_moves.append(c.alloc, id);
    }
    const block = try sema_local.popBlock(c);
    _ = try c.ir.pushStmt(.block, @ptrCast(node), .{ .bodyHead = block.first });

    if (!blocks_end_reachable and has_else) {
        c.block().endReachable = false;
    }
}

/// The end of the locals that are alive where a branch of an `if` statement ends.
/// A branch other than the last one ends with a `break` out of the statement, after the destructors of the locals
/// of the outer block. The last one runs to the end of the outer block, whose locals are still alive.
fn branchVarEnd(c: *cy.Chunk, outer_start: u32, is_last: bool) usize {
    return if (is_last) c.varStack.items.len else outer_start;
}

/// Ends a branch of an `if` statement: the outer locals that it moved are alive again for the next branch.
pub fn endIfBranch(c: *cy.Chunk, branches: *std.ArrayListUnmanaged(IfBranch), kept: *std.ArrayListUnmanaged(sema.LocalId),
    body: ?*?*ir.Stmt, end_reachable: bool, start: usize, outer_start: u32, var_end: usize) !void {
    var branch = IfBranch{ .body = body, .end_reachable = end_reachable, .moves_start = @intCast(kept.items.len), .moves_end = 0,
        .var_end = @intCast(var_end) };
    for (c.branch_moves.items[start..]) |id| {
        if (id >= outer_start) continue;
        c.varStack.items[id].type = .local;
        if (end_reachable) try kept.append(c.alloc, id);
    }
    c.branch_moves.items.len = start;
    branch.moves_end = @intCast(kept.items.len);
    try branches.append(c.alloc, branch);
}

/// Joins the moves of the branches of an `if` statement. An outer local that a branch moved is destructed at the end of
/// the other branches that reach the end, and at the end of the implicit `else`. It is dead after the statement. Each
/// path to the join then leaves it in the same state, without a runtime flag.
/// See `docs/decisions/project_last_use.md` "E".
pub fn joinBranchMoves(c: *cy.Chunk, node: *ast.Node, outer: usize, branches: []const IfBranch, moved: []const sema.LocalId,
    has_else: bool) !void {
    // Each local once, in the order of the moves.
    var ids: std.ArrayListUnmanaged(sema.LocalId) = .empty;
    defer ids.deinit(c.alloc);
    for (moved) |id| {
        if (std.mem.indexOfScalar(sema.LocalId, ids.items, id) == null) try ids.append(c.alloc, id);
    }
    for (branches) |branch| {
        if (!branch.end_reachable) continue;
        const own = moved[branch.moves_start..branch.moves_end];
        if (branch.body) |body| {
            try c.ir.pushStmtBlock(c.alloc);
            {
                errdefer _ = c.ir.popStmtBlock();
                try destructBranchEnd(c, ids.items, own, branch.var_end, node);
            }
            const chain = c.ir.popStmtBlock();
            spliceBranchEnd(body, chain);
        } else {
            // The `else` statements run in the outer block, which is the current one.
            try destructBranchEnd(c, ids.items, own, branch.var_end, node);
        }
    }
    if (!has_else) {
        // The last branch would fall through to the implicit `else`, so it breaks out first, like the other branches.
        const last = branches[branches.len - 1];
        if (last.end_reachable) {
            for (ids.items) |id| {
                c.varStack.items[id].type = .dead;
            }
            try c.ir.pushStmtBlock(c.alloc);
            {
                errdefer _ = c.ir.popStmtBlock();
                try sema_local.semaDestructBlock2(c, &c.semaBlocks.items[outer]);
                const start = c.proc().block_start;
                _ = try c.ir.pushStmt(.break_, node, .{ .block_offset = @intCast(outer - start) });
            }
            spliceBranchEnd(last.body.?, c.ir.popStmtBlock());
        }
        try destructBranchEnd(c, ids.items, &.{}, c.varStack.items.len, node);
    }
    for (ids.items) |id| {
        c.varStack.items[id].type = .dead;
    }
}

/// Generates the destructors for the end of a branch of an `if` statement. They destruct the locals of `ids` that the
/// branch did not move (`own` are the ones that it moved). The statements are made after all the branches, so the
/// locals first get the state that they have at the end of the branch. The cancel pads of the destructors need it
/// (`semaCancelPad`). These locals are not alive there:
/// - the locals from `var_end` up: the locals of a later branch, or the ones that the `break` of the branch destructed.
/// - the locals that the branch moved.
/// - the locals that are destructed already.
/// `ids` are alive on return.
fn destructBranchEnd(c: *cy.Chunk, ids: []const sema.LocalId, own: []const sema.LocalId, var_end: usize, node: *ast.Node) !void {
    const saved_end = c.cancel_pad_var_end;
    const saved_proc = c.cancel_pad_var_proc;
    defer {
        c.cancel_pad_var_end = saved_end;
        c.cancel_pad_var_proc = saved_proc;
    }
    if (var_end < c.varStack.items.len) {
        c.cancel_pad_var_end = var_end;
        c.cancel_pad_var_proc = c.semaProcs.items.len;
    }
    for (ids) |id| {
        const is_own = std.mem.indexOfScalar(sema.LocalId, own, id) != null;
        c.varStack.items[id].type = if (is_own) .dead else .local;
    }
    defer {
        for (ids) |id| {
            c.varStack.items[id].type = .local;
        }
    }
    for (ids) |id| {
        if (c.varStack.items[id].type != .local) continue;
        try sema_local.semaDestructLocal(c, &c.varStack.items[id], node);
        c.varStack.items[id].type = .dead;
    }
}

/// Puts `chain` at the end of the body of a branch (`body_head` is the head of the body). A branch other than the last
/// one ends with a `break` out of the `if` statement, and `chain` goes before it.
fn spliceBranchEnd(body_head: *?*ir.Stmt, chain: ir.StmtBlock) void {
    const first = chain.first orelse return;
    var prev: ?*ir.Stmt = null;
    var cur = body_head.*;
    while (cur) |s| {
        if (s.next == null) break;
        prev = s;
        cur = s.next;
    }
    if (cur) |last| {
        if (last.code == .break_) {
            chain.last.?.next = last;
            if (prev) |p| p.next = first else body_head.* = first;
            return;
        }
        last.next = first;
    } else {
        body_head.* = first;
    }
}

fn semaElseStmt(c: *cy.Chunk, node: *ast.Node, outer: usize, is_last_else: bool, end_reachable: *bool) !void {
    if (node.type() == .elseif_block) {
        const block = node.cast(.elseif_block);

        const cond = try c.semaExprCstr(block.cond, c.sema.bool_t);
        _ = try sema_local.pushBlock(c, node);
        {
            try semaStmts(c, block.stmts);
            if (!is_last_else) {
                try semaBreakTo(c, outer, node);
            }
            end_reachable.* = c.block().endReachable;
        }
        const stmts = try sema_local.popBlock2(c, is_last_else);
        _ = try c.ir.pushStmt(.if_block, node, .{
            .cond_expr = cond.ir,
            .body_head = stmts.first,
        });
    } else if (node.type() == .else_block) {
        const block = node.cast(.else_block);

        try semaStmts(c, block.stmts);
        end_reachable.* = c.block().endReachable;
    } else {
        return c.reportErrorFmt("TODO {}", &.{v(node.type())}, node);
    }
}

/// The payload of `res` for `!else` once the error branch has left. A result that was a new value (a call)
/// gives up its payload like `!` does, so a `NoCopy` payload can be unwrapped. A place is copied.
pub fn semaMoveOrCopyResultPayload(c: *cy.Chunk, res: sema.ExprResult, owned: bool, node: *ast.Node) !sema.ExprResult {
    var payload = try sema_access.semaUnwrapResultNoCheck(c, res, node);
    if (owned) {
        if (res.recParentLocal()) |owner| {
            c.varStack.items[owner].type = .dead;
            payload.owned = true;
            return payload;
        }
    }
    return sema_expr.sema_copy(c, payload, node);
}

/// Returns the option of `?else` in the form that `_opt` takes, before the block of the expression begins. A new value
/// (a call) goes to `_opt` as it is. A `NoCopy` option that is read from a variable (`o ?else x`) moves here, in the
/// block of the statement, because the option always runs. Both let a `NoCopy` payload be unwrapped.
pub fn semaElseOptionOwner(c: *cy.Chunk, opt: sema.ExprResult, node: *ast.Node) !sema.ExprResult {
    if (opt.owned) return opt;
    if (opt.type.info.no_copy) return sema_move.semaOwn(c, opt, node);
    return sema_move.semaEnsureAddressable(c, opt, node);
}

pub fn semaUnwrapOrStmt(c: *cy.Chunk, opt: sema.ExprResult, res_ir_id: u32, outer: usize, node: *ast.Node) !void {
    const Data = struct {
        node: *ast.Node,
        res_ir_id: u32,
    };
    const S = struct {
        fn body(c_: *cy.Chunk, opt_id: u32, opt_local: sema.ExprResult, data_: *anyopaque) !void {
            const data: *Data = @ptrCast(@alignCast(data_));
            const unwrap_res = try sema_access.semaUnwrapOptionNoCheck(c_, opt_local, data.node);
            _ = try c_.ir.pushStmt(.set_local, data.node, .{
                .id = @intCast(data.res_ir_id),
                .right = unwrap_res.ir,
            });
            // Invalidate option container. Wrapped inner was moved.
            c_.varStack.items[opt_id].type = .dead;
        }
    };
    var data = Data{
        .node = node,
        .res_ir_id = res_ir_id,
    };
    try semaIfUnwrapBlock2(c, opt, node, null, null, S.body, @ptrCast(&data), outer, false, node);
}
