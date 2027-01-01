const std = @import("std");
const cy = @import("cyber.zig");
const ir = cy.ir;
const sema_func = cy.sema_func;
const sema_lit = cy.sema_lit;
const ct_inline = cy.ct_inline;
const Argument = cy.sema_func.Argument;
const cte = cy.cte;
const fmt = cy.fmt;
const v = fmt.v;
const ast = cy.ast;
const Value = cy.Value;
const TypeValue = cy.TypeValue;
const sema = cy.sema;
const sema_stmt = cy.sema_stmt;
const sema_local = cy.sema_local;
const sema_call = cy.sema_call;
const sema_expr = cy.sema_expr;
const sema_resolve = cy.sema_resolve;
const sema_move = cy.sema_move;
const sema_alias = cy.sema_alias;
const sema_borrow = cy.sema_borrow;

/// The payload types of the choice cases that lead to one body: the cases of its `case`, and those of each `case`
/// without a body right before it.
const CasePayloads = struct {
    first: ?Payload = null,
    /// The first payload whose type differs from the type of `first`.
    other: ?Payload = null,

    const Payload = struct {
        cond: *ast.Node,
        type: *cy.Type,

        fn name(self: Payload) []const u8 {
            return self.cond.cast(.dot_lit).as_dot_infer_name();
        }
    };

    fn add(self: *CasePayloads, cond: *ast.Node, payload_t: *cy.Type) void {
        const payload = Payload{ .cond = cond, .type = payload_t };
        const first = self.first orelse {
            self.first = payload;
            return;
        };
        if (self.other == null and first.type != payload_t) self.other = payload;
    }
};

pub const SwitchInfo = struct {
    payloads: CasePayloads = .{},
    node: *ast.Node,
    control_t: *cy.Type,
    control_n: *ast.Node,
    control_is_choice: bool,

    // Target type can be given or inferred from the first case.
    opts: sema.Cstr,

    // For switch expression. When inferring the target type, the result is initially empty.
    // A `sema.LocalId` like `cond_local`: an index of `Chunk.varStack`, which a lambda shares with the functions
    // around it. The IR local id is `inner.local.id` of that entry.
    res_local: u32,

    cond_local: u32,

    choice_tag_local: u8,

    // True when matching enum or choice.
    exhaust_enum: bool,
    enum_coverage: []bool = undefined,
    enum_num_covered: u32 = undefined,
    is_expr: bool,

    end_reachable: bool,

    /// The local that holds the value of the control. A borrow capture (`|&v|`) borrows from it. The hidden `control`
    /// local that points to the value is not bound to an owner.
    control_parent: ?sema.LocalId = null,

    /// The local that the value of the control borrows from, found before a temp holds the value. A copy capture
    /// (`|p|`) of a borrow payload borrows from this local.
    control_owner: ?sema.LocalId = null,

    /// For a `switch` expression: the owner of a borrow result, joined over the cases (`sema_borrow.joinBranchOwner`).
    borrow_owner: ?sema.LocalId = null,

    /// Whether a case does not return (`case 0 => panic('zero')`) and so gives no type. Set only while the target type
    /// is not known.
    never_case: bool = false,

    /// The places that a borrow capture marks, when a case has one (`sema_alias.markCapture`).
    alias_control: ?*sema_alias.SwitchControl = null,
    /// The field of a `_branch` local that the case values set (`sema_alias.BranchCond`), and the last number given.
    branch_tag: ?sema_alias.BranchTag = null,
    branch_no: usize = 0,

    /// The moves of outer locals by the cases.
    moves: ?*CaseMoves = null,

    pub fn init(c: *cy.Chunk, control_n: *ast.Node, control: sema.ExprResult, is_expr: bool, opts: sema.Cstr, node: *ast.Node) !SwitchInfo {
        var info = SwitchInfo{
            .node = node,
            .control_t = control.type,
            .control_n = control_n,
            .choice_tag_local = undefined,
            .control_is_choice = false,
            .exhaust_enum = false,
            .is_expr = is_expr,
            .res_local = cy.NullId,
            .cond_local = cy.NullId,
            .opts = opts,
            .end_reachable = false,
        };

        if (info.control_t.kind() == .choice) {
            try semaSwitchChoicePrologue(c, &info, control, control_n);
            info.control_is_choice = true;
            info.exhaust_enum = true;
            info.enum_coverage = try c.alloc.alloc(bool, info.control_t.cast(.choice).cases().len);
            @memset(info.enum_coverage, false);
            info.enum_num_covered = 0;
        }
        if (cy.types.errSetOf(info.control_t)) |set| {
            // A value of an error set: every name is a case.
            info.exhaust_enum = true;
            info.enum_coverage = try c.alloc.alloc(bool, set.names.len);
            @memset(info.enum_coverage, false);
            info.enum_num_covered = 0;
        }
        if (info.control_t.kind() == .enum_t) {
            info.exhaust_enum = true;
            info.enum_coverage = try c.alloc.alloc(bool, info.control_t.cast(.enum_t).cases().len);
            @memset(info.enum_coverage, false);
            info.enum_num_covered = 0;
        }
        return info;
    }

    pub fn deinit(self: *SwitchInfo, alloc: std.mem.Allocator) void {
        if (self.exhaust_enum) {
            alloc.free(self.enum_coverage);
        }
    }

    /// Takes the type of the first case that gives a value as the target type.
    fn inferTargetType(self: *SwitchInfo, c: *cy.Chunk, case_t: *cy.Type) void {
        if (case_t.id() == cy.types.BuiltinTypes.Never) {
            self.never_case = true;
        } else {
            self.setTargetType(c, case_t);
        }
    }

    pub fn setTargetType(self: *SwitchInfo, c: *cy.Chunk, target_t: *cy.Type) void {
        self.opts.target_t = target_t;
        self.opts.reqTypeCstr = true;
        c.varStack.items[self.res_local].decl_t = target_t;
        c.varStack.items[self.res_local].inner.local.declIrStart.cast(.declare_local).decl_t = target_t;
    }
};

/// Whether a capture of a case can borrow from the control of type `control_t`: `|&x|`, or a copy of a payload that
/// holds a borrow.
fn capturesBorrow(block: *ast.SwitchBlock, control_t: *cy.Type) bool {
    for (block.cases.slice()) |case_n| {
        // The cases that a `#for` or a `#if` makes are not known here.
        if (case_n.type() != .case_stmt) return true;
        const case = case_n.cast(.case_stmt);
        if (case.kind != .case) continue;
        if (case.data.case.capture) |capture| {
            if (capture.type() == .borrow or control_t.info.borrow_only) return true;
        }
    }
    return false;
}

/// Whether a case captures the payload by borrow (`|&x|`), which points into the control itself.
fn capturesRef(block: *ast.SwitchBlock) bool {
    for (block.cases.slice()) |case_n| {
        if (case_n.type() != .case_stmt) return true;
        const case = case_n.cast(.case_stmt);
        if (case.kind != .case) continue;
        if (case.data.case.capture) |capture| {
            if (capture.type() == .borrow) return true;
        }
    }
    return false;
}

pub fn semaSwitchStmt(c: *cy.Chunk, block: *ast.SwitchBlock) !void {
    const var_start = c.varStack.items.len;
    // Determine the control type first.
    const created = c.alias_created.items.len;
    const global_created = c.alias_global_created.items.len;
    var control_expr = try c.semaExpr(block.expr, .{});
    const control_owner = control_expr.recParentLocal();
    var alias_control = sema_alias.SwitchControl{ .expr = control_expr.ir, .node = block.expr };
    defer alias_control.deinit(c.alloc);
    const captures = capturesBorrow(block, control_expr.type);
    control_expr = try sema_move.semaEnsureAddressable(c, control_expr, block.expr);
    const control_place = control_expr.ir;
    if (captures) try sema_alias.collectCaptureMarks(c, &alias_control, control_place, created, global_created, false);
    const control_borrow_t = try sema.getBorrowType(c, control_expr.type);
    control_expr = try sema_expr.semaAddressOf(c, control_expr, control_borrow_t, block.expr);
    const control_local = try sema_local.declareHiddenLocal(c, "control", control_expr.type, control_expr, block.expr);
    if (captures) try sema_alias.collectCaptureMarks(c, &alias_control, control_place, created, global_created, true);
    var control = try sema_expr.semaLocal(c, control_local.id, block.expr);
    control = try sema_expr.semaDeref(c, control, block.expr);
    if (captures and capturesRef(block) and control_place.type.holdsUnsafeCase(0)) {
        try sema_alias.addControlMark(c, &alias_control, control.ir);
    }

    var info = try SwitchInfo.init(c, block.expr, control, false, .{}, @ptrCast(block));
    defer info.deinit(c.alloc);
    info.control_parent = control_expr.recParentLocal();
    info.control_owner = control_owner orelse info.control_parent;
    if (captures) info.alias_control = &alias_control;

    info.cond_local = (try sema_local.declareHiddenLocal(c, "_cond", c.sema.bool_t, null, @ptrCast(block))).id;

    // A local for the values of `=> expr` cases, which the statement drops. Every case is searched, because the first
    // one can have a block: `case 0 => continue`.
    for (block.cases.slice()) |case_n| {
        if (case_n.type() == .case_stmt and case_n.cast(.case_stmt).body_kind == .expr) {
            const res_local = try sema_local.declareHiddenLocal(c, "_temp", c.sema.void_t, null, @ptrCast(block));
            info.res_local = res_local.id;
            break;
        }
    }

    var case_moves = CaseMoves{};
    defer case_moves.deinit(c.alloc);
    info.moves = &case_moves;
    try semaSwitchBody(c, &info, block, control);
    if (case_moves.kept.items.len > 0) {
        // Every way through the statement is a case: there is no implicit `else`.
        try sema_stmt.joinBranchMoves(c, @ptrCast(block), 0, case_moves.branches.items, case_moves.kept.items, true);
        // The move of a local that belongs to a block further out is a move of the enclosing branch.
        for (case_moves.kept.items) |id| {
            if (id < c.block().varStart) try c.branch_moves.append(c.alloc, id);
        }
    }
    try sema_local.popLocals(c, var_start, @ptrCast(block));
}

/// The cases of a `switch` as branches that move outer locals (`joinBranchMoves`).
const CaseMoves = struct {
    branches: std.ArrayListUnmanaged(sema_stmt.IfBranch) = .empty,
    kept: std.ArrayListUnmanaged(sema.LocalId) = .empty,

    pub fn deinit(self: *CaseMoves, alloc: std.mem.Allocator) void {
        self.branches.deinit(alloc);
        self.kept.deinit(alloc);
    }
};

/// Begins the body block of a case, which can move outer locals.
fn pushCaseBlock(c: *cy.Chunk, info: *SwitchInfo, case: *ast.CaseStmt) !void {
    _ = try sema_local.pushBlock(c, @ptrCast(case));
    if (info.moves != null) c.block().move_branch = .branch;
}

/// Ends the body block of a case and makes its `switch_case`.
fn popCaseBlock(c: *cy.Chunk, info: *SwitchInfo, case: *ast.CaseStmt, conds: []*ir.Expr, fallthrough: bool) !*ir.Expr {
    const end_reachable = c.block().endReachable;
    const moves_start = c.block().moves_start;
    const var_start = c.block().varStart;
    const stmtBlock = try sema_local.popBlock(c);
    const case_ir = try c.ir.newExpr(.switch_case, c.sema.void_t, @ptrCast(case), .{
        .numConds = @intCast(conds.len),
        .body_head = stmtBlock.first,
        .conds = conds.ptr,
        .fallthrough = fallthrough,
    });
    if (info.moves) |moves| {
        if (!fallthrough) {
            try sema_stmt.endIfBranch(c, &moves.branches, &moves.kept, &case_ir.cast(.switch_case).body_head, end_reachable,
                moves_start, var_start, var_start);
        }
    }
    return case_ir;
}

pub fn semaSwitchExpr(c: *cy.Chunk, block: *ast.SwitchBlock, cstr: sema.Cstr) !sema.ExprResult {
    // Determine the control type first.
    const created = c.alias_created.items.len;
    const global_created = c.alias_global_created.items.len;
    var control_expr = try c.semaExpr(block.expr, .{});
    const control_owner = control_expr.recParentLocal();
    var alias_control = sema_alias.SwitchControl{ .expr = control_expr.ir, .node = block.expr };
    defer alias_control.deinit(c.alloc);
    const captures = capturesBorrow(block, control_expr.type);
    control_expr = try sema_move.semaEnsureAddressable(c, control_expr, block.expr);
    const control_place = control_expr.ir;
    if (captures) try sema_alias.collectCaptureMarks(c, &alias_control, control_place, created, global_created, false);
    const control_borrow_t = try sema.getBorrowType(c, control_expr.type);
    control_expr = try sema_expr.semaAddressOf(c, control_expr, control_borrow_t, block.expr);
    const control_local = try sema_local.declareHiddenLocal(c, "control", control_expr.type, control_expr, block.expr);
    if (captures) try sema_alias.collectCaptureMarks(c, &alias_control, control_place, created, global_created, true);
    var control = try sema_expr.semaLocal(c, control_local.id, block.expr);
    control = try sema_expr.semaDeref(c, control, block.expr);
    if (captures and capturesRef(block) and control_place.type.holdsUnsafeCase(0)) {
        try sema_alias.addControlMark(c, &alias_control, control.ir);
    }

    var info = try SwitchInfo.init(c, block.expr, control, true, cstr, @ptrCast(block));
    defer info.deinit(c.alloc);
    info.control_parent = control_expr.recParentLocal();
    info.control_owner = control_owner orelse info.control_parent;
    if (captures) info.alias_control = &alias_control;

    info.cond_local = (try sema_local.declareHiddenLocal(c, "_cond", c.sema.bool_t, null, @ptrCast(block))).id;

    // Reserve local for result.
    const res_local = try sema_local.declareHiddenLocal(c, "_temp", cstr.target_t orelse c.sema.void_t, null, @ptrCast(block));
    info.res_local = res_local.id;

    // The cases move outer locals like the ones of a `switch` statement.
    var case_moves = CaseMoves{};
    defer case_moves.deinit(c.alloc);
    info.moves = &case_moves;
    const created_start = c.alias_created.items.len;
    const vals_start = c.alias_branch_vals.items.len;
    info.branch_tag = sema_alias.beginBranchTag(c, block.cases.len, cstr.target_t);
    try semaSwitchBody(c, &info, block, control);
    if (case_moves.kept.items.len > 0) {
        try sema_stmt.joinBranchMoves(c, @ptrCast(block), 0, case_moves.branches.items, case_moves.kept.items, true);
        // The block around the expression can be one that passes its moves on (the condition of an `if` statement).
        const parent_start = c.semaBlocks.items[sema_move.moveBlockFrom(c, c.semaBlocks.items.len - 1)].varStart;
        for (case_moves.kept.items) |id| {
            if (id < parent_start) try c.branch_moves.append(c.alloc, id);
        }
    }

    if (info.opts.target_t == null and info.never_case) {
        info.setTargetType(c, c.sema.never_t);
    }
    if (info.opts.target_t == null) {
        return c.reportError("A `switch` expression needs a case that gives a value, `case {cond} => {expr}`.", block.expr);
    }

    const res = (try sema_expr.semaLocal(c, res_local.id, info.node)).ir;
    c.varStack.items[res_local.id].type = .dead;
    // A capture that borrows from the control (`case .s |&x| => &x[0]`) gives what the control borrowed.
    try sema_alias.noteBranchResult2(c, created_start, if (captures) created else created_start, vals_start, res);
    var switch_res = sema.ExprResult.initOwned(res);
    switch_res.data.value.parent_local = info.borrow_owner;
    return switch_res;
}

/// Saves reference to the control local for unwrapping.
/// Returns the tag as the new control.
fn semaSwitchChoicePrologue(c: *cy.Chunk, info: *SwitchInfo, control: sema.ExprResult, node: *ast.Node) !void {
    // Get choice tag for switch expr.
    const expr = try c.ir.newExpr(.field, c.sema.i64_t, node, .{
        .idx = 0,
        .rec = control.ir,
    });
    const tag_expr = sema.ExprResult.init2(expr);

    const choice_tag = try sema_local.declareHiddenLocal(c, "_choice_tag", c.sema.i64_t, tag_expr, node);
    info.choice_tag_local = @intCast(choice_tag.id);
}

fn semaSwitchBody(c: *cy.Chunk, info: *SwitchInfo, block: *ast.SwitchBlock, control: sema.ExprResult) !void {
    // TODO: Cases should be appended without a builder.
    var cases_buf: std.ArrayList(*ir.Expr) = .empty;
    defer cases_buf.deinit(c.alloc);

    // TODO: Check for exhaustive by looking at all case conds.
    var has_else = false;
    // Only one case runs, so a call in a case does not come after the borrows of the cases before it.
    const created_start = c.alias_created.items.len;
    for (block.cases.slice()) |case_n| {
        var sibling = try sema_alias.saveSiblingLater(c, created_start);
        defer sema_alias.restoreSiblingLater(c, &sibling);
        if (case_n.type() == .ct_stmt) {
            const child = case_n.cast(.ct_stmt).child;
            if (child.type() == .for_iter_stmt) {
                const for_stmt = child.cast(.for_iter_stmt);
                if (for_stmt.stmts.len != 1) {
                    return c.reportError("Expected one `case` statement.", child);
                }
                if (for_stmt.stmts.ptr[0].type() != .case_stmt) {
                    return c.reportError("Expected one `case` statement.", child);
                }
                const for_case = for_stmt.stmts.ptr[0].cast(.case_stmt);
                const iter_n = for_stmt.iterable;
                const iterable = try cte.eval(c, iter_n);
                defer c.heap.destructValue(iterable);

                // Obtain iterator.
                const iterator_sym = try c.accessResolvedSymOrFail(iterable.type, "iterator", iter_n);
                var func_sym = try sema_call.requireFuncSym(c, iterator_sym, iter_n);
                var iter = try cte.callFuncSymRec(c, func_sym, iter_n, sema.ExprResult.initCtValue(iterable), &.{}, child);
                defer c.heap.destructValue(iter);

                // while iter.next()
                const next_sym = try c.accessResolvedSymOrFail(iterable.type, "next", iter_n);
                func_sym = try sema_call.requireFuncSym(c, next_sym, iter_n);
                const borrow_t = try sema.getBorrowType(c, iter.type);
                var iter_borrow: TypeValue = undefined;
                if (iter.type.is_cte_boxed()) {
                    iter_borrow = TypeValue.init(borrow_t, iter.value);
                } else {
                    iter_borrow = TypeValue.init(borrow_t, Value.initPtr(@ptrCast(&iter.value)));
                }
                const args = [_]sema_func.Argument{
                    sema_func.Argument.initReceiver(iter_n, sema.ExprResult.initCtValue(iterable)),
                    sema_func.Argument.initPreResolved(iter_n, sema.ExprResult.initCtValue(iter_borrow)),
                };
                while (true) {
                    const next = try cte.callFuncSym(c, func_sym, &args, &.{}, iter_n);
                    defer c.heap.destructValue(next);

                    const value = try c.heap.unwrap_option_or(next.type.cast(.option), next.value) orelse {
                        break;
                    };

                    const value_t = next.type.cast(.option).child_t;

                    // NOTE: Only one variable before case block so avoid pushing another ct block.
                    // The case is analyzed again with another value, as in a new ct block. What an overloaded call
                    // picked for the last value is not kept (`sema_func.OverloadPickKey`).
                    c.ct_block_gen +%= 1;
                    if (for_stmt.each) |each| {
                        const cx = sema_resolve.getResolveContext(c);
                        try cx.initCtVar2(c.alloc, each.as_name(), value_t, value);
                    }
                    defer {
                        if (for_stmt.each) |each| {
                            const cx = sema_resolve.getResolveContext(c);
                            cx.unsetCtParam(c.heap, each.as_name());
                        }
                    }
                    
                    const case_ir = try semaSwitchCase(c, info, for_case, control);
                    try cases_buf.append(c.alloc, case_ir);
                }
                continue;
            } else {
                return c.reportError("Unsupported", case_n);
            }
        }
        const case = case_n.cast(.case_stmt);
        switch (case.kind) {
            .case => {
                const case_ir = try semaSwitchCase(c, info, case, control);
                try cases_buf.append(c.alloc, case_ir);
            },
            .else_ => {
                if (cy.types.errSetOf(info.control_t)) |set| {
                    // The names that the `else` takes, before it marks every name covered.
                    if (info.enum_num_covered < set.names.len) try recordElseNames(c, info, set, case_n);
                }
                const case_ir = try semaSwitchElseCase(c, info, case);
                try cases_buf.append(c.alloc, case_ir);
                has_else = true;
            },
        }
    }

    // A case without a body runs the body of the next `case`. Before an `else`, or as the last case, its matches would
    // have nowhere to go.
    for (cases_buf.items, 0..) |case_e, i| {
        if (!case_e.cast(.switch_case).fallthrough) continue;
        const next_ok = i + 1 < cases_buf.items.len and cases_buf.items[i + 1].cast(.switch_case).numConds > 0;
        if (!next_ok) return c.reportError("A `case` without a body falls through to the next one, but no `case` follows it.", case_e.node);
    }

    const cases_loc = try c.ir.allocArray(*ir.Expr, cases_buf.items.len);
    for (0..cases_buf.items.len) |i| {
        cases_loc[i] = cases_buf.items[i];
    }

    _ = try c.ir.pushStmt(.switch_stmt, @ptrCast(block), .{
        .numCases = @intCast(cases_buf.items.len),
        .cases = cases_loc.ptr,
    });
    if (!info.end_reachable) {
        c.block().endReachable = false;
    }

    if (info.exhaust_enum) {
        if (info.enum_num_covered < info.enum_coverage.len) {
            return reportUnhandledCases(c, info, block);
        }
        return;
    }

    // All other types check for `else`.
    if (!has_else) {
        return c.reportErrorFmt("The `switch` does not handle all cases. Add an `else`.", &.{}, @ptrCast(block));
    }
}

fn semaSwitchElseCase(c: *cy.Chunk, info: *SwitchInfo, case: *ast.CaseStmt) !*ir.Expr {
    if (info.exhaust_enum) {
        if (info.enum_num_covered == info.enum_coverage.len) {
            return c.reportError("The `switch` already handles all cases. Remove the `else`.", @ptrCast(case));
        }
    }

    try pushCaseBlock(c, info, case);
    const case_created = c.alias_created.items.len;
    const case_vals = c.alias_branch_vals.items.len;
    if (case.body_kind == .expr) {
        const body = case.body_data.expr;
        // A jump inside the value (`x ?else continue`) leaves before the result is set.
        const saved = hideResult(c, info);
        // `opts.soft_fits` is only set with a target type (`sema_expr.semaExprCstrSoft`).
        var expr = if (info.opts.soft_fits) |fits|
            try sema_expr.semaExprCstrSoftExact(c, body, info.opts.target_t.?, fits, info.opts.soft_exact)
        else
            try c.semaExpr(body, info.opts);
        // Only the first case is exact (`Cstr.soft_exact`).
        info.opts.soft_exact = false;
        info.borrow_owner = try sema_borrow.joinCaseOwner(c, info.borrow_owner, expr, c.block().varStart, body);
        expr = try sema_move.semaOwn(c, expr, body);
        showResult(c, info, saved);

        // Infer target type.
        if (info.opts.target_t == null) {
            info.inferTargetType(c, expr.type);
        }

        // Assign to res.
        _ = try c.ir.pushStmt(.set_local, body, .{
            .id = c.varStack.items[info.res_local].inner.local.id,
            .right = expr.ir,
        });
        info.branch_no += 1;
        try sema_alias.endBranchTag(c, &info.branch_tag, info.branch_no, expr.type, case_created, case_vals, body);
    } else {
        try semaExprCaseBlock(c, info, case);
    }

    if (info.exhaust_enum) {
        @memset(info.enum_coverage, true);
        info.enum_num_covered = @intCast(info.enum_coverage.len);
    }

    if (!info.end_reachable and c.block().endReachable) {
        info.end_reachable = true;
    }
    return popCaseBlock(c, info, case, &.{}, false);
}

fn semaSwitchCase(c: *cy.Chunk, info: *SwitchInfo, case: *ast.CaseStmt, control: sema.ExprResult) !*ir.Expr {
    const hasCapture = case.data.case.capture != null;
    const case_created = c.alias_created.items.len;
    const case_vals = c.alias_branch_vals.items.len;

    var conds_buf: std.ArrayList(*ir.Expr) = .empty;
    defer conds_buf.deinit(c.alloc);

    var conds: []*ir.Expr = &.{};
    if (case.data.case.conds.len > 0) {
        for (case.data.case.conds.slice()) |cond| {
            if (info.control_is_choice) {
                var payload_t: *cy.Type = undefined;
                const case_cond = try semaChoiceCaseCond(c, info, cond, &payload_t);
                try conds_buf.append(c.alloc, case_cond);                
                info.payloads.add(cond, payload_t);
            } else {
                try semaCaseCond(c, info, &conds_buf, info.control_n, control, cond);
            }
        }

        conds = try c.ir.allocArray(*ir.Expr, conds_buf.items.len);
        @memcpy(conds, conds_buf.items);
    }

    try pushCaseBlock(c, info, case);
    var borrow_capture: ?sema.LocalId = null;

    if (hasCapture) {
        const first = info.payloads.first orelse {
            return c.reportError("Only a case of a choice can capture a payload.", case.data.case.capture.?);
        };
        const capture_t = first.type;
        if (info.payloads.other) |other| {
            // One capture has one type. Without a capture the payloads do not matter.
            const first_n = try c.sema.allocTypeName(first.type);
            defer c.alloc.free(first_n);
            const other_n = try c.sema.allocTypeName(other.type);
            defer c.alloc.free(other_n);
            return c.reportErrorFmt("One capture takes payloads of one type: `.{}` has `{}` and `.{}` has `{}`. Give each its own `case`, or leave out the capture.", &.{ v(first.name()), v(first_n), v(other.name()), v(other_n) }, other.cond);
        }

        // Copy payload to captured var.
        const fieldLoc = try c.ir.newExpr(.field, capture_t, case.data.case.capture.?, .{
            .idx = 1,
            .rec = control.ir,
        });
        // The payload lives in the control, so a capture borrows from the owner of the control.
        var capture = sema.ExprResult.initField(fieldLoc, info.control_parent);
        capture.addressable = true;

        switch (case.data.case.capture.?.type()) {
            .ident => {
                const name = case.data.case.capture.?.cast(.ident).name.slice();
                capture = try sema_expr.sema_copy(c, capture, case.data.case.capture.?);
                // A copy of a borrow payload points to what the control borrows, not into the control.
                switch (capture.resType) {
                    .value_field => capture.data.value_field.parent_local = info.control_owner,
                    .value => capture.data.value.parent_local = info.control_owner,
                    else => {},
                }
                const capture_v = try sema_local.declareLocalInit(c, name, capture_t, capture, case.data.case.capture.?);
                try sema_borrow.bindCaptureLocal(c, capture_v.id, capture);
                if (capture_t.info.borrow_only) borrow_capture = capture_v.id;
            },
            .borrow => {
                const borrow = case.data.case.capture.?.cast(.borrow);
                if (borrow.child.type() != .ident) {
                    return c.reportError("This capture is not supported. Write a name: `|x|` or `|&x|`.", borrow.child);
                }
                const name = borrow.child.cast(.ident).name.slice();
                // A write of the control is not checked against a borrow of its payload (N-232).
                if (sema_borrow.uncheckedBorrowPayload(info.control_t) and !capture_t.isPlainData(0)) {
                    return c.reportErrorFmt("Cannot capture the payload of `{}` by borrow: it is or holds a borrow, and an assignment to `{}` is not checked against a borrow of its payload. Capture it by value: `|{}|`.", &.{ v(c.nodeString(info.control_n)), v(c.nodeString(info.control_n)), v(name) }, case.data.case.capture.?);
                }
                const borrow_t = try sema.getBorrowType(c, capture_t);
                capture = try sema_expr.semaAddressOf(c, capture, borrow_t, case.data.case.capture.?);
                const capture_v = try sema_local.declareLocalInit(c, name, borrow_t, capture, case.data.case.capture.?);
                try sema_borrow.bindCaptureLocal(c, capture_v.id, capture);
                borrow_capture = capture_v.id;
            },
            else => {
                return c.reportError("This capture is not supported. Write a name: `|x|` or `|&x|`.", case.data.case.capture.?);
            },
        }
    }

    if (borrow_capture) |id| {
        if (info.alias_control) |control_| {
            // A capture that the case does not name ends at once.
            const named = case.body_kind != .block or
                sema_stmt.namesLocal(c, case.body_data.block.slice(), c.varStack.items[id].name());
            if (named) try sema_alias.markCapture(c, id, control_);
        }
        c.block().end_capture = id;
    }

    if (case.body_kind == .expr) {
        const body = case.body_data.expr;

        // A jump inside the value (`x ?else continue`) leaves before the result is set.
        const saved = hideResult(c, info);
        const branch_srcs = c.alias_branch_srcs.items.len;
        var body_expr: sema.ExprResult = undefined;
        if (info.opts.target_t == null) {
            // Infer target type.
            body_expr = try c.semaExpr(body, info.opts);
            info.inferTargetType(c, body_expr.type);
        } else {
            body_expr = try sema_expr.semaExprCstrOptSoft(c, body, info.opts.target_t.?, info.opts.soft_fits, info.opts.soft_exact);
            info.opts.soft_exact = false;
        }
        info.borrow_owner = try sema_borrow.joinCaseOwner(c, info.borrow_owner, body_expr, c.block().varStart, body);
        if (borrow_capture) |id| {
            if (info.alias_control) |control_| try sema_alias.noteCaptureValue(c, id, control_, body_expr.ir, branch_srcs);
        }
        body_expr = try sema_move.semaOwn(c, body_expr, body);
        showResult(c, info, saved);

        // Assign to res.
        _ = try c.ir.pushStmt(.set_local, body, .{
            .id = c.varStack.items[info.res_local].inner.local.id,
            .right = body_expr.ir,
        });
        info.branch_no += 1;
        try sema_alias.endBranchTag(c, &info.branch_tag, info.branch_no, body_expr.type, case_created, case_vals, body);
    } else if (case.body_kind == .fallthrough) {
        // nop.
    } else if (case.body_kind == .block) {
        try semaExprCaseBlock(c, info, case);
    } else {
        @panic("unexpected");
    }

    const fallthrough = case.body_kind == .fallthrough;
    if (!fallthrough) {
        // A case without a body shares the body of the next one, so the payloads are kept for the capture of that body.
        info.payloads = .{};
        if (!info.end_reachable and c.block().endReachable) {
            info.end_reachable = true;
        }
    }
    return popCaseBlock(c, info, case, conds, fallthrough);
}

/// Marks the result local as `.dead` while a case is analyzed, so that a jump out of the case does not destruct it.
/// Such a jump leaves before the case sets the local, and a value that an earlier pass of a loop set has moved on.
/// Returns the state that `showResult` puts back.
fn hideResult(c: *cy.Chunk, info: *SwitchInfo) sema.LocalVarType {
    const res_var = &c.varStack.items[info.res_local];
    const saved = res_var.type;
    res_var.type = .dead;
    return saved;
}

fn showResult(c: *cy.Chunk, info: *SwitchInfo, saved: sema.LocalVarType) void {
    c.varStack.items[info.res_local].type = saved;
}

/// Analyzes the block of a case. In a `switch` expression the block gives no value, so it must leave:
/// `case 0 => continue`, or a block that ends in `return`, `break` or `continue`.
fn semaExprCaseBlock(c: *cy.Chunk, info: *SwitchInfo, case: *ast.CaseStmt) !void {
    if (!info.is_expr) {
        return sema_stmt.semaStmts(c, case.body_data.block.slice());
    }
    // The result is not set on this path: a jump out must not destruct it.
    const saved = hideResult(c, info);
    defer showResult(c, info, saved);
    try sema_stmt.semaStmts(c, case.body_data.block.slice());
    if (c.block().endReachable) {
        return c.reportErrorFmt("A case of a `switch` expression gives a value, `case {cond} => {expr}`, or leaves with `return`, `break`, `continue` or a call that does not return, such as `panic`.", &.{}, @ptrCast(case));
    }
}

fn semaChoiceCaseCond(c: *cy.Chunk, info: *SwitchInfo, right_n: *ast.Node, out_payload_t: **cy.Type) !*ir.Expr {
    const choice_t = info.control_t.cast(.choice);
    if (right_n.type() != .dot_lit) {
        const targetTypeName = choice_t.base.name();
        return c.reportErrorFmt("Expected a case of `{}`, written as `.name`.", &.{v(targetTypeName)}, right_n);
    }
    const name = right_n.cast(.dot_lit).as_dot_infer_name();
    const case = choice_t.getCase(name) orelse {
        const targetTypeName = choice_t.base.name();
        return c.reportErrorFmt("`{}` is not a member of `{}`.", &.{v(name), v(targetTypeName)}, right_n);
    };
    if (info.enum_coverage[case.idx]) {
        return c.reportError("This case is already handled.", right_n);
    }
    info.enum_coverage[case.idx] = true;
    info.enum_num_covered += 1;

    const tag_local = try sema_expr.semaLocal(c, info.choice_tag_local, right_n);

    out_payload_t.* = case.payload_t;
    const right = try c.semaConst(case.val, c.sema.i64_t, right_n);
    const res = try sema_expr.semaCompare(c, info.control_n, tag_local, right_n, right, right_n);
    return c.ir.newExpr(.case_cond, c.sema.void_t, right_n, .{
        .body_head = null,
        .expr = res.ir,
    });
}

fn semaCaseCondEnd(c: *cy.Chunk, var_start: usize, cond_local: u32, control_n: *ast.Node, control: sema.ExprResult, right_n: *ast.Node, right: sema.ExprResult) !*ir.Expr {
    const cond_res = try sema_expr.semaCompare(c, control_n, control, right_n, right, right_n);
    return finishCaseCond(c, var_start, cond_local, right_n, cond_res);
}

/// Ends the statement block of a case condition that `pushStmtBlock` began. When the condition declared locals, its
/// result is kept in `cond_local` and the locals end with the condition: they must not outlive it into the next case.
fn finishCaseCond(c: *cy.Chunk, var_start: usize, cond_local: u32, right_n: *ast.Node, res: sema.ExprResult) !*ir.Expr {
    var cond_res = res;
    if (c.varStack.items.len > var_start) {
        _ = try c.ir.pushStmt(.set_local, right_n, .{
            .id = c.varStack.items[cond_local].inner.local.id,
            .right = cond_res.ir,
        });
        try sema_local.popLocals(c, var_start, right_n);
        cond_res = try sema_expr.semaLocal(c, cond_local, right_n);
    }
    const cond_block = c.ir.popStmtBlock();
    return c.ir.newExpr(.case_cond, c.sema.void_t, right_n, .{
        .body_head = cond_block.first,
        .expr = cond_res.ir,
    });
}

fn semaCaseCond(c: *cy.Chunk, info: *SwitchInfo, conds_buf: *std.ArrayList(*ir.Expr), expr_n: *ast.Node, expr: sema.ExprResult, cond: *ast.Node) !void {
    if (false) {
    // if (info.control_t.id() == bt.MetaType) {
        // try c.ir.pushStmtBlock(c.alloc);
        // const var_start = c.varStack.items.len;
        // var right = try c.semaExprSkipSym(cond, .{});
        // if (right.resType == .sym) {
        //     if (right.data.sym.type == .type) {
        //         const static_t = right.data.sym.getStaticType().?;
        //         _ = static_t;
        //         // right = try semaMetaType(c, static_t, cond);
        //         {
        //             return error.TODO;
        //         }
        //     } else {
        //         return error.TODO;
        //     }
        // } else {
        //     return error.TODO;
        // }
        // const cond_expr = try semaCaseCondEnd(c, var_start, expr_n, expr, cond, right);
        // try conds_buf.append(c.alloc, cond_expr);
    } else {
        if (cond.type() == .range) {
            if ((info.control_t.kind() != .int and info.control_t.kind() != .raw) or cy.types.isNameType(info.control_t)) {
                return c.reportError("A range in a `case` only matches an integer.", cond);
            }
            const range = cond.cast(.range);
            if (range.start == null or range.end == null) {
                return c.reportError("Expected a range with a start and an end.", cond);
            }
            // The bounds of an `r64` are its own values: `0xffff_ffff_ffff_ffff` is the largest and `-5` does not fit.
            // A compile-time `int` cannot tell those two apart, and its order is signed.
            const is_r64 = info.control_t.kind() == .raw and info.control_t.cast(.raw).bits == 64;
            const eval_t = if (is_r64) info.control_t else c.sema.eval_int_t;
            const start = try cte.evalCheck(c, range.start.?, eval_t);
            const end = try cte.evalCheck(c, range.end.?, eval_t);

            if (is_r64) {
                const start_u = start.value.asUint();
                const end_u = end.value.asUint();
                if (start_u > end_u) {
                    return c.reportErrorFmt("The range starts at `{}`, after its end `{}`.", &.{v(start_u), v(end_u)}, cond);
                }
            }
            const start_i: i64 = if (is_r64) @bitCast(start.value.asUint()) else start.value.as_eval_int();
            const end_i: i64 = if (is_r64) @bitCast(end.value.asUint()) else end.value.as_eval_int();
            if (!is_r64 and start_i > end_i) {
                return c.reportErrorFmt("The range starts at `{}`, after its end `{}`.", &.{v(start_i), v(end_i)}, cond);
            }
            // A bound that does not fit a narrow control type is an error. Without the check the bound was cut to the
            // width of the type when compared: `case 6..1000` of an `i8` matched as `6..-24` (N-93).
            const bad_start = !rangeBoundFits(info.control_t, start_i);
            if (bad_start or !rangeBoundFits(info.control_t, end_i)) {
                const type_name = try c.sema.allocTypeName(info.control_t);
                defer c.alloc.free(type_name);
                if (bad_start) {
                    return c.reportErrorFmt("The range start `{}` does not fit `{}`.", &.{v(start_i), v(type_name)}, range.start.?);
                }
                return c.reportErrorFmt("The range end `{}` does not fit `{}`.", &.{v(end_i), v(type_name)}, range.end.?);
            }

            // `semaLogicAnd2` declares a local and writes statements. They belong to this condition, as for any other
            // case, and not to the block around the `switch` (N-63).
            try c.ir.pushStmtBlock(c.alloc);
            const var_start = c.varStack.items.len;

            const min = try ct_inline.value(c, start, info.control_t, range.start.?);
            const greater = try sema_expr.sema_bin_expr3(c, expr, expr_n, min, range.start.?, .greater_equal, cond);

            const max = try ct_inline.value(c, end, info.control_t, range.end.?);
            const less = try sema_expr.sema_bin_expr3(c, expr, expr_n, max, range.end.?, .less_equal, cond);

            const cond_res = try sema_expr.semaLogicAnd2(c, range.start.?, greater, range.end.?, less, cond);
            try conds_buf.append(c.alloc, try finishCaseCond(c, var_start, info.cond_local, cond, cond_res));
        } else {
            try c.ir.pushStmtBlock(c.alloc);

            const var_start = c.varStack.items.len;
            const right = try cte.evalTarget(c, cond, info.control_t); 
            defer c.heap.destructValue(right);
            if (right.type != info.control_t) {
                // A case of an enum or an error set must have the type of the control: `case E2.b` for an `E1` would
                // count the wrong case.
                if (cy.types.errSetOf(info.control_t)) |set| {
                    if (!cy.types.isErrorValueType(right.type)) {
                        return sema_lit.reportExpectedType(c, info.control_t, right.type, cond);
                    }
                    const id: u32 = @intCast(right.value.val);
                    if (!set.has(id)) {
                        return cy.sema_err.reportNotInSet(c, info.control_t, c.sema.symbols.items[id], "", cond);
                    }
                } else if (info.control_t.kind() == .enum_t) {
                    return sema_lit.reportExpectedType(c, info.control_t, right.type, cond);
                } else if (cy.types.isNameType(info.control_t) or cy.types.isNameType(right.type)) {
                    // A name does not match a number or a name of the other kind by its id, as with `==` (N-235). An
                    // `error` matches a value of an error set.
                    if (!cy.types.isErrorValueType(info.control_t) or !cy.types.isErrorValueType(right.type)) {
                        return sema_lit.reportExpectedType(c, info.control_t, right.type, cond);
                    }
                }
            }
            const right_ir = if (cy.types.errSetOf(info.control_t) != null)
                try c.semaConst(right.value.val, info.control_t, cond)
            else
                try ct_inline.value(c, right, info.control_t, cond);

            if (info.exhaust_enum) {
                const idx: usize = if (cy.types.errSetOf(info.control_t)) |set|
                    set.indexOf(@intCast(right.value.val)).?
                else
                    @intCast(right.value.asInt());
                if (info.enum_coverage[idx]) {
                    return c.reportError("This case is already handled.", cond);
                }
                info.enum_coverage[idx] = true;
                info.enum_num_covered += 1;
            }

            const eff_control = expr;
            const cond_res = try semaCaseCondEnd(c, var_start, info.cond_local, expr_n, eff_control, cond, right_ir);
            try conds_buf.append(c.alloc, cond_res);
        }
    }
}

/// The most names that an `else` can take and still get the hint of `recordElseNames`. An `else` that takes more names
/// (`case .NotFound` and `else` for `os.Error`) is the usual way to handle a few names of a large set.
pub const max_else_hint_names = 3;

/// Records the `else` of a `switch` on a value of the error set `set`, with the names that no `case` names, for an
/// editor (`refs.HintKind.switch_else`). It is recorded only when it takes `max_else_hint_names` or fewer.
fn recordElseNames(c: *cy.Chunk, info: *SwitchInfo, set: *const cy.types.ErrorSet, else_n: *ast.Node) !void {
    if (!c.compiler.record_refs) return;
    if (set.names.len - info.enum_num_covered > max_else_hint_names) return;
    var names: std.ArrayListUnmanaged([]const u8) = .empty;
    defer names.deinit(c.alloc);
    for (info.enum_coverage, 0..) |covered, i| {
        if (!covered) try names.append(c.alloc, c.sema.symbols.items[set.names[i]]);
    }
    cy.refs.recordSwitchElse(c, else_n, names.items);
}

/// Reports a `switch` on an enum, a choice or a value of an error set that does not handle every case and has no
/// `else`. The report lists the missing cases and carries the edit that adds them after the last case
/// (`missingCasesFix`).
fn reportUnhandledCases(c: *cy.Chunk, info: *SwitchInfo, block: *ast.SwitchBlock) anyerror {
    var names: std.ArrayListUnmanaged([]const u8) = .empty;
    defer names.deinit(c.alloc);
    const set = cy.types.errSetOf(info.control_t);
    for (info.enum_coverage, 0..) |covered, i| {
        if (covered) continue;
        const name = if (set) |set_|
            c.sema.symbols.items[set_.names[i]]
        else if (info.control_t.kind() == .choice)
            info.control_t.cast(.choice).getCaseByIdx(@intCast(i)).head.name()
        else
            info.control_t.cast(.enum_t).getCaseByIdx(@intCast(i)).head.name();
        try names.append(c.alloc, name);
    }

    var w: std.Io.Writer.Allocating = .init(c.alloc);
    defer w.deinit();
    for (names.items, 0..) |name, i| {
        if (i > 0) try w.writer.writeAll(if (i == names.items.len - 1) " and " else ", ");
        if (set != null) {
            try w.writer.print("`error.{s}`", .{name});
        } else {
            try w.writer.print("`.{s}`", .{name});
        }
    }
    const type_name = try c.sema.allocTypeName(info.control_t);
    defer c.alloc.free(type_name);

    var fix_text: std.Io.Writer.Allocating = .init(c.alloc);
    defer fix_text.deinit();
    const fix = try missingCasesFix(c, block, names.items, &fix_text.writer);
    const what: []const u8 = if (set != null) "the error set " else "";
    return c.reportErrorFix("The `switch` on {}`{}` does not handle {}. Add a `case` for each, or an `else`.", &.{
        v(what), v(type_name), v(w.written()),
    }, @ptrCast(block), fix);
}

/// The edit that adds `case .<name>` for each of `names` after the last case of `block`. A new case has the indent of
/// the last one and a body that panics. After a case with an expression body (`case .a => 1`) it is
/// `case .b => panic('TODO')`. There is no edit when the last case is not a plain `case` that starts its line (`#for`,
/// a fallthrough case).
fn missingCasesFix(c: *cy.Chunk, block: *ast.SwitchBlock, names: []const []const u8, w: *std.Io.Writer) !cy.compiler.ReportFix {
    const none: cy.compiler.ReportFix = .{ .pos = cy.NullId, .end_pos = 0, .text = "" };
    if (block.cases.len == 0) return none;
    const last_n = block.cases.ptr[block.cases.len - 1];
    if (last_n.type() != .case_stmt) return none;
    const last = last_n.cast(.case_stmt);
    if (last.body_kind == .fallthrough) return none;

    const src = c.compiler.chunks.items[last_n.src()].src;
    const case_pos = last_n.pos();
    const case_end = last_n.end();
    if (case_pos == cy.NullId or case_pos > case_end or case_end > src.len) return none;
    const line_start = if (std.mem.lastIndexOfScalar(u8, src[0..case_pos], '\n')) |i| i + 1 else 0;
    const indent = src[line_start..case_pos];
    for (indent) |ch| {
        if (ch != ' ' and ch != '\t') return none;
    }
    // After the last line of the case, before its line break.
    const insert_pos = if (std.mem.indexOfScalarPos(u8, src, case_end, '\n')) |i| i else src.len;
    const line_end = if (insert_pos > 0 and src[insert_pos - 1] == '\r') insert_pos - 1 else insert_pos;
    const nl: []const u8 = if (line_end < insert_pos) "\r\n" else "\n";

    // The body of a block case on its own line has the indent of the body of the last case.
    var body_indent: []const u8 = "";
    if (last.body_kind == .block) {
        const first = last.body_data.block.ptr[0];
        const first_pos = first.pos();
        if (first_pos != cy.NullId and first_pos <= src.len) {
            const first_line = if (std.mem.lastIndexOfScalar(u8, src[0..first_pos], '\n')) |i| i + 1 else 0;
            if (first_line > case_pos and std.mem.trim(u8, src[first_line..first_pos], " \t").len == 0) {
                body_indent = src[first_line..first_pos];
            }
        }
    }

    for (names) |name| {
        try w.print("{s}{s}case .{s}", .{ nl, indent, name });
        if (last.body_kind == .expr) {
            try w.writeAll(" => panic('TODO')");
        } else if (body_indent.len > 0) {
            try w.print(":{s}{s}panic('TODO')", .{ nl, body_indent });
        } else {
            try w.print(":{s}{s}    panic('TODO')", .{ nl, indent });
        }
    }
    const title = if (names.len == 1) "Add the missing case" else "Add the missing cases";
    return .{ .pos = @intCast(line_end), .end_pos = @intCast(line_end), .text = w.buffered(), .title = title };
}

/// Whether a range bound of a `case` is a value of the control type: `-128..127` for `i8`, `0..255` for `r8`.
fn rangeBoundFits(t: *cy.Type, val: i64) bool {
    const bits: u32, const signed = switch (t.kind()) {
        .int => .{ t.cast(.int).bits, true },
        .raw => .{ t.cast(.raw).bits, false },
        else => return true,
    };
    if (bits >= 64) return true;
    if (signed) {
        const half = @as(i64, 1) << @intCast(bits - 1);
        return val >= -half and val < half;
    }
    return val >= 0 and val < (@as(i64, 1) << @intCast(bits));
}
