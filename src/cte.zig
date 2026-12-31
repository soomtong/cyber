const std = @import("std");
const cy = @import("cyber.zig");
const bt = cy.types.BuiltinTypes;
const sema = cy.sema;
const sema_access = cy.sema_access;
const sema_assign = cy.sema_assign;
const sema_call = cy.sema_call;
const sema_expr = cy.sema_expr;
const sema_lit = cy.sema_lit;
const sema_local = cy.sema_local;
const sema_resolve = cy.sema_resolve;
const sema_type = cy.sema_type;
const sema_func = cy.sema_func;
const v = cy.fmt.v;
const log = cy.log.scoped(.cte);
const ast = cy.ast;
const ir = cy.ir;
const C = @import("capi.zig");
const Value = cy.Value;
const TypeValue = cy.TypeValue;

const cte = @This();

const EvalStmtResult = struct {
    ret: bool,
    ret_value: Value,
};

pub fn evalFunc(c: *cy.Chunk, func: *cy.Func, args: []const Value, node: *ast.Node) !Value {
    // The function owns the arguments from here: a bound one is destructed with the block, and one not bound yet
    // when the call fails (too deep, N-276) is destructed here.
    var bound: usize = 0;
    errdefer for (args[bound..], bound..) |arg, i| c.heap.destructValue2(func.sig.params()[i].get_type(), arg);
    try sema_resolve.pushInlineEvalFuncContext(c, func, node);
    const ctx = sema_resolve.getResolveContext(c);
    ctx.has_ct_params = true;
    ctx.is_inline_eval = true;
    const start = push_ct_block(c);
    defer {
        pop_ct_block(c, start);
        sema_resolve.popInlineEvalFuncContext(c);
    }

    // Push param arguments.
    const params = func.sig.params();
    const param_nodes = func.decl.?.cast(.funcDecl).params.slice();
    var param_node_idx: usize = 0;
    for (args, 0..) |arg, i| {
        while (param_nodes[param_node_idx].template_param) {
            param_node_idx += 1;
        }
        const param_node = param_nodes[param_node_idx];
        param_node_idx += 1;
        const name = param_node.name_type.as_name();
        try ctx.setCtParam(c.heap, name, params[i].get_type(), arg);
        bound = i + 1;
        try ctx.ct_locals.append(c.alloc, name);
    }

    try cy.compiler.ensureFuncBody(c.compiler, func.decl.?);
    const stmts = func.decl.?.cast(.funcDecl).stmts.slice();
    return evalFuncBody(c, stmts, func.sig.ret, @ptrCast(func.decl.?));
}

pub fn evalFuncBody(c: *cy.Chunk, stmts: []const *ast.Node, ret: *cy.Type, node: *ast.Node) !Value {
    const eval_ctx = EvalContext{ .ret = ret };
    const res = try evalStmts(c, eval_ctx, stmts);
    if (res.ret) {
        return res.ret_value;
    }
    if (ret == c.sema.void_t) {
        return Value.Void;
    } else {
        return c.reportErrorFmt("The body returned no value at compile time.", &.{}, node);
    }
}

fn evalStmts(c: *cy.Chunk, ctx: EvalContext, stmts: []const *ast.Node) !EvalStmtResult {
    // The temporaries of a local's initializer live as long as the block, as at run time: `var xs [&]int = {1, 2}`
    // keeps the vector that `xs` borrows (N-40).
    const block_temps = c.compiler.ct_temps.items.len;
    defer c.compiler.dropCtTemps(block_temps);
    for (stmts) |stmt| {
        // The temporaries that a statement keeps for the borrows into them end with it (N-36).
        const temps = c.compiler.ct_temps.items.len;
        defer if (stmt.type() != .var_decl) c.compiler.dropCtTemps(temps);
        const res = try evalStmt(c, ctx, stmt);
        if (res.ret) {
            return res;
        }
    }
    return .{
        .ret = false,
        .ret_value = undefined,
    };
}

const EvalContext = struct {
    ret: *cy.Type,
};

pub fn localDecl(c: *cy.Chunk, node: *ast.VarDecl) !void {
    if (node.name.type() == .void_lit) {
        // `_ = f()` evaluates the value and drops it.
        const val = try cte.eval(c, node.right);
        c.heap.destructValue(val);
        return;
    }
    const name = node.name.cast(.ident).name.slice();
    // `#var x i32 = 1` takes the declared type, like `var x i32 = 1`.
    const init = if (node.typeSpec) |type_spec|
        try cte.evalCheck(c, node.right, try cte.eval_type2(c, false, type_spec))
    else
        try cte.eval(c, node.right);
    if (node.typeSpec == null and init.type.id() == bt.Void) {
        const ctx = sema_resolve.getResolveContext(c);
        if (ctx.type != .func or cy.compiler.ownerInstance(ctx.data.func) == null) {
            return sema_local.reportNoValue(c, name, node.right);
        }
    }
    try localDecl2(c, name, init.type, init.value, @ptrCast(node));
}

pub fn localDecl2(c: *cy.Chunk, name: []const u8, val_t: *cy.Type, val: Value, node: *ast.Node) !void {
    const ctx = sema_resolve.getResolveContext(c);
    if (ctx.hasCtParam(name)) {
        return c.reportErrorFmt("The compile-time variable `{}` is already declared.", &.{v(name)}, node);
    }    
    try ctx.initCtVar2(c.alloc, name, val_t, val);
    try ctx.ct_locals.append(c.alloc, name);
}

pub fn switchStmt(c: *cy.Chunk, switch_stmt: *ast.SwitchBlock, req_ct_case: bool, cb: EvalCaseFn, data: ?*anyopaque, opt_target: ?*cy.Type) !void {
    const control = try cte.eval(c, switch_stmt.expr);
    defer c.heap.destructValue(control);

    if (control.type.kind() == .choice) {
        const choice_t = control.type.cast(.choice);
        const tag = control.value.asPtr(*cy.heap.Object).getValue(0).asInt();

        for (switch_stmt.cases.slice()) |ct_case| {
            var case: *ast.CaseStmt = undefined;
            if (req_ct_case) {
                if (ct_case.type() != .ct_stmt) {
                    return c.reportErrorFmt("Expected a compile-time `case`.", &.{}, ct_case);
                }
                case = ct_case.cast(.ct_stmt).child.cast(.case_stmt);
            } else {
                if (ct_case.type() == .case_stmt) {
                    case = ct_case.cast(.case_stmt);
                } else {
                    const ct_stmt = ct_case.cast(.ct_stmt);
                    if (ct_stmt.child.type() == .for_iter_stmt) {
                        return c.reportError("TODO", @ptrCast(switch_stmt));
                    }
                    case = ct_case.cast(.ct_stmt).child.cast(.case_stmt);
                }
            }

            switch (case.kind) {
                .else_ =>{
                    const local_start = push_ct_block(c);

                    try cb(c, case, data, opt_target);

                    pop_ct_block(c, local_start);
                    return;
                },
                .case => {
                    for (case.data.case.conds.slice()) |cond| {
                        if (cond.type() != .dot_lit) {
                            const targetTypeName = choice_t.base.name();
                            return c.reportErrorFmt("Expected a case of `{}`, written as `.name`.", &.{v(targetTypeName)}, @ptrCast(cond));
                        }
                        const case_name = cond.cast(.dot_lit).as_dot_infer_name();
                        const choice_case = choice_t.getCase(case_name) orelse {
                            return c.reportErrorFmt("Expected a valid case.", &.{}, @ptrCast(cond));
                        };
                        if (tag == choice_case.val) {
                            const local_start = push_ct_block(c);

                            if (case.data.case.capture) |capture| {
                                if (capture.type() != .ident) {
                                    return c.reportErrorFmt("Expected a variable name.", &.{}, @ptrCast(capture));
                                }
                                const capturev = try c.heap.unwrapChoice(control.type, control.value, case_name);
                                try localDecl2(c, capture.as_name(), choice_case.payload_t, capturev, capture);
                            }

                            try cb(c, case, data, opt_target);

                            pop_ct_block(c, local_start);
                            return;
                        }
                    }
                },
            }
        }
    } else {
        for (switch_stmt.cases.slice(), 0..) |case_n, i| {
            if (case_n.type() == .ct_stmt) {
                const ct_stmt = case_n.cast(.ct_stmt);
                if (ct_stmt.child.type() == .for_iter_stmt) {
                    const for_stmt = ct_stmt.child.cast(.for_iter_stmt);
                    if (for_stmt.stmts.len != 1) {
                        return c.reportError("Expected one `case` statement.", case_n);
                    }
                    if (for_stmt.stmts.ptr[0].type() != .case_stmt) {
                        return c.reportError("Expected one `case` statement.", case_n);
                    }
                    const for_case = for_stmt.stmts.ptr[0].cast(.case_stmt);

                    const iter_n = for_stmt.iterable;
                    const iterable = try cte.eval(c, iter_n);
                    defer c.heap.destructValue(iterable);

                    // Obtain iterator.
                    const iterator_sym = try c.accessResolvedSymOrFail(iterable.type, "iterator", iter_n);
                    var func_sym = try sema_call.requireFuncSym(c, iterator_sym, iter_n);
                    var iter = try cte.callFuncSymRec(c, func_sym, iter_n, sema.ExprResult.initCtValue(iterable), &.{}, iter_n);
                    defer c.heap.destructValue(iter);

                    // while iter.next()
                    const next_sym = try c.accessResolvedSymOrFail(iterable.type, "next", iter_n);
                    func_sym = try sema_call.requireFuncSym(c, next_sym, iter_n);
                    const borrow_t = try sema.getBorrowType(c, iter.type);
                    var iter_borrow: TypeValue = undefined;
                    if (iter.type.is_cte_boxed()) {
                        iter_borrow = TypeValue.init(borrow_t, iter.value);
                    } else {
                        iter_borrow = TypeValue.init(borrow_t, Value.initPtr(&iter.value));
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
                        // The case is analyzed again with another value, as in a new ct block. What an overloaded
                        // call picked in the last iteration is therefore not kept (`sema_func.OverloadPickKey`).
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

                        const cond = for_case.data.case.conds.ptr[0];
                        const cond_v = try evalCheck(c, cond, control.type);
                        defer c.heap.destructValue(cond_v);

                        if (try evalCompare(c, control.type, control.value, cond_v.value, cond)) {
                            try evalCase(c, for_case, null, cb, data, opt_target);
                            return;
                        }
                    }
                    continue;
                }
            }
            var case = try getCaseStmt(c, case_n, req_ct_case);
            switch (case.kind) {
                .else_ =>{
                    const local_start = push_ct_block(c);

                    try cb(c, case, data, opt_target);

                    pop_ct_block(c, local_start);
                    return;
                },
                .case => {
                    for (case.data.case.conds.slice()) |cond| {
                        var exp: cy.Value = undefined;
                        if (control.type.kind() == .enum_t) {
                            const enum_t = control.type.cast(.enum_t);
                            if (cond.type() != .dot_lit) {
                                const targetTypeName = enum_t.base.name();
                                return c.reportErrorFmt("Expected a case of `{}`, written as `.name`.", &.{v(targetTypeName)}, @ptrCast(cond));
                            }

                            const case_name = cond.cast(.dot_lit).as_dot_infer_name();
                            const enum_case = enum_t.getCase(case_name) orelse {
                                return c.reportErrorFmt("Expected a valid case.", &.{}, @ptrCast(cond));
                            };
                            exp = Value.initInt(@intCast(enum_case.val));
                        } else {
                            const condv = try evalCheck(c, cond, control.type);
                            exp = condv.value;
                        }
                        defer c.heap.destructValue2(control.type, exp);
                        if (try evalCompare(c, control.type, exp, control.value, cond)) {
                            if (case.body_kind == .fallthrough) {
                                for (switch_stmt.cases.slice()[i+1..]) |stmt| {
                                    case = try getCaseStmt(c, stmt, req_ct_case);
                                    if (case.body_kind == .fallthrough) {
                                        continue;
                                    }
                                    if (case.kind == .case) {
                                        try evalCase(c, case, null, cb, data, opt_target);
                                        return;
                                    } else {
                                        return c.reportErrorFmt("TODO: {}", &.{v(case.kind)}, cond);
                                    }
                                    return;
                                }
                            }
                            try evalCase(c, case, null, cb, data, opt_target);
                            return;
                        }
                    }
                },
            }
        }
    }
}

const EvalCaseFn = *const fn(*cy.Chunk, *ast.CaseStmt, ?*anyopaque, ?*cy.Type) anyerror!void;

fn evalCase(c: *cy.Chunk, case: *ast.CaseStmt, captured_opt: ?cy.TypeValue, cb: EvalCaseFn, data: ?*anyopaque, opt_target: ?*cy.Type) !void {
    const local_start = push_ct_block(c);

    if (captured_opt) |captured| {
        const capture_n = case.data.case.capture.?;
        try localDecl2(c, capture_n.as_name(), captured.type, captured.value, capture_n);
    }

    try cb(c, case, data, opt_target);

    pop_ct_block(c, local_start);
}

fn getCaseStmt(c: *cy.Chunk, stmt: *ast.Node, req_ct_case: bool) !*ast.CaseStmt { 
    if (req_ct_case) {
        if (stmt.type() != .ct_stmt) {
            return c.reportErrorFmt("Expected a compile-time `case`.", &.{}, stmt);
        }
        return stmt.cast(.ct_stmt).child.cast(.case_stmt);
    } else {
        if (stmt.type() == .case_stmt) {
            return stmt.cast(.case_stmt);
        } else {
            return stmt.cast(.ct_stmt).child.cast(.case_stmt);
        }
    }
}

/// `cb` evaluates the body of one iteration and returns whether the loop goes on.
pub fn forRangeStmt(c: *cy.Chunk, node: *ast.ForRangeStmt, cb: *const fn(*cy.Chunk, *ast.ForRangeStmt, ?*anyopaque) anyerror!bool, data: ?*anyopaque) !void {
    const start = try cte.evalTarget(c, node.start, c.sema.i64_t);
    if (start.type.kind() != .int) {
        return c.reportErrorFmt("Expected an integer.", &.{}, node.start);
    }
    const end = try cte.evalCheck(c, node.end, start.type);
    var step: i64 = 1;
    if (node.step) |step_n| {
        const step_v = try cte.evalCheck(c, step_n, start.type);
        step = step_v.value.asInt();
        if (step < 1) {
            return c.reportErrorFmt("Expected a step of 1 or more, found {}.", &.{v(step)}, step_n);
        }
    }
    const end_i = end.value.asInt();
    var i = start.value.asInt();

    while (if (node.increment)
        (if (node.end_inclusive) i <= end_i else i < end_i)
    else
        (if (node.end_inclusive) i >= end_i else i > end_i)) {
        // Each iteration analyzes its nodes anew, like `ct_inline.pushCtBlock`.
        try sema_resolve.countInlineEvalStep(c, @ptrCast(node));
        c.ct_block_gen +%= 1;
        const local_start = push_ct_block(c);

        if (node.each) |each| {
            const each_name = each.as_name();
            try localDecl2(c, each_name, start.type, Value.initInt(i), each);
        }

        const more = try cb(c, node, data);

        pop_ct_block(c, local_start);
        if (!more) break;

        // Stops before the counter would pass the end, so it never overflows.
        const rest: u64 = if (node.increment) @bitCast(end_i -% i) else @bitCast(i -% end_i);
        const step_u: u64 = @intCast(step);
        if (if (node.end_inclusive) step_u > rest else step_u >= rest) break;
        i = if (node.increment) i + step else i - step;
    }
}

pub fn push_ct_block(c: *cy.Chunk) usize {
    const cx = sema_resolve.getResolveContext(c);
    return cx.pushCtBlock();
}

pub fn pop_ct_block(c: *cy.Chunk, local_start: usize) void {
    const cx = sema_resolve.getResolveContext(c);
    cx.popCtBlock(c, local_start);
}

fn forRangeInner(c: *cy.Chunk, for_range: *ast.ForRangeStmt, data: ?*anyopaque) anyerror!bool {
    const ctx: *EvalContextAndResult = @ptrCast(@alignCast(data));
    ctx.res = try evalStmts(c, ctx.ctx, for_range.stmts);
    // A `return` ends the loop: later iterations would replace its value.
    return !ctx.res.ret;
}

fn switchCaseInner(c: *cy.Chunk, case_stmt: *ast.CaseStmt, data: ?*anyopaque, opt_target: ?*cy.Type) anyerror!void {
    _ = opt_target;
    const ctx: *EvalContextAndResult = @ptrCast(@alignCast(data));
    if (case_stmt.body_kind != .block) {
        return c.reportErrorFmt("Unsupported", &.{}, @ptrCast(case_stmt));
    }
    ctx.res = try evalStmts(c, ctx.ctx, case_stmt.body_data.block.slice());
}

fn switchExprCaseInner(c: *cy.Chunk, case_stmt: *ast.CaseStmt, data: ?*anyopaque, opt_target: ?*cy.Type) anyerror!void {
    const ctx: *EvalContextAndResult = @ptrCast(@alignCast(data));
    if (case_stmt.body_kind != .expr) {
        return c.reportErrorFmt("Unsupported", &.{}, @ptrCast(case_stmt));
    }
    var res: cy.TypeValue = undefined;
    if (opt_target) |target_t| {
        res = try evalTarget(c, case_stmt.body_data.expr, target_t);
    } else {
        res = try eval(c, case_stmt.body_data.expr);
    }
    ctx.res.ret = true;
    ctx.res.ret_value = res.value;
    ctx.ctx.ret = res.type;
}

const EvalContextAndResult = struct {
    ctx: EvalContext,
    res: EvalStmtResult,
};

const RecOp = struct {
    node: *ast.Node,
    left: *ast.Node,
    op: ast.BinaryExprOp,
};

/// The right side of an assignment: a node, or a value that a `multi_stmt` evaluated before its stores.
const AssignRight = union(enum) {
    node: *ast.Node,
    /// Owned by the assignment, which stores or destroys it.
    value: struct { tval: TypeValue, node: *ast.Node },
};

/// Evaluates the right side of an assignment and checks it against the destination type.
/// For a compound assignment (`+=` etc.) the right side is `left op right`, same as sema does for the runtime path.
/// A value already evaluated is taken out of `right`.
fn eval_assign_right(c: *cy.Chunk, right: *AssignRight, rec_op_opt: ?RecOp, target_t: *cy.Type) !TypeValue {
    switch (right.*) {
        .node => {},
        .value => |pre| {
            right.* = .{ .node = pre.node };
            return fitAssignValue(c, pre.tval, target_t, pre.node);
        },
    }
    const rec_op = rec_op_opt orelse {
        return evalCheck(c, right.node, target_t);
    };
    const res = try eval_bin_expr(c, null, rec_op.left, rec_op.op, right.node, rec_op.node);
    return fitAssignValue(c, res, target_t, rec_op.node);
}

/// Takes `res` and gives it as a value of `target_t`.
fn fitAssignValue(c: *cy.Chunk, res: TypeValue, target_t: *cy.Type, node: *ast.Node) !TypeValue {
    if (res.type.id() == target_t.id()) {
        return res;
    }
    defer c.heap.destructValue(res);
    if (try evalFitNumber(c, res, target_t, node)) |new| {
        return TypeValue.init(target_t, new);
    }
    const exp_name = try c.sema.allocTypeName(target_t);
    defer c.alloc.free(exp_name);
    const act_name = try c.sema.allocTypeName(res.type);
    defer c.alloc.free(act_name);
    var hint_buf: [512]u8 = undefined;
    const hint = cy.sema_hint.redeclaredTypeHint(target_t, res.type, .expected_found, &hint_buf);
    return c.reportErrorFmt("Expected type `{}`, found `{}`.{}", &.{v(exp_name), v(act_name), v(hint)}, node);
}

/// Checks a compile-time vector index and returns the element address.
fn ct_vector_elem_ptr(c: *cy.Chunk, ct_var: *sema_resolve.CtParam, vector_t: *cy.types.Vector, idx_n: *ast.Node) ![*]u8 {
    return ct_vector_elem_ptr2(c, ct_var.value.asPtr([*]u8), vector_t, idx_n);
}

fn ct_vector_elem_ptr2(c: *cy.Chunk, elems: [*]u8, vector_t: *cy.types.Vector, idx_n: *ast.Node) ![*]u8 {
    const idx_val = try evalCheck(c, idx_n, c.sema.i64_t);
    const idx = idx_val.value.asInt();
    if (idx < 0 or idx >= vector_t.n) {
        return c.reportErrorFmt("The index `{}` is out of bounds. It must be in the range `0..{}`.", &.{v(idx), v(vector_t.n)}, idx_n);
    }
    return elems + @as(usize, @intCast(idx))*vector_t.elem_t.size();
}

/// The bytes that a reference value points to. A compile-time `Ptr[T]` points into the memory of the compiler, which is
/// the host's memory, and a script can make one from an integer (`as[Ptr[T]] 4096`) or with pointer arithmetic. It is
/// therefore read or written only when it is `trusted`: a compile-time host function made it
/// (`EvalBuffer.@index_addr`, bounds checked) (N-41).
fn ctRefBytes(c: *cy.Chunk, ref: TypeValue, trusted: bool, node: *ast.Node) ![*]u8 {
    if (ref.type.isPointer() and !trusted) {
        const name = try c.sema.allocTypeName(ref.type);
        defer c.alloc.free(name);
        return c.reportErrorFmt("Cannot dereference `{}` at compile time.", &.{v(name)}, node);
    }
    if (ref.value.ptr == null) {
        return c.reportErrorFmt("Cannot dereference a null reference at compile time.", &.{}, node);
    }
    return ref.value.asBytes();
}

/// The address of the element of a span at the index `idx_n`. An index out of bounds is a compile error, where
/// `Span.@index_addr` panics with 'Out of bounds.' at run time.
fn ctSpanElemPtr(c: *cy.Chunk, span: TypeValue, idx_n: *ast.Node) ![*]u8 {
    const struct_t = span.type.cast(.struct_t);
    const elem_t = struct_t.fields()[0].type.getRefLikeChild().?;
    const bytes = span.value.asPtr([*]u8);
    const base_f = try getStructField(c, struct_t, "base", idx_n);
    const len_f = try getStructField(c, struct_t, "length", idx_n);
    const base: [*]u8 = @as(*const [*]u8, @ptrCast(@alignCast(bytes + base_f.offset))).*;
    const len = @as(*const i64, @ptrCast(@alignCast(bytes + len_f.offset))).*;
    const idx_val = try evalCheck(c, idx_n, c.sema.i64_t);
    const idx = idx_val.value.asInt();
    if (idx < 0 or idx >= len) {
        return c.reportErrorFmt("The index `{}` is out of bounds. It must be in the range `0..{}`.", &.{v(idx), v(len)}, idx_n);
    }
    // A script can write the fields of a span (`{base: &n, length: 100}`). The elements are therefore read only from a
    // vector that the evaluation holds: the elements of a span literal (`initSpanLit`) or another temporary vector.
    const elem_size = elem_t.size();
    const byte_len = std.math.mul(usize, @as(usize, @intCast(len)), elem_size) catch std.math.maxInt(usize);
    if (!ctTempHolds(c, base, byte_len)) {
        return c.reportErrorFmt("A span can be indexed at compile time only when it views the elements of a span literal.", &.{}, idx_n);
    }
    return base + @as(usize, @intCast(idx)) * elem_size;
}

/// Whether `len` bytes from `ptr` lie in a temporary vector of `Compiler.ct_temps`.
fn ctTempHolds(c: *cy.Chunk, ptr: [*]u8, len: usize) bool {
    const start = @intFromPtr(ptr);
    for (c.compiler.ct_temps.items) |tv| {
        if (tv.type.kind() != .vector) continue;
        const vec_start = @intFromPtr(tv.value.asPtr([*]u8));
        const vec_end = vec_start + tv.type.size();
        if (start >= vec_start and start <= vec_end and len <= vec_end - start) return true;
    }
    return false;
}

fn eval_assign(c: *cy.Chunk, left_n: *ast.Node, right_in: AssignRight, op_opt: ?ast.BinaryExprOp, node: *ast.Node) !void {
    const rec_op: ?RecOp = if (op_opt) |op| .{ .left = left_n, .op = op, .node = node } else null;
    var rhs = right_in;
    errdefer switch (rhs) {
        .node => {},
        .value => |pre| c.heap.destructValue(pre.tval),
    };
    // A parameter is a variable as at run time: `x = x + 1`, `v[i] = 0`.
    const root_n = if (left_n.type() == .index_expr) left_n.cast(.index_expr).left else left_n;
    if (funcParamSlot(c, root_n)) |param| {
        param.* = sema_resolve.CtParam.initVar(.init(param.getType(), param.value));
    }
    switch (left_n.type()) {
        .ident => {
            const name = left_n.as_name();
            const left = try sema_local.lookupStaticIdent(c, name, left_n) orelse {
                return reportMissingSymbol(c, name, left_n);
            };
            switch (left) {
                .capture,
                .local => {
                    @panic("Unexpected.");
                },
                .ct_var => |ct_var| {
                    const var_t = ct_var.getType();
                    const right = try eval_assign_right(c, &rhs, rec_op, var_t);
                    // The right side can declare compile-time names (`x = switch c: case .a |v| => v`), which can
                    // move the slots, so the variable is looked up again.
                    const slot = sema_resolve.getResolveContext(c).ct_params.get(name).?;
                    if (var_t.is_cte_boxed() and slot.isVar()) {
                        // The new value takes the place of the old one, so a borrow of the local (`r := &p`) sees
                        // it, as at run time (N-40).
                        const dst = slot.value.asPtr([*]u8);
                        c.heap.destructValueAt(var_t, dst);
                        c.heap.moveValueTo(var_t, dst, right.value);
                    } else {
                        c.heap.destructValue2(var_t, slot.value);
                        slot.* = sema_resolve.CtParam.initVar(right);
                    }
                },
                else => {
                    return c.reportErrorFmt("Unsupported {}", &.{v(@tagName(left))}, left_n);
                },
            }
        },
        .deref => {
            const deref = left_n.cast(.deref);
            const rec = try eval(c, deref.left);
            defer c.heap.destructValue(rec);

            const child_t = rec.type.getRefLikeChild() orelse {
                return c.reportError("Expected a reference type.", left_n);
            };
            const dst = try ctRefBytes(c, rec, false, left_n);
            const right = try eval_assign_right(c, &rhs, rec_op, child_t);

            c.heap.destructValueAt(child_t, dst);
            c.heap.moveValueTo(child_t, dst, right.value);
        },
        .index_expr => {
            const index_expr = left_n.cast(.index_expr);

            const rec = try evalExprInfer(c, index_expr.left);
            defer deinitExpr(c, rec);

            switch (rec.kind) {
                .ct_var => {
                    const rec_t = rec.data.ct_var.getType();
                    if (rec_t.kind() == .vector) {
                        const vector_t = rec_t.cast(.vector);
                        const dst = try ct_vector_elem_ptr(c, rec.data.ct_var, vector_t, index_expr.args.ptr[0]);

                        const right = try eval_assign_right(c, &rhs, rec_op, vector_t.elem_t);

                        c.heap.destructValueAt(vector_t.elem_t, dst);
                        c.heap.moveValueTo(vector_t.elem_t, dst, right.value);
                    } else {
                        return c.reportErrorFmt("Unsupported {}", &.{v(rec_t.name())}, index_expr.left);
                    }
                },
                else => {
                    return c.reportErrorFmt("Unsupported {}", &.{v(rec.kind)}, index_expr.left);
                }
            }
        },
        else => {
            return c.reportErrorFmt("Unsupported {}.", &.{v(left_n.type())}, left_n);
        },
    }
}

/// Evaluates `a, b = b, a + b` or `a, b := 0, 1`, like `sema_assign.semaMultiStmt`. Every right side that is not a
/// literal is evaluated, from left to right, before the first store. A literal is evaluated at its store, so that it
/// takes the type of its target.
fn evalMultiStmt(c: *cy.Chunk, multi: *ast.MultiStmt) !void {
    const vals = try c.alloc.alloc(?TypeValue, multi.stmts.len);
    defer c.alloc.free(vals);
    @memset(vals, null);
    defer for (vals) |opt| {
        if (opt) |val| c.heap.destructValue(val);
    };
    for (multi.stmts, 0..) |stmt, i| {
        const right = if (multi.decl) stmt.cast(.var_decl).right else stmt.cast(.assign_stmt).right;
        if (sema_assign.isLiteralOperand(right)) continue;
        vals[i] = try cte.eval(c, right);
    }
    for (multi.stmts, 0..) |stmt, i| {
        const pre = vals[i];
        vals[i] = null;
        if (multi.decl) {
            const decl = stmt.cast(.var_decl);
            const init = pre orelse try cte.eval(c, decl.right);
            errdefer c.heap.destructValue(init);
            try localDecl2(c, decl.name.cast(.ident).name.slice(), init.type, init.value, stmt);
        } else {
            const assign = stmt.cast(.assign_stmt);
            const right: AssignRight = if (pre) |val| .{ .value = .{ .tval = val, .node = assign.right } } else .{ .node = assign.right };
            try eval_assign(c, assign.left, right, null, stmt);
        }
    }
}

fn evalStmt(c: *cy.Chunk, ctx: EvalContext, stmt: *ast.Node) !EvalStmtResult {
    log.tracev("evalStmt {}", .{stmt.type()});
    switch (stmt.type()) {
        .op_assign_stmt => {
            const assign_stmt = stmt.cast(.op_assign_stmt);
            try eval_assign(c, assign_stmt.left, .{ .node = assign_stmt.right }, assign_stmt.op, stmt);
        },
        .assign_stmt => {
            const assign_stmt = stmt.cast(.assign_stmt);
            try eval_assign(c, assign_stmt.left, .{ .node = assign_stmt.right }, null, stmt);
        },
        .var_decl => {
            try cte.localDecl(c, stmt.cast(.var_decl));
        },
        .const_decl => {
            // A local `const` is a local of the evaluation. The function compiled for runtime checks that it does
            // not change.
            const decl = stmt.cast(.const_decl);
            const init = if (decl.type) |type_n| try cte.evalCheck(c, decl.right.?, try cte.eval_type2(c, true, type_n)) else try cte.eval(c, decl.right.?);
            errdefer c.heap.destructValue(init);
            try localDecl2(c, decl.name.as_name(), init.type, init.value, stmt);
        },
        .multi_stmt => {
            try evalMultiStmt(c, stmt.cast(.multi_stmt));
        },
        .for_range_stmt => {
            var mut_ctx = EvalContextAndResult{ .ctx = ctx, .res = .{ .ret = false, .ret_value = undefined } };
            try forRangeStmt(c, stmt.cast(.for_range_stmt), forRangeInner, &mut_ctx);
            return mut_ctx.res;
        },
        .switch_stmt => {
            var mut_ctx = EvalContextAndResult{ .ctx = ctx, .res = .{ .ret = false, .ret_value = undefined } };
            try switchStmt(c, stmt.cast(.switch_stmt), false, switchCaseInner, &mut_ctx, null);
            return mut_ctx.res;
        },
        .if_stmt => {
            const if_stmt = stmt.cast(.if_stmt);
            var cond_res = try cte.evalCheck(c, if_stmt.cond, c.sema.bool_t);
            if (cond_res.value.asBool()) {
                // const start = try sema_resolve.getResolveContext(c).pushCtBlock(c, @ptrCast(if_stmt));
                return evalStmts(c, ctx, if_stmt.stmts);
                // try sema_resolve.getResolveContext(c).popCtBlock(c, start);
            } else {
                for (if_stmt.else_blocks) |block_| {
                    var block = block_;
                    if (block.type() == .ct_stmt) {
                        block = block.cast(.ct_stmt).child;
                    }
                    if (block.type() == .elseif_block) {
                        const elseif_block = block.cast(.elseif_block);
                        if (elseif_block.unwrap) |unwrap| {
                            return c.reportError("An `else` with a capture is not supported in a compile-time function.", unwrap);
                        }
                        cond_res = try cte.evalCheck(c, elseif_block.cond, c.sema.bool_t);
                        if (cond_res.value.asBool()) {
                            return evalStmts(c, ctx, elseif_block.stmts);
                        }
                    } else if (block.type() == .else_block) {
                        const else_block = block.cast(.else_block);
                        return evalStmts(c, ctx, else_block.stmts);
                    } else {
                        return c.reportErrorFmt("Unsupported: {}", &.{v(block.type())}, block);
                    }
                }
            }
        },
        .returnExprStmt => {
            const return_stmt = stmt.cast(.returnExprStmt);
            const res = try evalCheck(c, return_stmt.child, ctx.ret);
            return .{
                .ret = true,
                .ret_value = res.value,
            };
        },
        .exprStmt => {
            const expr_stmt = stmt.cast(.exprStmt);
            const res = try eval(c, expr_stmt.child);
            defer c.heap.destructValue(res);
        },
        .ct_stmt => {
            const ct_stmt = stmt.cast(.ct_stmt);
            return evalStmt(c, ctx, ct_stmt.child);
        },
        .passStmt => {},
        else => {
            return c.reportErrorFmt("Inline eval: Unsupported {}.", &.{v(stmt.type())}, stmt);
        }
    }
    return .{
        .ret = false,
        .ret_value = undefined,
    };
}

pub fn eval(c: *cy.Chunk, node: *ast.Node) anyerror!TypeValue {
    const res = try evalExpr(c, node, ExprCstr.initInfer());
    return exprToValue(c, res, node);
}

/// Evaluates the operand of a type operator that also takes values (`^T`, `!T`, `E!T`). It is evaluated like `eval`,
/// but a function named like a builtin type names the type, as in other type positions (N-23).
fn evalTypeOperand(c: *cy.Chunk, node: *ast.Node) anyerror!TypeValue {
    var res = try evalExpr(c, node, ExprCstr.initInfer());
    if (try builtinTypeOverFunc(c, res, node)) |type_| {
        res = Expr.initSym(&type_.sym().head);
    }
    return exprToValue(c, res, node);
}

pub fn evalTarget(c: *cy.Chunk, node: *ast.Node, target_t: ?*cy.Type) anyerror!TypeValue {
    const res = try evalExpr(c, node, ExprCstr.initTarget(target_t));
    return exprToValue(c, res, node);
}

pub fn evalHint(c: *cy.Chunk, node: *ast.Node, target_t: *cy.Type) anyerror!TypeValue {
    const res = try evalExpr(c, node, ExprCstr.initHint(target_t));
    return exprToValue(c, res, node);
}

pub fn evalCheck(c: *cy.Chunk, node: *ast.Node, target_t: *cy.Type) anyerror!TypeValue {
    const res = try evalExpr(c, node, ExprCstr.init_check(target_t));
    return exprToValue(c, res, node);
}

pub fn eval_check_template(c: *cy.Chunk, node: *ast.Node, template: *cy.sym.Template) anyerror!TypeValue {
    const expr = try evalExpr(c, node, ExprCstr.initInfer());
    const value = try exprToValue(c, expr, node);
    if (!value.type.isInstanceOf(template)) {
        const type_name = try c.sema.allocTypeName(value.type);
        defer c.alloc.free(type_name);
        return c.reportErrorFmt("Expected an instance of the template `{}`, found `{}`.", &.{v(template.head.name()), v(type_name)}, node);
    }
    return value;
}

pub fn evalCompare(c: *cy.Chunk, type_: *cy.Type, a: Value, b: Value, node: *ast.Node) !bool { 
    switch (type_.id()) {
        bt.EvalStr => {
            return std.mem.eql(u8, a.as_eval_str(), b.as_eval_str());
        },
        bt.Type => {
            const a_t = a.asPtr(*cy.Type);
            const b_t = b.asPtr(*cy.Type);
            return a_t == b_t;
        },
        // The payload of a `?str` (N-283).
        bt.Str => {
            return std.mem.eql(u8, ctStrBytes(TypeValue.init(type_, a)), ctStrBytes(TypeValue.init(type_, b)));
        },
        bt.EvalInt,
        bt.R64,
        bt.I64 => {
            return a.val == b.val;
        },
        bt.R32,
        bt.I32 => {
            return a.u32 == b.u32;
        },
        bt.R16,
        bt.I16 => {
            return a.u16 == b.u16;
        },
        bt.Bool,
        bt.R8,
        bt.I8 => {
            return a.byte == b.byte;
        },
        bt.F64 => {
            return a.asF64() == b.asF64();
        },
        bt.F32 => {
            return a.asF32() == b.asF32();
        },
        else => {
            switch (type_.kind()) {
                .enum_t => {
                    return a.val == b.val;
                },
                // A distinct raw type: `symbol`, `error`.
                .raw => {
                    return a.as_raw_lit(type_.cast(.raw).bits) == b.as_raw_lit(type_.cast(.raw).bits);
                },
                // `p.z == none`, `p.z == 5` (N-283): equal when both are `none`, or both hold equal payloads.
                .option => {
                    const option_t = type_.cast(.option);
                    const a_v = try c.heap.unwrap_option_or(option_t, a);
                    defer if (a_v) |val| c.heap.destructValue2(option_t.child_t, val);
                    const b_v = try c.heap.unwrap_option_or(option_t, b);
                    defer if (b_v) |val| c.heap.destructValue2(option_t.child_t, val);
                    if (a_v == null or b_v == null) return a_v == null and b_v == null;
                    return evalCompare(c, option_t.child_t, a_v.?, b_v.?, node);
                },
                else => {
                    const name = try c.sema.allocTypeName(type_);
                    defer c.alloc.free(name);
                    return c.reportErrorFmt("Unsupported {}.", &.{v(name)}, node);
                },
            }
        },
    }
}

/// Calls a symbol at compile time. The value of a choice case, `Shape.mid(7)`, is made here, since `callSym` builds
/// its runtime initializer.
fn callSymCt(c: *cy.Chunk, sym: *cy.Sym, sym_node: *ast.Node, args: []*ast.Node, node: *ast.Node) !Expr {
    if (sym.type == .choice_case) {
        const case = sym.cast(.choice_case);
        if (case.payload_t == c.sema.void_t) {
            return c.reportErrorFmt("This choice case has no payload. Write it without `(...)`.", &.{}, sym_node);
        }
        if (args.len != 1) {
            return c.reportErrorFmt("A case with a payload takes one argument, found {}.", &.{v(args.len)}, sym_node);
        }
        try sema_local.referenceSym(c, sym, sym_node);
        const payload = try evalCheck(c, args[0], case.payload_t);
        const value = try c.heap.newChoice(case.type, case.head.name(), payload.value);
        return Expr.initValue(TypeValue.init(case.type, value));
    }
    if (sym.type == .union_case) {
        return c.reportErrorFmt("A `cunion` value cannot be made at compile time.", &.{}, node);
    }
    if (sym.type == .userVar or sym.type == .hostVar) {
        // A call through a variable runs at run time: `const X = gf(1)` for `global gf fn(int) -> int`.
        return c.reportErrorFmt("Expected a compile-time value.", &.{}, node);
    }
    const res = try sema_call.callSym(c, sym, sym_node, args, true, node);
    if (res.resType != .ct_value) {
        return c.reportErrorFmt("Expected a compile-time value.", &.{}, node);
    }
    return Expr.initValue(res.data.ct_value);
}

/// The slot of the parameter that `node` names, of the function that is evaluated at compile time. Null when `node`
/// names no parameter, or one that holds a type or a function symbol. Null for template and `#for` parameters too.
fn funcParamSlot(c: *cy.Chunk, node: *ast.Node) ?*sema_resolve.CtParam {
    if (node.type() != .ident) return null;
    const ctx = sema_resolve.getResolveContext(c);
    if (!ctx.is_inline_eval or ctx.type != .func) return null;
    const name = node.as_name();
    const param = ctx.ct_params.get(name) orelse return null;
    const param_t = param.getType();
    if (param_t.id() == bt.Type or param_t.kind() == .func_sym) return null;
    const decl = ctx.data.func.decl orelse return null;
    for (decl.cast(.funcDecl).params.slice()) |param_n| {
        if (param_n.template_param) continue;
        if (std.mem.eql(u8, param_n.name_type.as_name(), name)) return param;
    }
    return null;
}

/// Borrows in place the receiver of a method call that is a field or an element of a compile-time local or parameter,
/// directly or through a borrow (`self.p` in a `&&self` method). This needs a boxed value (a struct, a vector, a
/// choice), since only that is a pointer to its bytes. Returns null for any other receiver, which is evaluated as
/// usual.
fn evalRecvPlace(c: *cy.Chunk, node: *ast.Node) !?TypeValue {
    if (node.type() != .accessExpr and node.type() != .index_expr) return null;
    // The shape is checked first, without evaluating an index, so that a receiver that is not a place is evaluated
    // only once, as usual (`a[c.inc()].x.fmt()` calls `inc` once).
    if (try placeType(c, node) == null) return null;
    return evalPlace(c, node);
}

/// The type of the value that `evalPlace` borrows at `node`, or null when it is not a place. Evaluates nothing.
fn placeType(c: *cy.Chunk, node: *ast.Node) !?*cy.Type {
    switch (node.type()) {
        .group => return placeType(c, node.cast(.group).child),
        .ident => {
            const ctx = sema_resolve.getResolveContext(c);
            if (!ctx.is_inline_eval) return null;
            const slot = ctx.ct_params.get(node.as_name()) orelse return null;
            if (!slot.isVar() and funcParamSlot(c, node) == null) return null;
            var val_t = slot.getType();
            if (val_t.kind() == .borrow or val_t.kind() == .ex_borrow) val_t = val_t.getRefLikeChild().?;
            return if (val_t.is_cte_boxed()) val_t else null;
        },
        .accessExpr => {
            const access = node.cast(.accessExpr);
            const parent_t = (try placeType(c, access.left)) orelse return null;
            if (parent_t.kind() != .struct_t or access.right.type() != .ident) return null;
            const field = try getStructField(c, parent_t.cast(.struct_t), access.right.as_name(), access.right);
            return if (field.type.is_cte_boxed()) field.type else null;
        },
        .index_expr => {
            const index_expr = node.cast(.index_expr);
            const parent_t = (try placeType(c, index_expr.left)) orelse return null;
            if (parent_t.kind() != .vector or index_expr.args.len != 1) return null;
            const elem_t = parent_t.cast(.vector).elem_t;
            return if (elem_t.is_cte_boxed()) elem_t else null;
        },
        else => return null,
    }
}

fn evalPlace(c: *cy.Chunk, node: *ast.Node) !?TypeValue {
    switch (node.type()) {
        .group => return evalPlace(c, node.cast(.group).child),
        .ident => {
            const ctx = sema_resolve.getResolveContext(c);
            if (!ctx.is_inline_eval) return null;
            const slot = ctx.ct_params.get(node.as_name()) orelse return null;
            if (!slot.isVar() and funcParamSlot(c, node) == null) return null;
            const val_t = slot.getType();
            if (val_t.kind() == .borrow or val_t.kind() == .ex_borrow) {
                // `self` of a `&self` or `&&self` method: the value it points to.
                const child_t = val_t.getRefLikeChild().?;
                if (!child_t.is_cte_boxed()) return null;
                return TypeValue.init(child_t, slot.value);
            }
            if (!val_t.is_cte_boxed()) return null;
            return TypeValue.init(val_t, slot.value);
        },
        .accessExpr => {
            const access = node.cast(.accessExpr);
            const parent = (try evalPlace(c, access.left)) orelse return null;
            if (parent.type.kind() != .struct_t) return null;
            if (access.right.type() != .ident) return null;
            const struct_t = parent.type.cast(.struct_t);
            const field = try getStructField(c, struct_t, access.right.as_name(), access.right);
            if (!field.type.is_cte_boxed()) return null;
            return TypeValue.init(field.type, Value.initPtr(parent.value.asPtr([*]u8) + field.offset));
        },
        .index_expr => {
            const index_expr = node.cast(.index_expr);
            const parent = (try evalPlace(c, index_expr.left)) orelse return null;
            if (parent.type.kind() != .vector or index_expr.args.len != 1) return null;
            const vector_t = parent.type.cast(.vector);
            if (!vector_t.elem_t.is_cte_boxed()) return null;
            const elem = try ct_vector_elem_ptr2(c, parent.value.asPtr([*]u8), vector_t, index_expr.args.ptr[0]);
            return TypeValue.init(vector_t.elem_t, Value.initPtr(elem));
        },
        else => return null,
    }
}

/// Reports the call of a method that changes its receiver (`fn (&&T)`) on a constant or a part of one, as at run time:
/// 'Cannot exclusively borrow the constant `K`. ...'. Such a method would change a copy. The runtime analysis does not
/// check a constant in a `const` initializer, so the evaluation checks it.
fn checkExBorrowConstRecv(c: *cy.Chunk, func_sym: *cy.sym.FuncSym, rec_n: *ast.Node, node: *ast.Node) !void {
    var next: ?*cy.Func = func_sym.first;
    var ex = false;
    while (next) |func| : (next = func.next) {
        try sema_resolve.ensure_resolved_func(c, func, true, node);
        if (func.type == .generic) continue;
        const params = func.sig.params();
        if (params.len > 0 and params[0].get_type().kind() == .ex_borrow) ex = true;
    }
    if (!ex) return;
    return checkExBorrowConst(c, rec_n);
}

/// Reports an exclusive borrow of a constant or a part of one (`&&K`, `&&K.p`, or the receiver of a `&&self` method),
/// which would change a copy: 'Cannot exclusively borrow the constant `K`. ...'.
fn checkExBorrowConst(c: *cy.Chunk, rec_n: *ast.Node) !void {
    // The names from the receiver down to its root, as `sema_borrow.checkExBorrowConst`: `m.K.p` of a module `m` is
    // `p`, `K`, `m`. A constant is not found behind an index.
    const rec = ungroupNode(rec_n);
    var path: [16]*ast.Node = undefined;
    var len: usize = 0;
    var root = rec;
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
    var name = root.as_name();
    const ctx = sema_resolve.getResolveContext(c);
    if (ctx.ct_params.contains(name)) return;
    const res = (try sema_local.lookupStaticIdent(c, name, root)) orelse return;
    var sym = switch (res) {
        .static => |sym| sym,
        .ct_value => |ct_value| {
            c.heap.destructValue(ct_value);
            return;
        },
        else => return,
    };
    var whole = rec == root;
    while (sym.type != .const_) {
        if (len == 0) return;
        len -= 1;
        const next_n = path[len];
        name = next_n.as_name();
        sym = (try c.getResolvedSym(sym, name, next_n)) orelse return;
        whole = len == 0 and rec.type() == .accessExpr and rec.cast(.accessExpr).right == next_n;
    }
    const part = if (whole) "" else "a part of ";
    return c.reportErrorFmt("Cannot exclusively borrow {}the constant `{}`, which is copied at each use. Declare it with `global` to change it.", &.{v(part), v(name)}, rec_n);
}

/// Evaluates `&x` or `&&x` as a value: a borrow of a compile-time local or parameter, of a field or an element of one,
/// or of a temporary that lives to the end of the statement (`id(&P{x: 3})`). Returns null when the operand is a type,
/// since `&T` expands `Borrow[T]`. The expression is a value when the target is a borrow type, or when the operand is a
/// local, a parameter, or a literal (N-40).
fn evalBorrowValue(c: *cy.Chunk, child_n: *ast.Node, ex: bool, opt_target: ?*cy.Type) !?Expr {
    const child = ungroupNode(child_n);
    var child_t: ?*cy.Type = null;
    if (opt_target) |target_t| {
        const kind = target_t.kind();
        if (kind == .borrow or kind == .ex_borrow) {
            child_t = target_t.getRefLikeChild().?;
        } else if (target_t.id() == bt.Type or target_t.kind() == .generic or target_t.kind() == .generic_trait) {
            return null;
        }
    }
    const ctx = sema_resolve.getResolveContext(c);
    const local_slot: ?*sema_resolve.CtParam = if (child.type() == .ident and ctx.is_inline_eval) blk: {
        const slot = ctx.ct_params.get(child.as_name()) orelse break :blk null;
        if (!slot.isVar() and funcParamSlot(c, child) == null) break :blk null;
        break :blk slot;
    } else null;
    const is_place = try borrowPlaceType(c, child) != null;
    const is_value = child_t != null or local_slot != null or child.type() == .init_lit or is_place;
    if (!is_value) return null;

    if (local_slot) |slot| {
        // A parameter is a variable once it is borrowed, as when it is assigned.
        if (!slot.isVar()) slot.* = sema_resolve.CtParam.initVar(.init(slot.getType(), slot.value));
        // A text literal is an `EvalStr` in a compile-time local, and a `str` at run time. A borrow of the local
        // makes it a `str` (`rds(&s)` or `r := &s` for `s := 'abc'`), so every borrow of the local has one type.
        if (slot.getType().id() == bt.EvalStr) {
            const str_t = c.sema.str_t;
            if (try evalFitTarget(c, .init(slot.getType(), slot.value), str_t, child)) |new| {
                c.heap.destructValue2(slot.getType(), slot.value);
                slot.* = sema_resolve.CtParam.initVar(.init(str_t, new));
            }
        }
        // The slot does not move (`ResolveContext.ct_params`), and an assignment keeps a boxed value in place.
        const val_t = slot.getType();
        const val = if (val_t.is_cte_boxed()) slot.value else Value.initPtr(&slot.value);
        return try borrowExpr(c, val_t, val, ex);
    }
    if (is_place) {
        const place = try evalBorrowPlace(c, child);
        return try borrowExpr(c, place.type, place.value, ex);
    }
    if (ex) try checkExBorrowConst(c, child);

    // A temporary: it lives to the end of the statement, as at run time.
    const tv = if (child_t) |t| try evalTarget(c, child, t) else try exprToValue(c, try evalExprInfer(c, child), child);
    const slot = try keepCtTempSlot(c, tv);
    const val = if (slot.type.is_cte_boxed()) slot.value else Value.initPtr(&slot.value);
    return try borrowExpr(c, slot.type, val, ex);
}

/// The type of a field or an element of a compile-time local or parameter (`o.n`, `a[1]`, `o.p.x`), boxed or not,
/// or null when `node` is not one. Evaluates nothing.
fn borrowPlaceType(c: *cy.Chunk, node: *ast.Node) !?*cy.Type {
    switch (node.type()) {
        .accessExpr => {
            const access = node.cast(.accessExpr);
            const parent_t = (try placeType(c, access.left)) orelse return null;
            if (parent_t.kind() != .struct_t or access.right.type() != .ident) return null;
            const field = try getStructField(c, parent_t.cast(.struct_t), access.right.as_name(), access.right);
            return field.type;
        },
        .index_expr => {
            const index_expr = node.cast(.index_expr);
            const parent_t = (try placeType(c, index_expr.left)) orelse return null;
            if (parent_t.kind() != .vector or index_expr.args.len != 1) return null;
            return parent_t.cast(.vector).elem_t;
        },
        else => return null,
    }
}

/// The address of the place that `borrowPlaceType` found, as the value of a borrow of it.
fn evalBorrowPlace(c: *cy.Chunk, node: *ast.Node) !TypeValue {
    switch (node.type()) {
        .accessExpr => {
            const access = node.cast(.accessExpr);
            const parent = (try evalPlace(c, access.left)).?;
            const field = try getStructField(c, parent.type.cast(.struct_t), access.right.as_name(), access.right);
            return TypeValue.init(field.type, Value.initPtr(parent.value.asPtr([*]u8) + field.offset));
        },
        .index_expr => {
            const index_expr = node.cast(.index_expr);
            const parent = (try evalPlace(c, index_expr.left)).?;
            const vector_t = parent.type.cast(.vector);
            const elem = try ct_vector_elem_ptr2(c, parent.value.asPtr([*]u8), vector_t, index_expr.args.ptr[0]);
            return TypeValue.init(vector_t.elem_t, Value.initPtr(elem));
        },
        else => unreachable,
    }
}

fn borrowExpr(c: *cy.Chunk, child_t: *cy.Type, val: Value, ex: bool) !Expr {
    const borrow_t = if (ex) try sema.get_ex_borrow_type(c, child_t) else try sema.getBorrowType(c, child_t);
    return Expr.initValue2(borrow_t, val);
}

fn ungroupNode(node: *ast.Node) *ast.Node {
    var cur = node;
    while (cur.type() == .group) cur = cur.cast(.group).child;
    return cur;
}

fn evalCallExpr(c: *cy.Chunk, call: *ast.CallExpr) !Expr {
    const node: *ast.Node = @ptrCast(call);
    if (call.hasNamedArg) {
        return sema_call.reportNamedArg(c, call);
    }
    if (call.callee.type() == .accessExpr) {
        const callee = call.callee.cast(.accessExpr);

        // A parameter receiver is borrowed as a local is, so a `&self` method changes it: `p.bump()`. A field or an
        // element of one is borrowed in place (`o.p.set(9)`, `a[0].set(9)`), not copied.
        const place = try evalRecvPlace(c, callee.left);
        const left = if (place) |tv| Expr.initValue(tv)
            else if (funcParamSlot(c, callee.left)) |param| Expr.initCtVar(param)
            else try evalExprInfer(c, callee.left);
        // A temporary receiver that a `scope` method borrows lives to the end of the statement, as at run time:
        // `P{x: 5}.me().x` reads the field after the call (N-36).
        var keep_left = false;
        defer if (place == null) {
            if (keep_left) keepCtTemp(c, left.data.value) else deinitExpr(c, left);
        };

        switch (left.kind) {
            .sym => {
                const sym = left.data.sym;
                if (sym.type == .func) {
                    return c.reportErrorFmt("The function `{}` has no members.", &.{v(sym.name())}, callee.right);
                }
                if (sym.isValue()) {
                    return c.reportErrorFmt("This is not supported.", &.{}, @ptrCast(call));
                }

                // Look for sym under left module.
                const right_name = callee.right.as_name();
                const right_sym = try c.getResolvedSymOrFail(sym, right_name, callee.right);

                return callSymCt(c, right_sym, callee.right, call.args.slice(), node);
            },
            .value, .ct_var => {
                // A compile-time local receiver is borrowed: the call copies its arguments to the callee.
                var left_value = if (left.kind == .value) left.data.value
                    else cy.TypeValue.init(left.data.ct_var.getType(), left.data.ct_var.value);
                const right_name = callee.right.as_name();
                const conv = try strRecvForCt(c, left_value, right_name, callee.right);
                var keep_conv = false;
                defer if (conv) |tv| {
                    if (keep_conv) keepCtTemp(c, tv) else c.heap.destructValue(tv);
                };
                if (conv) |tv| left_value = tv;
                // Look for sym under left type's module.
                const right_sym = try c.accessResolvedSymOrFail(left_value.type, right_name, callee.right);

                if (right_sym.type == .func) {
                    try checkExBorrowConstRecv(c, right_sym.cast(.func), callee.left, node);
                    const res = try c.semaCallFuncSymRec(right_sym.cast(.func), callee.left, sema.ExprResult.initCtValue(left_value), call.args.slice(), true, node);
                    if (scopeRecvOverload(right_sym.cast(.func))) {
                        keep_left = left.kind == .value;
                        keep_conv = true;
                    }
                    return Expr.initValue(res.data.ct_value);
                // } else if (rightSym.type == .func_template) {
                //     const template = rightSym.cast(.func_template);
                //     if (template.callable) {
                //         return c.semaCallGenericFuncRec(template, callee.left, leftRes, call.args, node);
                //     } else {
                //         return c.reportErrorFmt("Function template must be expanded first.", &.{v(right_name)}, callee.left);
                //     }
                // } else {
                //     const callee_v = try c.semaExpr(call.callee, .{});
                //     return c.semaCallValue(callee_v, call.callee, call.args, callee.right);
                } else {
                    return c.reportErrorFmt("Unsupported {}", &.{v(right_sym.type)}, node);
                }
            },
            else => {
                return c.reportErrorFmt("Unsupported {}", &.{v(left.kind)}, node);
            },
        }
    } else if (call.callee.type() == .ident or call.callee.type() == .at_lit) {

        const name = call.callee.as_name();
        if (call.callee.type() == .at_lit) {
            try sema_expr.checkIntrinsicUse(c, call.callee);
        }

        const callee = try lookupCtIdent(c, name, node);
        switch (callee) {
            .capture,
            .local => {
                @panic("Unexpected.");
            },
            .static => |sym| {
                return callSymCt(c, sym, call.callee, call.args.slice(), node);
            },
            // .ct_value => |ct_value| {
            //     defer c.heap.release(ct_value.value);
            //     if (ct_value.type.id() == bt.Type) {
            //         const type_ = ct_value.value.asPtr(*cy.Type);
            //         const sym = type_.sym();
            //         return callSym(c, @ptrCast(sym), call.callee, call.args, req_value, node);
            //     } else {
            //         if (ct_value.type.kind() == .func_sym) {
            //             const func = ct_value.value.asPtr(*cy.Func);
            //             return c.semaCallFunc(func, call.args, node);
            //         } else {
            //             return error.TODO;
            //         }
            //     }
            // },
            // .param_value => |param_value| {
            //     defer cy.TypeParamValue.deinit(c.heap, param_value);
            //     switch (param_value.type.id()) {
            //         else => {
            //             if (param_value.type.kind() == .func_sym) {
            //                 return c.semaCallFunc(param_value.value.fnsym, call.args, node);
            //             } else if (param_value.type.id() == bt.Type) {
            //                 return callSym(c, &param_value.value.type.sym().head, call.callee, call.args, req_value, node);
            //             }
            //             std.debug.panic("TODO: {s}", .{param_value.type.name()});
            //         }
            //     }
            //     return error.TODO;
            // },
            else => {
                return c.reportErrorFmt("Unsupported {}", &.{v(@tagName(callee))}, node);
            },
        }
    } else {
        const callee = try evalExprInfer(c, call.callee);
        defer deinitExpr(c, callee);
        switch (callee.kind) {
            .sym => {
                const sym = callee.data.sym;
                if (sym.type == .func) {
                    return c.reportErrorFmt("The function `{}` cannot be called this way at compile time.", &.{v(sym.name())}, call.callee);
                }
                if (sym.isValue()) {
                    return c.reportErrorFmt("This is not supported.", &.{}, call.callee);
                }
                return callSymCt(c, sym, call.callee, call.args.slice(), node);
            },
            .func => {
                // An instance of a function template: `id[int](1)`.
                const res = try cy.sema_func.matchFunc(c, callee.data.func, &.{}, call.args.slice(), true, node);
                if (res.kind != .ct) {
                    return c.reportErrorFmt("Expected a compile-time value.", &.{}, node);
                }
                return Expr.initValue(res.data.ct.data.ct_value);
            },
            .value => {
                // return c.semaCallValue(calleeRes, call.callee, call.args, node);
            },
            else => {
            },
        }
        return c.reportErrorFmt("Unsupported {}", &.{v(call.callee.type())}, node);
    }

    // const res = try c.semaCallExpr(true, node);
    // if (res.resType != .ct_value) {
    //     return error.Unexpected;
    // }
    // return Expr.initValue(res.data.ct_value);
}

pub const CallCstr = struct {
    req_value: bool,
};

pub fn evalCall(c: *cy.Chunk, func: *cy.Func, args: []const Value, node: *ast.Node) !sema.ExprResult {
    log.tracev("evalCall: {s}", .{func.name()});
    switch (func.type) {
        .host_const_eval => {
            const ctx = cy.ConstEvalContext{
                .func = func, 
                .args = args.ptr,
                .node = node,
            };

            const res = func.data.host_const_eval.ptr(c, &ctx);
            if (res.type.id() == bt.Null) {
                return error.CompileError;
            }
            try sema_type.ensure_eval_eligible_type(c, res.type, node);
            return sema.ExprResult.initCtValue(res);
        },
        .host_builtin => {
            @panic("unexpected");
        },
        .hostFunc => {
            if (func.data.hostFunc.eval) |eval_ptr| {
                const ctx = cy.ConstEvalContext{
                    .func = func, 
                    .args = args.ptr,
                    .node = node,
                };
                const res = eval_ptr(c, &ctx);
                if (res.type.id() == bt.Null) {
                    return error.CompileError;
                }
                return sema.ExprResult.initCtValue(res);
            }
        },
        .userFunc => {
            if (func.data.userFunc.eval) |eval_ptr| {
                const ctx = cy.ConstEvalContext{
                    .func = func, 
                    .args = args.ptr,
                    .node = node,
                };
                const res = eval_ptr(c, &ctx);
                if (res.type.id() == bt.Null) {
                    return error.CompileError;
                }
                return sema.ExprResult.initCtValue(res);
            }
            const val = try evalFunc(c, func, args, node);
            return sema.ExprResult.initCtValue2(func.sig.ret, val);
        },
        else => {},
    }
    // A host function without a compile-time body: `str.upper` runs only at run time.
    const name = try cy.sym.newFuncName(c.sema, c.alloc, func, .{ .from = c });
    defer c.alloc.free(name);
    return reportUnevaluable(c, "`{}` cannot run at compile time.", &.{v(name)}, node);
}

pub const ExprCstr = struct {
    type: ?*cy.Type,

    /// For templates params, the target is `c.sema.type` and `type` contains a generic type constraint.
    match_generic_type: bool = false,

    check: bool,
    fit_target: bool,

    /// Declaration sites do not need a fully resolved type.
    /// Const eval and IR generation do.
    /// IR generation can assume all declared types have been resolved already.
    /// This only affects newly created types (instance types).
    resolve_new_type: bool = true,

    /// Whether a type that is built from the placeholder of an infer parameter (`Sema.infer_t`) is returned without
    /// the check. The caller must look for the placeholder, see `template.resolveTemplateArgs`.
    pass_infer_placeholder: bool = false,

    /// Whether `fit_target` includes the implicit casts between numbers. False for the right operand of an operator,
    /// which keeps its type because the side that converts depends on both operands (`evalFitNumbers`).
    cast_number: bool = true,

    fn initTarget(type_: ?*cy.Type) ExprCstr {
        return .{
            .check = false,
            .type = type_,
            .fit_target = true,
        };
    }

    fn initHint(type_: *cy.Type) ExprCstr {
        return .{
            .check = false,
            .type = type_,
            .fit_target = false,
        };
    }

    pub fn init_check_generic(type_: *cy.Type) ExprCstr {
        return .{
            .check = true,
            .match_generic_type = true,
            .type = type_,
            .fit_target = true,
        };
    }

    pub fn init_check(type_: *cy.Type) ExprCstr {
        return .{
            .check = true,
            .type = type_,
            .fit_target = true,
        };
    }

    fn initInfer() ExprCstr {
        return .{
            .check = false,
            .type = null,
            .fit_target = false,
        };
    }
};

pub fn exprToValue(c: *cy.Chunk, expr: Expr, node: *ast.Node) !TypeValue {
    switch (expr.kind) {
        .ct_var => {
            const val_t = expr.data.ct_var.getType();
            const val = expr.data.ct_var.value;
            const deref = try c.heap.copyValue2(val_t, val);
            return TypeValue.init(val_t, deref);
        },
        .value => return expr.data.value,
        .func => {
            const func = expr.data.func;
            const func_t = try cy.sema.getFuncSymType(c, func.sig);
            return TypeValue{
                .type = func_t,
                .value = Value.initPtr(func),
            };
        },
        .sym => {
            const sym = expr.data.sym;
            switch (sym.type) {
                .userVar => {
                    return reportUnevaluable(c, "The value of a global variable is not known at compile time.", &.{}, node);
                },
                .func => {
                    const func_sym = sym.cast(.func);
                    if (func_sym.numFuncs != 1) {
                        return sema_expr.reportOverloadedFuncValue(c, func_sym, null, c.nodeString(node), node);
                    }
                    {
                        // A constant is evaluated when the declarations are resolved, which can be before the
                        // function that it names: `const z = h` read the signature of `h` before it had one.
                        try sema_resolve.ensure_resolved_func(c, func_sym.first, true, node);
                        const func_t = try cy.sema.getFuncSymType(c, func_sym.first.sig);
                        return TypeValue{
                            .type = func_t,
                            .value = Value.initPtr(func_sym.first),
                        };
                    }
                },
                .choice_case => {
                    const choice_case = sym.cast(.choice_case);
                    if (choice_case.payload_t.id() == bt.Void) {
                        return TypeValue{
                            .type = choice_case.type,
                            .value = try c.heap.newChoice(choice_case.type, choice_case.head.name(), cy.Value.Void),
                        };
                    }
                },
                .enum_case => {
                    const enum_case = sym.cast(.enum_case);
                    return TypeValue{
                        .type = enum_case.type,
                        .value = Value.initInt(@intCast(enum_case.val)),
                    };
                },
                .type_const => {
                    // `type.info(S)` in a `type X const:` body: the const is resolved when it is first used.
                    const type_const = sym.cast(.type_const);
                    try sema_type.resolve_type_const2(c, type_const, node);
                    return TypeValue{
                        .type = c.sema.type_t,
                        .value = Value.initPtr(type_const.type),
                    };
                },
                else => {
                    if (sym.getStaticType()) |type_| {
                        return TypeValue{
                            .type = c.sema.type_t,
                            .value = Value.initPtr(type_),
                        };
                    }
                },
            }
            return c.reportErrorFmt("This cannot be converted to a compile-time value: {}.", &.{v(sym.type)}, node);
        },
    }
}

pub fn evalSym(c: *cy.Chunk, node: *ast.Node) anyerror!*cy.Sym {
    const res = try evalExprInfer(c, node);
    return cte.deriveCtExprSym(c, res, node);
}

fn deriveCtExprSym(c: *cy.Chunk, expr: Expr, node: *ast.Node) !*cy.Sym {
    switch (expr.kind) {
        .sym => {
            return expr.data.sym;
        },
        .ct_var,
        .func => {
            return c.reportErrorFmt("TODO {}", &.{v(expr.kind)}, node);
        },
        .value => {
            defer c.heap.destructValue(expr.data.value);
            if (expr.data.value.type.id() == bt.Type) {
                const type_ = expr.data.value.value.asPtr(*cy.Type);
                return @ptrCast(type_.sym());
            }
            const type_n = try c.sema.allocTypeName(expr.data.value.type);
            defer c.alloc.free(type_n);
            return c.reportErrorFmt("Cannot get a symbol from a compile-time value of the type `{}`.", &.{v(type_n)}, node);
        },
    }
}

pub fn deriveCtExprType2(c: *cy.Chunk, expr: Expr) !*cy.Type {
    switch (expr.kind) {
        .sym => {
            const sym = expr.data.sym;
            if (sym.type == .type_const) {
                try sema_type.resolve_type_const(c, sym.cast(.type_const));
            }
            if (sym.getStaticType()) |type_| {
                return type_;
            }
            // A function is not a type: its `funcsym` type has no runtime layout, so a parameter or local of that type
            // panicked in code generation (N-25).

            if (sym.type == .template) {
                return error.TemplateSym;
            } else {
                return error.BadSym;
            }
        },
        .func => {
            return error.TODO;
        },
        .ct_var => {
            if (expr.data.ct_var.getType().id() == bt.Type) {
                return expr.data.ct_var.value.asPtr(*cy.Type);
            }
            return error.BadValue;
        },
        .value => {
            defer c.heap.destructValue(expr.data.value);
            if (expr.data.value.type.id() == bt.Type) {
                return expr.data.value.value.asPtr(*cy.Type);
            }
            return error.BadValue;
        },
    }
}

fn deriveCtExprType(c: *cy.Chunk, expr: Expr, node: *ast.Node) !*cy.Type {
    if (try builtinTypeOverFunc(c, expr, node)) |type_| return type_;
    if (expr.kind == .sym and expr.data.sym.type == .type_const) {
        // Resolved here for the error position when it names itself in its own body.
        try sema_type.resolve_type_const2(c, expr.data.sym.cast(.type_const), node);
    }
    return deriveCtExprType2(c, expr) catch |err| {
        if (err == error.TemplateSym) {
            return c.reportErrorFmt("Expected a type. `{}` is a type template and must be expanded to a type first.", &.{
                v(expr.data.sym.name())}, node);
        } else if (err == error.BadSym) {
            const sym = expr.data.sym;
            return c.reportErrorFmt("Expected a type, but `{}` is a `{}`.", &.{
                v(sym.name()), v(sym.type)}, node);
        } else if (err == error.BadValue) {
            const type_n = try c.sema.allocTypeName(expr.data.value.type);
            defer c.alloc.free(type_n);
            return c.reportErrorFmt("Cannot get a type from a compile-time value of the type `{}`.", &.{v(type_n)}, node);
        } else {
            return err;
        }
    };
}

pub fn evalType(c: *cy.Chunk, node: *ast.Node) !*cy.Type {
    const res = try evalExprInfer(c, node);
    return cte.deriveCtExprType(c, res, node);
}

/// Resolves a type specifier node to a `Type`.
pub fn eval_type2(c: *cy.Chunk, resolve_new_type: bool, node: *ast.Node) !*cy.Type {
    var cstr = ExprCstr.initInfer();
    cstr.resolve_new_type = resolve_new_type;
    const res = try evalExpr(c, node, cstr);
    return cte.deriveCtExprType(c, res, node);
}

// Borrows `tval`.
pub fn evalFitTarget(c: *cy.Chunk, tval: TypeValue, target_t: *cy.Type, node: *ast.Node) !?Value {
    if (target_t.kind() == .option) {
        if (c.ct_exact_arg == node) return null;
        const option = target_t.cast(.option);
        if (option.child_t.id() == tval.type.id()) {
            const copy = try c.heap.copy_value(tval);
            return try c.heap.newSome(option, copy.value);
        }
        // A value that fits the child fits the option: a string literal (`EvalStr`) for a `?str` field.
        if (try evalFitTarget(c, tval, option.child_t, node)) |child| {
            return try c.heap.newSome(option, child);
        }
    }

    // A string literal in a `str` field or element: the expansion writes it back as a literal.
    if (target_t.id() == bt.Str and tval.type.id() == bt.EvalStr) {
        const str = try c.heap.init_astr(tval.value.asPtr(*cy.heap.EvalStr).slice());
        return try c.heap.lift(bt.Str, str);
    }

    // A `str` where the evaluation takes an `EvalStr`, like an `int` for an `EvalInt`: the field name of a
    // `meta.StructField` from `const Names = [_]str{...}`.
    if (target_t.id() == bt.EvalStr and tval.type.id() == bt.Str) {
        return try c.heap.init_eval_str(ctStrBytes(tval));
    }

    if (target_t.id() == bt.I64) {
        if (tval.type.id() == bt.EvalInt) {
            return Value.initInt(tval.value.as_eval_int());
        }
    }

    if (target_t.id() == bt.EvalInt) {
        if (tval.type.id() == bt.I64) {
            return Value.init_eval_int(tval.value.asInt());
        }
    }

    return null;
}

/// Fits `tval` to `target_t` like `evalFitTarget`, and then tries the implicit casts between numbers, as at runtime
/// (N-152). In the exact pass of an overloaded call, the argument itself is not converted. A constant that is expanded
/// in runtime code (`ct_inline.value`) is not cast here. It keeps its type for the overload and the operator that it is
/// given to.
pub fn evalFitNumber(c: *cy.Chunk, tval: TypeValue, target_t: *cy.Type, node: *ast.Node) !?Value {
    if (try evalFitTarget(c, tval, target_t, node)) |new| return new;
    if (c.ct_exact_arg == node) return null;
    return evalNumberCast(tval, target_t, true);
}

/// The builtin type that `node_` names when `expr` is a function of the same name in a type position, such as
/// `fn float()` of the `random` module. The position names the builtin type (`fn float() -> float`, `[4]int`), since a
/// function is never the type that a declaration means there.
fn builtinTypeOverFunc(c: *cy.Chunk, expr: Expr, node_: *ast.Node) !?*cy.Type {
    var node = node_;
    // `(float)`: a group evaluates its child (N-25).
    while (node.type() == .group) node = node.cast(.group).child;
    if (expr.kind != .sym or expr.data.sym.type != .func or node.type() != .ident) return null;
    const core_sym = try c.getResolvedSym(c.compiler.builtins_chunk.sym.sym(), expr.data.sym.name(), node) orelse return null;
    return core_sym.getStaticType();
}

pub fn evalExpr(c: *cy.Chunk, node: *ast.Node, cstr: ExprCstr) anyerror!Expr {
    return evalExpr2(c, node, cstr) catch |err| return reportEvalMemory(c, err, node);
}

fn evalExpr2(c: *cy.Chunk, node: *ast.Node, cstr: ExprCstr) anyerror!Expr {
    if (cy.Trace) {
        const node_str = c.encoder.formatTrunc(node);
        log.tracev("evalExpr {}: {s} \"{s}\"", .{c.trace_eval_expr_depth, @tagName(node.type()), node_str});
        c.trace_eval_expr_depth += 1;
    }
    defer {
        if (cy.Trace) {
            c.trace_eval_expr_depth -= 1;
            log.tracev("evalExpr {}: end", .{c.trace_eval_expr_depth});
        }
    }

    var res = try evalExprNoCheck(c, node, cstr);
    if (c.compiler.config.deny_raw_ptrs and res.kind == .value) {
        // A compile-time body is evaluated without `semaExpr`, which checks this (N-41).
        try sema_expr.check_raw_ptr(c, res.data.value.type, node);
    }
    if (cstr.type) |target_t| {
        if (cstr.match_generic_type or target_t.id() == bt.Type) {
            if (try builtinTypeOverFunc(c, res, node)) |type_| {
                res = Expr.initSym(&type_.sym().head);
            }
        }
        // An overloaded name for a function type (`Foo[twice]` with `const FN fnsym(int) -> int`): the overload
        // whose signature fits, as for a runtime function value (N-28).
        if (res.kind == .sym and res.data.sym.type == .func) {
            const func_sym = res.data.sym.cast(.func);
            if (func_sym.numFuncs != 1) {
                if (try sema_expr.overloadForTarget(c, func_sym, target_t, node)) |picked| {
                    res = Expr.initFunc(picked);
                } else if (sema_expr.targetFuncSig(target_t) != null) {
                    return sema_expr.reportOverloadedFuncValue(c, func_sym, target_t, c.nodeString(node), node);
                }
            }
        }
    }
    if (!cstr.fit_target and !cstr.check) {
        return res;
    }

    // Convert to TypeValue.
    // TODO: Maybe `Expr` should always be a TypeValue.
    const res_val = try exprToValue(c, res, node);
    const target_t = cstr.type orelse {
        return Expr.initValue(res_val);
    };

    if (cstr.pass_infer_placeholder and cy.template.isInferPlaceholder(res_val)) {
        return Expr.initValue(res_val);
    }

    if (cstr.match_generic_type) {
        if (res_val.type.id() == bt.Type) {
            switch (target_t.kind()) {
                .generic => {
                    return Expr.initValue(res_val);
                },
                .generic_trait => {
                    const _type = res_val.value.asPtr(*cy.Type);
                    // try sema_type.ensure_resolved_type(c, _type, node);
                    if (try sema_type.implements(c, _type, target_t.cast(.generic_trait), node)) {
                        return Expr.initValue(res_val);
                    }
                    if (cstr.check) {
                        c.heap.destructValue(res_val);
                        const type_name = try c.sema.allocTypeName(_type);
                        defer c.alloc.free(type_name);
                        const trait_name = try c.sema.allocTypeName(target_t);
                        defer c.alloc.free(trait_name);
                        return c.reportErrorFmt("`{}` does not implement `{}`, which the parameter requires.", &.{v(type_name), v(trait_name)}, node);
                    }
                },
                else => {},
            }
        }
    } else {
        if (res_val.type.id() == target_t.id()) {
            return Expr.initValue(res_val);
        }
    }

    if (cstr.fit_target) {
        const fit = if (cstr.cast_number)
            try evalFitNumber(c, res_val, target_t, node)
        else
            try evalFitTarget(c, res_val, target_t, node);
        if (fit) |new| {
            c.heap.destructValue(res_val);
            return Expr.initValue2(target_t, new);
        }
    }

    if (cstr.check) {
        // The value is not returned: a `.value` result is owned here, and a `.ct_var` one is a copy.
        defer c.heap.destructValue(res_val);
        const exp_name = try c.sema.allocTypeName(target_t);
        defer c.alloc.free(exp_name);
        const act_name = try c.sema.allocTypeName(res_val.type);
        defer c.alloc.free(act_name);
        var hint_buf: [512]u8 = undefined;
        const hint = cy.sema_hint.redeclaredTypeHint(target_t, res_val.type, .expected_found, &hint_buf);
        return c.reportErrorFmt("Expected type `{}`, found `{}`.{}", &.{v(exp_name), v(act_name), v(hint)}, node);
    }
    // The copy of a compile-time variable is not returned.
    if (res.kind == .ct_var) c.heap.destructValue(res_val);
    return res;
}

/// Reports at `node` the limit of compile-time memory (`Heap.reserve`) that ended an evaluation with `err`. This
/// happens the first time the error passes an expression, so `node` is the innermost expression that was evaluated.
/// Returns `err` for any other error.
pub fn reportEvalMemory(c: *cy.Chunk, err: anyerror, node: ?*ast.Node) anyerror {
    if (err != error.OutOfMemory) return err;
    const limit = c.heap.eval_limit_hit;
    if (limit == .none) return err;
    c.heap.eval_limit_hit = .none;
    c.heap.eval_abandoned = true;
    c.compiler.ct_limit_reached = true;
    switch (limit) {
        .live => return c.reportErrorFmt("Compile-time evaluation uses too much memory. A compile can hold at most {} MiB of compile-time values at once. Move the work to run time.", &.{
            v(cy.heap.MaxEvalLiveBytes / (1024 * 1024)),
        }, node),
        .allocated => return c.reportErrorFmt("Compile-time evaluation allocates too much memory. A compile can allocate at most {} MiB at compile time, counting the values freed again. Move the work to run time.", &.{
            v(cy.heap.MaxEvalAllocBytes / (1024 * 1024)),
        }, node),
        .none => unreachable,
    }
}

pub fn evalExprInfer(c: *cy.Chunk, node: *ast.Node) !Expr {
    return evalExpr(c, node, ExprCstr.initInfer());
}

pub fn evalExprCheck(c: *cy.Chunk, node: *ast.Node, type_: *cy.Type) !Expr {
    return evalExpr(c, node, ExprCstr.init_check(type_));
}

/// Whether an overload of the method borrows its receiver for the result (`fn (scope &P) me() -> scope &P`).
fn scopeRecvOverload(fsym: *cy.sym.FuncSym) bool {
    var cur: ?*cy.Func = if (fsym.numFuncs > 0) fsym.first else null;
    while (cur) |func| : (cur = func.next) {
        // The call resolved the overload that it took.
        if (func.isResolved() and func.sig.scope_param_idx == 0) return true;
    }
    return false;
}

/// Keeps a temporary value until the end of the statement (`Compiler.ct_temps`), or frees it now if it cannot be kept.
fn keepCtTemp(c: *cy.Chunk, tv: TypeValue) void {
    _ = keepCtTempSlot(c, tv) catch {};
}

/// Keeps a temporary value as `keepCtTemp` and returns its slot, which does not move until the value is freed.
/// On failure the value is freed.
fn keepCtTempSlot(c: *cy.Chunk, tv: TypeValue) !*TypeValue {
    const slot = c.alloc.create(TypeValue) catch |err| {
        c.heap.destructValue(tv);
        return err;
    };
    slot.* = tv;
    c.compiler.ct_temps.append(c.alloc, slot) catch |err| {
        c.heap.destructValue(tv);
        c.alloc.destroy(slot);
        return err;
    };
    return slot;
}

pub fn deinitExpr(c: *cy.Chunk, expr: Expr) void {
    switch (expr.kind) {
        .ct_var,
        .sym,
        .func => {},
        .value => {
            c.heap.destructValue(expr.data.value);
        },
    }
}

const ExprKind = enum(u8) {
    ct_var,
    value,
    sym,
    func,
};

const Expr = struct {
    kind: ExprKind,
    data: union {
        ct_var: *sema_resolve.CtParam,
        value: TypeValue,
        sym: *cy.Sym,
        func: *cy.Func,
    },    

    fn initCtVar(ptr: *sema_resolve.CtParam) Expr {
        return .{ .kind = .ct_var, .data = .{ .ct_var = ptr }};
    }

    fn initValue2(type_: *cy.Type, value: cy.Value) Expr {
        return .{ .kind = .value, .data = .{ .value = cy.TypeValue.init(type_, value) }};
    }

    fn initValue(value: TypeValue) Expr {
        return .{ .kind = .value, .data = .{ .value = value }};
    }

    fn initSym(sym: *cy.Sym) Expr {
        return .{ .kind = .sym, .data = .{ .sym = sym }};
    }

    fn initFunc(func: *cy.Func) Expr {
        return .{ .kind = .func, .data = .{ .func = func }};
    }
};

fn getStructField(c: *cy.Chunk, struct_t: *cy.types.Struct, name: []const u8, node: *ast.Node) !cy.types.Field {
    const field_sym = struct_t.base.sym().getMod().getSym(name) orelse {
        return c.reportErrorFmt("No such field `{}`.", &.{v(name)}, node);
    };
    if (field_sym.type != .field) {
        return c.reportErrorFmt("`{}` is not a field.", &.{v(name)}, node);
    }
    return struct_t.fields()[field_sym.cast(.field).idx];
}

// Mimics `semaInitStruct`.
pub fn evalInitStruct(c: *cy.Chunk, struct_t: *cy.types.Struct, init_lit: *ast.InitLit) !Expr {
    const node: *ast.Node = @ptrCast(init_lit);
    const sym = struct_t.base.sym();

    try sema_type.ensure_resolved_type(c, &struct_t.base, @ptrCast(init_lit));

    // Set up a temp buffer to map initializer entries to type fields.
    const fieldsDataStart = c.listDataStack.items.len;
    try c.listDataStack.resize(c.alloc, c.listDataStack.items.len + struct_t.fields_len);
    defer c.listDataStack.items.len = fieldsDataStart;

    // Initially set to null so that a linear scan finds the fields without an initializer.
    const fieldNodes = c.listDataStack.items[fieldsDataStart..];
    @memset(fieldNodes, .{ .node = null });

    for (init_lit.args.slice()) |arg| {
        if (arg.type() != .keyValue) {
            return c.reportError("Expected a key and a value.", arg);
        }
        const pair = arg.cast(.keyValue);
        const fieldName = pair.key.nameOrNull() orelse {
            return c.reportError("Expected a field name.", pair.key);
        };
        const info = try sema_access.checkSymInitField(c, @ptrCast(sym), fieldName, pair.key);
        fieldNodes[info.idx] = .{ .node = pair.value };
    }

    const fields = struct_t.fields();
    const arg_start = c.valueStack.items.len;
    defer {
        for (c.valueStack.items[arg_start..], 0..) |arg, i| {
            const field = fields[i];
            c.heap.destructValue2(field.type, arg);
        }
        c.valueStack.items.len = arg_start;
    }

    for (0..fieldNodes.len) |i| {
        const item = c.listDataStack.items[fieldsDataStart+i];
        if (item.node == null) {
            if (fields[i].init_n) |init_n| {
                // The names in a default value are the struct's, as in `sema_init.semaFieldDefault`.
                try cy.sema_resolve.pushSymResolveContext(c, @ptrCast(struct_t.base.sym()), init_n);
                defer cy.sema_resolve.popResolveContext(c);
                const arg = try evalCheck(c, init_n, fields[i].type);
                try c.valueStack.append(c.alloc, arg.value);
            } else {
                if (!struct_t.cstruct) {
                    return c.reportErrorFmt("The field `{}` has no default value and must be initialized.", &.{v(struct_t.fields_ptr[i].sym.head.name())}, node);
                }
                const arg = try evalCZero(c, fields[i].type, node);
                try c.valueStack.append(c.alloc, arg);
            }
        } else {
            const arg = try evalCheck(c, item.node.?, fields[i].type);
            try c.valueStack.append(c.alloc, arg.value);
        }
    }

    const new = try c.heap.new_object_undef(struct_t.base.id(), struct_t.size);
    const dst = new.object.getBytePtr();

    for (fields, 0..) |field, i| {
        const arg = c.valueStack.items[arg_start + i];
        try c.heap.copyValueTo2(field.type, dst + field.offset, arg);
    }
    return Expr.initValue2(@ptrCast(struct_t), Value.initPtr(new));
}

fn reportInitUnsupported(c: *cy.Chunk, type_: *cy.Type, node: *ast.Node) anyerror!Expr {
    const type_name = try c.sema.allocTypeName(type_);
    defer c.alloc.free(type_name);
    return reportUnevaluable(c, "Cannot make a `{}` from this initializer at compile time.", &.{v(type_name)}, node);
}

/// Mimics `sema_init.semaTupleInit`: `T{a, b}` of a tuple type, such as the newtype `Cents{5}`.
fn evalInitTuple(c: *cy.Chunk, struct_t: *cy.types.Struct, init_lit: *ast.InitLit) !Expr {
    const node: *ast.Node = @ptrCast(init_lit);
    try sema_type.ensure_resolved_type(c, &struct_t.base, node);

    const fields = struct_t.fields();
    if (init_lit.args.len != fields.len) {
        return c.reportErrorFmt("Expected {} arguments, found {}.", &.{v(fields.len), v(init_lit.args.len)}, node);
    }

    const arg_start = c.valueStack.items.len;
    defer {
        for (c.valueStack.items[arg_start..], 0..) |arg, i| {
            c.heap.destructValue2(fields[i].type, arg);
        }
        c.valueStack.items.len = arg_start;
    }
    for (fields, 0..) |field, i| {
        // A positional value initializes the field as `T{name: ...}` does, so a `-` field is private here too.
        try cy.module.check_sym_visible(c, @ptrCast(field.sym), init_lit.args.ptr[i]);
        const arg = try evalCheck(c, init_lit.args.ptr[i], field.type);
        c.valueStack.append(c.alloc, arg.value) catch |err| {
            c.heap.destructValue(arg);
            return err;
        };
    }

    const new = try c.heap.new_object_undef(struct_t.base.id(), struct_t.size);
    const dst = new.object.getBytePtr();
    for (fields, 0..) |field, i| {
        try c.heap.copyValueTo2(field.type, dst + field.offset, c.valueStack.items[arg_start + i]);
    }
    return Expr.initValue2(@ptrCast(struct_t), Value.initPtr(new));
}

pub fn initPartialVector(c: *cy.Chunk, vector_t: *cy.types.PartialVector, init_n: *ast.InitLit) !Expr {
    const nargs = init_n.args.len;
    if (nargs > vector_t.n) {
        return c.reportErrorFmt("Expected at most `{}` elements, found `{}`.", &.{v(vector_t.n), v(nargs)}, @ptrCast(init_n));
    }

    // The elements are evaluated before the vector is made, so an element that fails leaves nothing behind.
    const arg_start = try evalElems(c, vector_t.elem_t, init_n);
    defer dropElems(c, vector_t.elem_t, arg_start);

    const arr = try c.heap.new_object_undef(vector_t.base.id(), vector_t.size);
    arr.object.firstValue = Value.initInt(@intCast(nargs));
    const dst: [*]u8 = arr.object.getBytePtr() + 8;
    for (c.valueStack.items[arg_start..], 0..) |elem, i| {
        try c.heap.copyValueTo2(vector_t.elem_t, dst + vector_t.elem_t.size() * i, elem);
    }

    return Expr.initValue2(&vector_t.base, Value.initPtr(arr));
}

/// Evaluates a span literal (`first({4, 5})`). The span borrows a temporary vector of its elements that lives to the
/// end of the statement, as at run time (N-40).
fn initSpanLit(c: *cy.Chunk, span_t: *cy.Type, init_n: *ast.InitLit) !Expr {
    const elem_t = span_t.cast(.struct_t).fields()[0].type.getRefLikeChild().?;
    const vec_t = try sema.getVectorType(c, elem_t, @intCast(init_n.args.len));
    const vec = try initVector(c, vec_t.cast(.vector), init_n);
    const slot = try keepCtTempSlot(c, vec.data.value);
    const new = try c.heap.newInstance(span_t, &.{
        C.toFieldInit("base", slot.value.val),
        C.toFieldInit("length", Value.initInt(@intCast(init_n.args.len)).val),
    });
    return Expr.initValue2(span_t, new);
}

pub fn initVector(c: *cy.Chunk, vector_t: *cy.types.Vector, init_n: *ast.InitLit) !Expr {
    const nargs = init_n.args.len;
    if (nargs != vector_t.n) {
        return c.reportErrorFmt("Expected `{}` elements, found `{}`.", &.{v(vector_t.n), v(nargs)}, @ptrCast(init_n));
    }

    // The elements are evaluated before the vector is made, so an element that fails leaves nothing behind.
    const arg_start = try evalElems(c, vector_t.elem_t, init_n);
    defer dropElems(c, vector_t.elem_t, arg_start);

    const arr = try c.heap.new_object_undef(vector_t.base.id(), vector_t.size);
    const dst: [*]u8 = @ptrCast(arr);
    for (c.valueStack.items[arg_start..], 0..) |elem, i| {
        try c.heap.copyValueTo2(vector_t.elem_t, dst + vector_t.elem_t.size() * i, elem);
    }

    return Expr.initValue2(&vector_t.base, Value.initPtr(arr));
}

/// Evaluates the elements of `init_n` onto `c.valueStack` and returns where they start. `dropElems` frees them.
fn evalElems(c: *cy.Chunk, elem_t: *cy.Type, init_n: *ast.InitLit) !usize {
    const arg_start = c.valueStack.items.len;
    errdefer dropElems(c, elem_t, arg_start);
    for (init_n.args.slice()) |arg| {
        const res = try evalCheck(c, arg, elem_t);
        c.valueStack.append(c.alloc, res.value) catch |err| {
            c.heap.destructValue(res);
            return err;
        };
    }
    return arg_start;
}

fn dropElems(c: *cy.Chunk, elem_t: *cy.Type, arg_start: usize) void {
    for (c.valueStack.items[arg_start..]) |elem| {
        c.heap.destructValue2(elem_t, elem);
    }
    c.valueStack.items.len = arg_start;
}

pub fn evalExprNoCheck(c: *cy.Chunk, node: *ast.Node, cstr: ExprCstr) anyerror!Expr {
    const opt_target = cstr.type;
    switch (node.type()) {
        .group, .unary_expr, .binExpr => {
            var buf: [48]u8 = undefined;
            if (try sema_lit.intLitText(c, node, opt_target, &buf)) |text| {
                return (try evalSignedLiteral(c, text, sema_expr.unaryOperandTarget(opt_target).?, 10, node)).?;
            }
        },
        else => {},
    }
    switch (node.type()) {
        // .enumMemberSym => {
        //     const data = c.ir.getExprData(loc, .enumMemberSym);
        //     const val_t = c.ir.getExprType(loc);
        //     const val = cy.Value.initInt(@intCast(data.val));
        //     return TypeValue.init(val_t, val);
        // },
        .as_expr => {
            const as_expr = node.cast(.as_expr);
            var target_t: *cy.Type = undefined;
            if (as_expr.target) |target| {
                target_t = try eval_type2(c, false, target);
            } else {
                target_t = opt_target orelse {
                    return c.reportError("Cannot tell the target type of `as`. Write it: `as[T] x`.", node);
                };
            }

            const expr = try evalHint(c, as_expr.expr, target_t);
            if (target_t.id() == expr.type.id()) {
                return Expr.initValue2(target_t, expr.value);
            }
            // `as[r64] idx` keeps the bits of an integer of the same width (the bounds check of a `[N]T` index).
            if (target_t.kind() == .raw and expr.type.kind() == .int) {
                const bits = target_t.cast(.raw).bits;
                if (expr.type.cast(.int).bits == bits) {
                    return Expr.initValue2(target_t, Value.initRaw(expr.value.as_raw_lit(bits)));
                }
            }
            if (target_t.kind() == .int and expr.type.kind() == .raw) {
                if (expr.type.cast(.raw).bits == 64 and target_t.cast(.int).bits == 64) {
                    return Expr.initValue2(target_t, expr.value);
                }
            }

            if (target_t.kind() == .float) {
                if (expr.type.kind() == .int) {
                    if (expr.type.cast(.int).bits == target_t.cast(.float).bits) {
                        return Expr.initValue2(target_t, expr.value);
                    }
                }
            }
            if (target_t.isPointer()) {
                if (expr.type.kind() == .int) {
                    if (expr.type.cast(.int).bits == 64) {
                        return Expr.initValue2(target_t, expr.value);
                    }
                }
                if (expr.type.kind() == .raw) {
                    if (expr.type.cast(.raw).bits == 64) {
                        return Expr.initValue2(target_t, expr.value);
                    }
                }
            }
            if (target_t.isPointer()) {
                if (expr.type.kind() == .int) {
                    try sema_type.ensure_resolved_type(c, target_t, node);
                    const src_bits = expr.type.cast(.int).bits;
                    if (src_bits == target_t.size() * 8) {
                        return Expr.initValue2(target_t, expr.value);
                    } else if (src_bits > target_t.size() * 8) {
                        const src = expr.value.as_raw_lit(src_bits);
                        if (src > cy.value.ones(target_t.size() * 8)) {
                            return c.reportError("The integer does not fit the pointer.", node);
                        }
                        return Expr.initValue2(target_t, Value.initRaw(src));
                    }
                }
            }
            return c.reportError("This `as` conversion is not supported.", node);
        },
        .if_expr => {
            const if_expr = node.cast(.if_expr);
            const cond = try cte.evalCheck(c, if_expr.cond, c.sema.bool_t);
            if (cond.value.asBool()) {
                const res = try cte.evalTarget(c, if_expr.body, opt_target);
                return Expr.initValue(res);
            } else {
                const res = try cte.evalTarget(c, if_expr.else_expr, opt_target);
                return Expr.initValue(res);
            }
        },
        .undef_lit => {
            return c.reportErrorFmt("An undefined value is not allowed at compile time.", &.{}, node);
        },
        .noneLit => {
            const target_t = opt_target orelse {
                return c.reportErrorFmt("Cannot tell the type of `none` here. Write the option type.", &.{}, node);
            };
            if (target_t.kind() == .option) {
                const option_t = target_t.cast(.option);
                if (option_t.zero_union) {
                    const value = Value.initInt(0);
                    return Expr.initValue2(target_t, value);
                } else {
                    const value = try c.heap.newNone(option_t);
                    return Expr.initValue2(target_t, value);
                }
            }
            if (target_t.isPointer()) {
                return Expr.initValue2(target_t, Value.initPtr(null));
            }
            return c.reportErrorFmt("Cannot tell the type of `none` here. Expected an `Option` target type.", &.{}, node);
        },
        .init_expr => {
            const init_expr = node.cast(.init_expr);
            const sym = try evalSym(c, init_expr.left);
            switch (sym.type) {
                .type => {
                    const type_ = sym.cast(.type).type;

                    if (type_.isInstanceOf(c.sema.slice_tmpl) and init_expr.left.type() == .slice_type) {
                        try reportSliceConst(c, init_expr);
                    }
                    try sema_type.ensure_eval_eligible_type(c, type_, node);

                    if (init_expr.lit.array_like) {
                        if (try c.getResolvedSym(sym, "@init_sequence", node) != null) {
                            return reportInitUnsupported(c, type_, node);
                        }
                    }

                    switch (type_.kind()) {
                        .partial_vector => {
                            return initPartialVector(c, type_.cast(.partial_vector), init_expr.lit);
                        },
                        .vector => {
                            return initVector(c, type_.cast(.vector), init_expr.lit);
                        },
                        .struct_t => {
                            // As in `semaInitLitTarget`: a tuple takes its fields by position, even none (`Cents{}`).
                            const struct_t = type_.cast(.struct_t);
                            if (init_expr.lit.array_like and struct_t.tuple) {
                                return evalInitTuple(c, struct_t, init_expr.lit);
                            }
                            if (!init_expr.lit.array_like or init_expr.lit.args.len == 0) {
                                return evalInitStruct(c, struct_t, init_expr.lit);
                            }
                            return c.reportError("Expected an initializer with fields.", @ptrCast(init_expr.lit));
                        },
                        .generic_vector => {
                            const vector_t = type_.cast(.generic_vector);
                            const array_t = try sema.getVectorType(c, vector_t.elem_t, @intCast(init_expr.lit.args.len));
                            return initVector(c, array_t.cast(.vector), init_expr.lit);
                        },
                        else => {
                            return reportInitUnsupported(c, type_, node);
                        },
                    }
                },
                else => {},
            }
        },
        .init_lit => {
            const init_lit = node.cast(.init_lit);

            if (opt_target) |target_t| {
                if (target_t.kind() == .option) {
                    // As at run time, the literal makes the payload (`const B ?Cents = {5}`). The check of the caller
                    // wraps it in the option (`evalFitTarget`).
                    var child_cstr = cstr;
                    child_cstr.type = target_t.cast(.option).child_t;
                    return evalExprNoCheck(c, node, child_cstr);
                }
                try sema_type.ensure_eval_eligible_type(c, target_t, node);

                if (target_t.kind() == .struct_t) {
                    if (init_lit.args.len == 0) {
                        // TODO: Replace special cases with calls to @init_sequence, @init_record.
                        if (target_t.isInstanceOf(c.sema.slice_tmpl)) {
                            const new = try c.heap.newInstance(target_t, &.{
                                C.toFieldInit("buf", Value.initPtr(null).val),
                                C.toFieldInit("ptr", Value.initPtr(null).val),
                                C.toFieldInit("_len", Value.initInt(0).val),
                                C.toFieldInit("header", Value.initInt(@bitCast(@as(u64, 1) << 63)).val),
                            });
                            return Expr.initValue2(target_t, new);
                        }
                        if (cy.sema.isSpanLike(c, target_t)) {
                            const new = try c.heap.newInstance(target_t, &.{
                                C.toFieldInit("base", Value.initPtr(null).val),
                                C.toFieldInit("length", Value.initInt(0).val),
                            });
                            return Expr.initValue2(target_t, new);
                        }
                        if (target_t.isInstanceOf(c.sema.array_tmpl)) {
                            const new = try c.heap.newInstance(target_t, &.{
                                C.toFieldInit("buf", Value.initPtr(null).val),
                                C.toFieldInit("length", Value.initInt(0).val),
                                C.toFieldInit("header", Value.initInt(0).val),
                            });
                            return Expr.initValue2(target_t, new);
                        }
                        if (target_t.isInstanceOf(c.sema.map_tmpl)) {
                            const generic_map_t = target_t.cast(.struct_t).fields()[0].type;
                            const base = try c.heap.newInstance(generic_map_t, &.{
                                C.toFieldInit("meta", Value.initPtr(null).val),
                                C.toFieldInit("_keys", Value.initPtr(null).val),
                                C.toFieldInit("vals", Value.initPtr(null).val),
                                C.toFieldInit("nvac", Value.initInt(0).val),
                                C.toFieldInit("len", Value.initInt(0).val),
                                C.toFieldInit("cap", Value.initInt(0).val),
                            });
                            const new = try c.heap.newInstance(target_t, &.{
                                C.toFieldInit("base", base.val),
                            });
                            return Expr.initValue2(target_t, new);
                        }
                        if (target_t.isInstanceOf(c.sema.hash_map_tmpl)) {
                            const new = try c.heap.newInstance(target_t, &.{
                                C.toFieldInit("meta", Value.initPtr(null).val),
                                C.toFieldInit("_keys", Value.initPtr(null).val),
                                C.toFieldInit("vals", Value.initPtr(null).val),
                                C.toFieldInit("nvac", Value.initInt(0).val),
                                C.toFieldInit("len", Value.initInt(0).val),
                                C.toFieldInit("cap", Value.initInt(0).val),
                            });
                            return Expr.initValue2(target_t, new);
                        }
                    }
                    const struct_t = target_t.cast(.struct_t);
                    if (init_lit.array_like and (init_lit.args.len > 0 or struct_t.tuple)) {
                        if (init_lit.args.len > 0 and cy.sema.isSpanLike(c, target_t)) {
                            return initSpanLit(c, target_t, init_lit);
                        }
                        // As in `semaInitLitTarget`: `@init_sequence` comes before the fields of a tuple.
                        if (try c.getResolvedSym(@ptrCast(target_t.sym()), "@init_sequence", node) != null) {
                            return reportInitUnsupported(c, target_t, node);
                        }
                        if (struct_t.tuple) {
                            return evalInitTuple(c, struct_t, init_lit);
                        }
                        return c.reportError("Expected an initializer with fields.", node);
                    }
                    return evalInitStruct(c, struct_t, init_lit);
                } else if (target_t.kind() == .partial_vector) {
                    return initPartialVector(c, target_t.cast(.partial_vector), init_lit);
                } else if (target_t.kind() == .vector) {
                    return initVector(c, target_t.cast(.vector), init_lit);
                }
                return reportInitUnsupported(c, target_t, node);
            }
        },
        .sq_string_lit => {
            const str = node.cast(.sq_string_lit).asString();
            return evalStringLiteral(c, str, opt_target, node);
        },
        .string_lit => {
            const str = node.cast(.string_lit).asString();
            return evalStringLiteral(c, str, opt_target, node);
        },
        .string_multi_lit => {
            const str = node.cast(.string_multi_lit).asStringMulti();
            return evalStringLiteral(c, str, opt_target, node);
        },
        .sq_string_multi_lit => {
            const str = node.cast(.sq_string_multi_lit).asStringMulti();
            return evalStringLiteral(c, str, opt_target, node);
        },
        .raw_string_lit => {
            const lit = node.cast(.raw_string_lit).asRawString();
            return Expr.initValue(.{
                .type = c.sema.str_t,
                .value = try c.heap.newStr(lit),
            });
        },
        .raw_string_multi_lit => {
            const lit = node.cast(.raw_string_multi_lit).asRawStringMulti();
            return Expr.initValue(.{
                .type = c.sema.str_t,
                .value = try c.heap.newStr(lit),
            });
        },
        .special_string_lit => {
            const lit = node.cast(.special_string_lit);
            _ = lit;
        },
        // A number literal takes the width of the payload of a `?T` target, as at runtime: `P{z: 5}` for a `z ?i32`
        // field (N-283). A `!T` target is unwrapped too, but a compile-time value is not wrapped in a result yet.
        .floatLit => {
            const literal = node.cast(.floatLit).value.slice();
            if (sema_expr.unaryOperandTarget(opt_target)) |target_t| {
                if (target_t.id() == bt.F32) {
                    const val = try std.fmt.parseFloat(f32, literal);
                    return Expr.initValue(.{
                        .type = c.sema.f32_t,
                        .value = Value.initFloat32(val),
                    });
                }
            }
            const val = try std.fmt.parseFloat(f64, literal);
            return Expr.initValue(.{
                .type = c.sema.f64_t,
                .value = Value.initFloat64(val),
            });
        },
        .trueLit => {
            return Expr.initValue(.{
                .type = c.sema.bool_t,
                .value = Value.True,
            });
        },
        .falseLit => {
            return Expr.initValue(.{
                .type = c.sema.bool_t,
                .value = Value.False,
            });
        },
        .dot_lit => {
            const dot_lit = node.cast(.dot_lit);
            const name = dot_lit.as_dot_infer_name();
            if (opt_target) |target_t| {
                if (target_t.kind() == .enum_t) {
                    try sema_type.ensure_resolved_type(c, target_t, node);
                    const case = target_t.cast(.enum_t).getCase(name) orelse {
                        return c.reportErrorFmt("The enum `{}` has no case `{}`.", &.{v(target_t.name()), v(name)}, node);
                    };
                    return Expr.initValue(.{
                        .type = target_t,
                        .value = Value.initInt(@intCast(case.val)),
                    });
                }
                // `case .NotFound` on a value of an error set: a name of the set.
                if (cy.types.errSetOf(target_t) != null) {
                    return Expr.initValue(try cy.sema_err.evalErrorName(c, target_t, name, "", node));
                }
                if (target_t.id() == bt.Error) {
                    return cy.sema_err.reportOpenDotName(c, name, node);
                }
            }
        },
        .error_lit => {
            const name = node.cast(.error_lit).name.as_name();
            if (opt_target) |target_t| {
                if (cy.types.errSetOf(target_t) != null) {
                    return Expr.initValue(try cy.sema_err.evalErrorName(c, target_t, name, "", node));
                }
            }
            return Expr.initValue(.{
                .type = c.sema.error_t,
                .value = try c.sema.initSymbol(name),
            });
        },
        .at_lit => {
            const at_name = node.cast(.at_lit).value.slice();
            return c.reportErrorFmt("Undeclared `{}`. A symbol literal is written `symbol.{}`.", &.{v(at_name), v(at_name[1..])}, node);
        },
        .hexLit => {
            const literal = node.cast(.hexLit).asHex();
            if (sema_expr.unaryOperandTarget(opt_target)) |target_t| {
                if (try evalUnsignedLiteral(c, literal, target_t, 16, node)) |res| {
                    return res;
                }
            }
            const val = try std.fmt.parseInt(u64, literal, 16);
            return Expr.initValue(.{
                .type = c.sema.i64_t,
                .value = Value.initInt(@bitCast(val)),
            });
        },
        .octLit => {
            const literal = node.cast(.octLit).asOct();
            if (sema_expr.unaryOperandTarget(opt_target)) |target_t| {
                if (try evalUnsignedLiteral(c, literal, target_t, 8, node)) |res| {
                    return res;
                }
            }
            const val = try std.fmt.parseInt(u64, literal, 8);
            return Expr.initValue(.{
                .type = c.sema.i64_t,
                .value = Value.initInt(@bitCast(val)),
            });
        },
        .dec_u => {
            const literal = node.cast(.dec_u).asDecU();
            if (sema_expr.unaryOperandTarget(opt_target)) |target_t| {
                if (try evalUnsignedLiteral(c, literal, target_t, 10, node)) |res| {
                    return res;
                }
            }
            const val = try std.fmt.parseInt(u64, literal, 10);
            return Expr.initValue(.{
                .type = c.sema.i64_t,
                .value = Value.initInt(@bitCast(val)),
            });
        },
        .decLit => {
            const literal = node.cast(.decLit).value.slice();
            if (sema_expr.unaryOperandTarget(opt_target)) |target_t| {
                if (try evalSignedLiteral(c, literal, target_t, 10, node)) |res| {
                    return res;
                }
            }
            const val = try std.fmt.parseInt(i64, literal, 10);
            return Expr.initValue(.{
                .type = c.sema.i64_t,
                .value = Value.initInt(val),
            });
        },
        .ident => {
            const name = node.cast(.ident).name.slice();
            return eval_ident(c, name, node);
        },
        .expand_lit => {
            const expand_lit = node.cast(.expand_lit);
            const val = try cte.eval(c, expand_lit.child);
            return Expr.initValue(val);
        },
        .infer_param => {
            const name = node.cast(.infer_param).name.as_name();

            const ctx = sema_resolve.getResolveContext(c);
            if (ctx.infer_param == .ret) {
                return c.reportErrorFmt("`%{}` cannot be declared in a return type. Declare it in a parameter (`%{} type`) instead.", &.{v(name), v(name)}, node);
            }
            if (ctx.infer_param == .bound) {
                // Matching a call. The parameter is known once an argument bound it.
                if (ctx.ct_params.contains(name)) {
                    return eval_ident(c, name, node);
                }
                return error.FoundInferParam;
            }
            if (ctx.infer_param != .param) {
                // Not a signature: the body of a function, a type declaration.
                return c.reportErrorFmt("`%{}` can only be declared in the signature of a function.", &.{v(name)}, node);
            }
            if (ctx.type == .func and ctx.data.func.instance != null) {
                // Resolving variant func.
                const res = try sema_local.lookupStaticIdent(c, name, node) orelse {
                    return c.reportErrorFmt("Cannot find the symbol `{}`.", &.{v(name)}, node);
                };
                switch (res) {
                    .capture,
                    .local => {
                        return c.reportErrorFmt("Expected an expression that is known at compile time.", &.{}, node);
                    },
                    .static => |sym| {
                        return Expr.initSym(sym);
                    },
                    .ct_var => {
                        return c.reportErrorFmt("TODO ct_var", &.{}, node);
                    },
                    .ct_value => |ct_value| {
                        return Expr.initValue(ct_value);
                    },
                }
            }
            // Exit eval and visit type spec node to find all infer params not just this one.
            return error.FoundInferParam;
        },
        .generic_expand => {
            const ctx = sema_resolve.getResolveContext(c);
            if (ctx.getSelfSym()) |sym| {
                return Expr.initSym(sym);
            }
        },
        .unwrap_or => {
            const unwrap = node.cast(.unwrap_or);
            const option = try eval(c, unwrap.opt);
            defer c.heap.destructValue(option);
            if (option.type.kind() != .option) {
                const name = try c.sema.allocTypeName(option.type);
                defer c.alloc.free(name);
                return c.reportErrorFmt("Expected an `Option` type, found `{}`.", &.{v(name)}, node);
            }

            const option_t = option.type.cast(.option);
            const ptr = option.value.asPtr([*]const i64);
            if (ptr[0] == 1) {
                const payload = try c.heap.copyValue3(option_t.child_t, @ptrCast(ptr + 1));
                return Expr.initValue2(option_t.child_t, payload);
            } else {
                const default = try eval(c, unwrap.default);
                return Expr.initValue(default);
            }
        },
        .unwrap_choice => {
            const unwrap = node.cast(.unwrap_choice);
            const choice = try eval(c, unwrap.left);
            defer c.heap.destructValue(choice);

            const choice_t = choice.type.cast(.choice);
            const name = unwrap.right.as_name();
            const case = choice_t.getCase(name) orelse {
                return c.reportErrorFmt("The choice has no case `{}`.", &.{v(name)}, unwrap.right);
            };

            const tag = choice.value.asPtr(*i64).*;
            if (tag == @as(i64, @intCast(case.val))) {
                const res = try c.heap.copyValue3(case.payload_t, @ptrCast(choice.value.asPtr([*]u8) + 8));
                return Expr.initValue2(case.payload_t, res);
            } else {
                const act = choice_t.getCaseByTag(@intCast(tag));
                return c.reportErrorFmt("Expected the choice to hold the case `{}`, found `{}`.", &.{v(name), v(act.head.name())}, unwrap.right);
            }
        },
        .switchExpr => {
            const block = node.cast(.switchExpr);
            const eval_ctx = EvalContext{
                .ret = c.sema.void_t,
            };
            var mut_ctx = EvalContextAndResult{ .ctx = eval_ctx, .res = .{ .ret = false, .ret_value = undefined } };
            try switchStmt(c, block, false, switchExprCaseInner, &mut_ctx, opt_target);
            if (!mut_ctx.res.ret) {
                return c.reportError("Expected the `switch` expression to give a value.", node);
            }
            return Expr.initValue2(mut_ctx.ctx.ret, mut_ctx.res.ret_value);
        },
        .deref => {
            const deref = node.cast(.deref);

            const rec = try eval(c, deref.left);
            defer c.heap.destructValue(rec);

            const child_t = rec.type.getRefLikeChild() orelse {
                return c.reportError("Expected a reference type.", node);
            };
            const res = try c.heap.copyValue3(child_t, try ctRefBytes(c, rec, false, node));
            return Expr.initValue2(child_t, res);
        },
        .index_expr => {
            const index_expr = node.cast(.index_expr);

            const rec_expr = try evalExprInfer(c, index_expr.left);
            // An `@index` that borrows its receiver for the result keeps a temporary one (N-36).
            var keep_rec = false;
            defer if (keep_rec) keepCtTemp(c, rec_expr.data.value) else deinitExpr(c, rec_expr);

            switch (rec_expr.kind) {
                .value, .ct_var => {
                    var rec = if (rec_expr.kind == .value) rec_expr.data.value
                        else cy.TypeValue.init(rec_expr.data.ct_var.getType(), rec_expr.data.ct_var.value);
                    const conv = try strRecvForCt(c, rec, "@index", index_expr.left);
                    var keep_conv = false;
                    defer if (conv) |tv| {
                        if (keep_conv) keepCtTemp(c, tv) else c.heap.destructValue(tv);
                    };
                    if (conv) |tv| rec = tv;
                    if (rec.type.kind() == .vector) {
                        // A constant `[N]T` (`const Names = [_]str{...}`, `Names[i]`), like a compile-time local.
                        const vector_t = rec.type.cast(.vector);
                        const src = try ct_vector_elem_ptr2(c, rec.value.asPtr([*]u8), vector_t, index_expr.args.ptr[0]);
                        const res = try c.heap.copyValue3(vector_t.elem_t, src);
                        return Expr.initValue2(vector_t.elem_t, res);
                    }
                    if (sema.isSpanLike(c, rec.type)) {
                        // `[&]T` and `[&const]T`: `@index_addr` is pointer arithmetic, which is not evaluated (N-40).
                        const src = try ctSpanElemPtr(c, rec, index_expr.args.ptr[0]);
                        const elem_t = rec.type.cast(.struct_t).fields()[0].type.getRefLikeChild().?;
                        const res = try c.heap.copyValue3(elem_t, src);
                        return Expr.initValue2(elem_t, res);
                    }
                    if (rec.type.kind() == .pointer) {
                        const pointer = rec.type.cast(.pointer);

                        if (pointer.child_t.kind() == .struct_t) {
                            if (pointer.child_t.sym().instance) |instance| {
                                if (instance.data.sym.template == c.sema.raw_buffer_tmpl) {
                                    const elem_t = instance.params[0].asPtr(*cy.Type);
                                    const idxv = try evalTarget(c, index_expr.args.ptr[0], c.sema.i64_t);
                                    if (idxv.type.kind() != .int) {
                                        return c.reportError("Expected an integer.", index_expr.args.ptr[0]);
                                    }
                                    // Only a `^RawBuffer` that the evaluation made, not a `Ptr` (N-41).
                                    const buf: *cy.heap.RawBuffer = @ptrCast(@alignCast(try ctRefBytes(c, rec, false, index_expr.left)));
                                    const idx_i = idxv.value.asInt();
                                    if (idx_i < 0 or idx_i >= buf.len) {
                                        return c.reportErrorFmt("The index `{}` is out of bounds. It must be in the range `0..{}`.", &.{v(idx_i), v(buf.len)}, index_expr.args.ptr[0]);
                                    }
                                    const src = buf.getElemPtr(@intCast(idx_i), elem_t.size());

                                    const res = try c.heap.copyValue3(elem_t, @ptrCast(@alignCast(src)));
                                    return Expr.initValue2(elem_t, res);
                                }
                            }
                        }
                    }

                    if (try c.accessResolvedSym(rec.type, "@index", node)) |sym| {
                        const func_sym = try sema_call.requireFuncSym(c, sym, node);
                        const res = try callFuncSymRec(c, func_sym, index_expr.left, sema.ExprResult.initCtValue(rec), index_expr.args.slice(), node);
                        if (scopeRecvOverload(func_sym)) {
                            keep_rec = rec_expr.kind == .value;
                            keep_conv = true;
                        }
                        return Expr.initValue(res);
                    }

                    if (try c.accessResolvedSym(rec.type, "@index_addr", node)) |sym| {
                        const func_sym = try sema_call.requireFuncSym(c, sym, node);
                        const addr = try callFuncSymRec(c, func_sym, index_expr.left, sema.ExprResult.initCtValue(rec), index_expr.args.slice(), node);

                        if (addr.type.isPointer() or addr.type.kind() == .borrow) {
                            const child_t = addr.type.getRefLikeChild().?;
                            const trusted = func_sym.numFuncs == 1 and func_sym.first.type == .host_const_eval;
                            const res = try c.heap.copyValue3(child_t, try ctRefBytes(c, addr, trusted, node));
                            return Expr.initValue2(child_t, res);
                        } else {
                            return c.reportErrorFmt("Expected `@index_addr` to return a `Ptr` or `Borrow` type.", &.{}, node);
                        }
                    }
                    return c.reportErrorFmt("Cannot index this receiver at compile time.", &.{}, index_expr.args.ptr[0]);
                },
                .func => {
                    return c.reportErrorFmt("TODO func", &.{}, index_expr.left);
                },
                .sym => {
                    const sym = rec_expr.data.sym;
                    if (sym.type == .template) {
                        const template = sym.cast(.template);
                        const new = try cy.template.expand_template_ast2(c, template, index_expr.args.slice(), cstr.resolve_new_type, node);
                        return Expr.initSym(new);
                    } else if (sym.type == .func_template) {
                        const template = sym.cast(.func_template);
                        const new = try cy.template.expandTemplateFuncForArgs(c, template, index_expr.args.slice(), node);
                        return Expr.initFunc(new);
                    } else {
                        return c.reportErrorFmt("This expression cannot be expanded.", &.{}, node);
                    }
                },
            }
        },
        .borrow => {
            const borrow = node.cast(.borrow);
            if (try evalBorrowValue(c, borrow.child, false, opt_target)) |res| return res;
            const sym = try cy.template.expand_template_ast(c, c.sema.borrow_tmpl, &.{ borrow.child }, node);
            return Expr.initSym(sym);
        },
        .ex_borrow => {
            const borrow = node.cast(.ex_borrow);
            if (try evalBorrowValue(c, borrow.child, true, opt_target)) |res| return res;
            const sym = try cy.template.expand_template_ast(c, c.sema.ex_borrow_tmpl, &.{ borrow.child }, node);
            return Expr.initSym(sym);
        },
        .ref => {
            const ref = node.cast(.ref);
            const child = try evalTypeOperand(c, ref.child);
            defer c.heap.destructValue(child);

            if (child.type.id() != bt.Type) {
                return c.reportErrorFmt("Expected a type. A value cannot be lifted during const evaluation.", &.{}, node);
            }
            // Expanded with the evaluated child. Expanding from `ref.child` would evaluate it again, and every
            // level of `^^^T` would double the work (N-22).
            if (cy.template.isInferPlaceholder(child)) {
                // `Ref` has a layout and is not expanded with the placeholder, as in `resolveTemplateArgs`.
                return Expr.initSym(@ptrCast(c.sema.infer_t.sym()));
            }
            const sym = try cy.template.expand_template2(c, c.sema.ref_tmpl, &.{c.sema.type_t}, &.{child.value}, true, node);
            return Expr.initSym(sym);
        },
        .unwrap_res => {
            // `Box[f()!]`: a value unwrapped where a type is expected. `Box[A!T]` and `Box[A!%T]` are result types.
            return c.reportErrorFmt("`!` unwraps a result and cannot be evaluated here. A result type is written `E!T`, `!T` or `E!%T` in a parameter type.", &.{}, node);
        },
        .error_union => {
            const eu = node.cast(.error_union);
            const err_t = try evalType(c, eu.err);
            const child = try evalTypeOperand(c, eu.child);
            defer c.heap.destructValue(child);
            if (child.type.id() != bt.Type) {
                return c.reportErrorFmt("Expected a payload type after `!`.", &.{}, eu.child);
            }
            const res_t = try cy.sema_err.resultType(c, err_t, eu.err, child.value.asPtr(*cy.Type));
            return Expr.initSym(@ptrCast(res_t.sym()));
        },
        .option_type => {
            const option_type = node.cast(.option_type);
            const sym = try cy.template.expand_template_ast(c, c.sema.option_tmpl, &.{option_type.child}, node);
            return Expr.initSym(sym);
        },
        .partial_vector_type => {
            const vector_t = node.cast(.partial_vector_type);
            const sym = try cy.template.expand_template_ast(c, c.sema.partial_vector_tmpl, &.{vector_t.child, vector_t.n}, node);
            return Expr.initSym(sym);
        },
        .vector_type => {
            const vector_t = node.cast(.vector_type);
            const sym = try cy.template.expand_template_ast(c, c.sema.vector_tmpl, &.{vector_t.child, vector_t.n}, node);
            return Expr.initSym(sym);
        },
        .generic_vector_type => {
            const vector_t = node.cast(.generic_vector_type);
            const sym = try cy.template.expand_template_ast(c, c.sema.generic_vector_tmpl, &.{ vector_t.elem_t }, node);
            return Expr.initSym(sym);
        },
        .span_type => {
            const span_type = node.cast(.span_type);
            const span_tmpl = if (span_type.is_const) c.sema.const_span_tmpl else c.sema.span_tmpl;
            const sym = try cy.template.expand_template_ast2(c, span_tmpl, &.{span_type.child}, cstr.resolve_new_type, node);
            return Expr.initSym(sym);
        },
        .slice_type => {
            const slice_type = node.cast(.slice_type);
            const sym = try cy.template.expand_template_ast(c, c.sema.slice_tmpl, &.{slice_type.child}, node);
            return Expr.initSym(sym);
        },
        .accessExpr => {
            const access_expr = node.cast(.accessExpr);
            const parent = try evalExprInfer(c, access_expr.left);
            defer deinitExpr(c, parent);

            // A name that is a keyword is written in backticks: `Action.`return``.
            if (access_expr.right.type() != .ident and access_expr.right.type() != .raw_string_lit) {
                return c.reportErrorFmt("Expected a name.", &.{}, access_expr.right);
            }
            const name = access_expr.right.declName();
            switch (parent.kind) {
                .value => {
                    return accessValue(c, parent.data.value, name, access_expr.right);
                },
                .ct_var => {
                    const recv = cy.TypeValue.init(parent.data.ct_var.getType(), parent.data.ct_var.value);
                    return accessValue(c, recv, name, access_expr.right);
                },
                .func => {
                    return c.reportError("TODO", access_expr.left);
                },
                .sym => {
                    if (parent.data.sym.getStaticType() == c.sema.symbol_t) {
                        // `symbol.name` is a symbol literal.
                        return Expr.initValue(.{
                            .type = c.sema.symbol_t,
                            .value = try c.sema.initSymbol(name),
                        });
                    }
                    if (parent.data.sym.getStaticType()) |set_t| {
                        if (cy.types.errSetOf(set_t) != null) {
                            // `E.Name` is `error.Name` of the set `E`.
                            return Expr.initValue(try cy.sema_err.evalErrorName(c, set_t, name, "", access_expr.right));
                        }
                    }
                    const sym = try c.getResolvedSymOrFail(parent.data.sym, name, access_expr.right);
                    try c.checkResolvedSymIsDistinct(sym, access_expr.right);
                    // A local that hides the module or type also hides its values (`m.k` with `m := T2{k: 1}`), not its
                    // types (`var v m.T`).
                    if (access_expr.left.type() == .ident and (isValueSym(sym) or sym.type == .enum_case or sym.type == .choice_case)) {
                        try checkHiddenByLocal(c, access_expr.left.as_name(), access_expr.left);
                    }
                    if (sym.type == .const_) {
                        const const_ = sym.cast(.const_);
                        try sema_resolve.resolveConst(c, const_);
                        const dupe = try c.heap.copyValue2(const_.type, const_.value);
                        return Expr.initValue2(const_.type, dupe);
                    }
                    return Expr.initSym(sym);
                },
            }
        },
        .callExpr => {
            const call_expr = node.cast(.callExpr);
            return evalCallExpr(c, call_expr);
        },
        .group => {
            const group = node.cast(.group);
            return evalExprNoCheck(c, group.child, cstr);
        },
        .fn_type => {
            const func_type = node.cast(.fn_type);
            const sig = try sema_type.resolveFuncType(c, func_type);
            const arg = cy.Value.initFuncSig(sig);
            const sym = try cy.template.expand_template(c, c.sema.func_ptr_tmpl, &.{c.sema.funcsig_t}, &.{ arg });
            return Expr.initSym(sym);
        },
        .fnsym_type => {
            const func_type = node.cast(.fnsym_type);
            const sig = try sema_type.resolveFuncType(c, func_type);
            const arg = cy.Value.initFuncSig(sig);
            const sym = try cy.template.expand_template(c, c.sema.func_sym_tmpl, &.{c.sema.funcsig_t}, &.{ arg });
            return Expr.initSym(sym);
        },
        .struct_decl => {
            // Unnamed struct.
            const sym: *cy.Sym = @ptrCast(@alignCast(node.cast(.struct_decl).name));
            return Expr.initSym(sym);
        },
        .unary_expr => {
            const unary = node.cast(.unary_expr);
            return eval_un_expr(c, opt_target, unary);
        },
        .binExpr => {
            const expr = node.cast(.binExpr);
            const res = try eval_bin_expr(c, opt_target, expr.left, expr.op, expr.right, node);
            return Expr.initValue(res);
        },
        else => {},
    }
    return reportUnevaluable(c, "This compile-time expression is not supported: `{}`.", &.{v(node.type())}, node);
}

/// Reports that the expression at `node` cannot be evaluated at compile time, and notes the report for an overloaded
/// call (`Compiler.ct_unevaluable`).
pub fn reportUnevaluable(c: *cy.Chunk, format: []const u8, args: []const cy.fmt.FmtValue, node: *ast.Node) anyerror {
    c.compiler.ct_unevaluable = .{ .report = c.compiler.reports.items.len, .node = node };
    return c.reportErrorFmt(format, args, node);
}

/// Reports a name that is not a compile-time symbol. A local of the function is known only at run time.
fn reportMissingSymbol(c: *cy.Chunk, name: []const u8, node: *ast.Node) anyerror {
    if (sema_local.namesLocal(c, name)) {
        return reportUnevaluable(c, "`{}` is a local, so its value is not known at compile time.", &.{v(name)}, node);
    }
    return c.reportErrorFmt("Cannot find the symbol `{}`.", &.{v(name)}, node);
}

/// The name of the local `const` whose value is evaluated, when `name` is a local of the function around it.
fn localConstReadsLocal(c: *cy.Chunk, name: []const u8) ?[]const u8 {
    const ctx = c.resolve_stack.items[c.resolve_stack.items.len - 1];
    if (ctx.type != .sym or !ctx.chunk.local_const_scope.contains(ctx.data.sym)) return null;
    const body_c = ctx.chunk;
    if (body_c.semaProcs.items.len == 0) return null;
    if (!body_c.proc().var_cache_entries.contains(name)) return null;
    return ctx.data.sym.cast(.const_).decl.?.name.as_name();
}

fn isValueSym(sym: *cy.Sym) bool {
    return switch (sym.type) {
        .userVar, .const_, .hostVar, .extern_var, .func, .func_template, .ct_value => true,
        else => false,
    };
}

/// `sema_local.lookupStaticIdent` for a name that the evaluated expression reads. A symbol that a runtime local of the
/// body hides is not found: the local is known only at run time (N-304).
fn lookupCtIdent(c: *cy.Chunk, name: []const u8, node: *ast.Node) !sema_local.LookupIdentResult {
    const res = try sema_local.lookupStaticIdent(c, name, node);
    // A local hides a value of the same name (`const s`, a function), not a type: a type position does not read the
    // local, as with `str := 'x'` before `var y str`.
    if (res) |found| {
        if (found != .static or !isValueSym(found.static)) return found;
    }
    if (localConstReadsLocal(c, name)) |const_name| {
        return c.reportErrorFmt("The constant `{}` is known at compile time, so it cannot read the local `{}`. Declare it with `{} := ...`.", &.{v(const_name), v(name), v(const_name)}, node);
    }
    const found = res orelse return reportMissingSymbol(c, name, node);
    try checkHiddenByLocal(c, name, node);
    return found;
}

/// Reports `name` when a runtime local of the body that is being checked hides the symbol of that name (N-304).
fn checkHiddenByLocal(c: *cy.Chunk, name: []const u8, node: *ast.Node) !void {
    if (sema_local.ctSeesBodyLocals(c) and sema_local.namesLocal(c, name)) {
        return reportUnevaluable(c, "The local `{}` hides the top-level `{}` here, and its value is not known at compile time.", &.{v(name), v(name)}, node);
    }
}

fn eval_ident(c: *cy.Chunk, name: []const u8, node: *ast.Node) !Expr {
    const res = try lookupCtIdent(c, name, node);
    switch (res) {
        .capture,
        .local => {
            @panic("Unexpected.");
        },
        .static => |sym| {
            if (sym.type == .const_) {
                const const_ = sym.cast(.const_);
                try sema_resolve.resolveConst(c, const_);
                const dupe = try c.heap.copyValue2(const_.type, const_.value);
                return Expr.initValue2(const_.type, dupe);
            }
            return Expr.initSym(sym);
        },
        .ct_var => |ct_var| {
            return Expr.initCtVar(ct_var);
        },
        .ct_value => |ct_value| {
            return Expr.initValue(ct_value);
        },
    }
}

fn eval_un_expr(c: *cy.Chunk, opt_target: ?*cy.Type, unary: *ast.Unary) !Expr {
    const node: *ast.Node = @ptrCast(unary);
    switch (unary.op) {
        .minus => {
            if (unary.child.type() == .decLit) {
                var buf: [32]u8 = undefined;
                buf[0] = '-';
                const literal = unary.child.cast(.decLit).value.slice();
                @memcpy(buf[1..1+literal.len], literal);
                const neg_literal = buf[0..literal.len+1];
                if (sema_expr.unaryOperandTarget(opt_target)) |target_t| {
                    if (try evalSignedLiteral(c, neg_literal, target_t, 10, node)) |res| {
                        return res;
                    }
                }
                const val = try sema_lit.semaParseInt(c, i64, neg_literal, 10, node);
                return Expr.initValue(.{
                    .type = c.sema.i64_t,
                    .value = Value.initInt(val),
                });
            }

            // A number literal expression is computed as the float that is expected (`-(7 / 2)`).
            const neg_t = sema_expr.unaryOperandTarget(opt_target);
            // An operand that is a `-` or a `~` itself takes the expected type too (`- -m`, `-(-i * 1000000000)`).
            var child = if (neg_t != null and neg_t.?.kind() == .float and sema_lit.numberLit(unary.child) != null)
                try evalHint(c, unary.child, neg_t.?)
            else if (neg_t != null and isNumberUnary(unary.child)) b: {
                // `- -x` as the argument of the exact pass keeps the inner `-` in the exact pass too, as at runtime.
                const saved_arg = c.ct_exact_arg;
                defer c.ct_exact_arg = saved_arg;
                if (isExactArg(c, node) and isMinus(unary.child)) c.ct_exact_arg = unary.child;
                break :b try evalHint(c, unary.child, neg_t.?);
            } else
                try eval(c, unary.child);
            defer c.heap.destructValue(child);
            // The operand takes the expected number type, as at runtime (`sema_expr.semaUnExpr`): `-x32` for an `int`
            // widens `x32`. The argument of the exact pass of an overloaded call is not converted, except a `byte`,
            // which has no `-`.
            if (neg_t) |target_t| {
                if (child.type.id() != target_t.id() and isEvalNumberType(child.type) and
                    (!isExactArg(c, node) or child.type.kind() == .raw))
                {
                    if (evalNumberCast(child, target_t, true)) |val| child = TypeValue.init(target_t, val);
                }
            }

            switch (child.type.id()) {
                bt.F32 => {
                    const res = cy.TypeValue.init(c.sema.f32_t, Value.initFloat32(-child.value.asF32()));
                    return Expr.initValue(res);
                },
                bt.F64 => {
                    const res = cy.TypeValue.init(c.sema.f64_t, Value.initFloat64(-child.value.asF64()));
                    return Expr.initValue(res);
                },
                bt.I64 => {
                    const neg = @subWithOverflow(0, child.value.asInt());
                    if (neg[1] != 0) return c.reportError("Integer overflow.", node);
                    const res = cy.TypeValue.init(c.sema.i64_t, Value.initInt(neg[0]));
                    return Expr.initValue(res);
                },
                bt.I32 => {
                    const neg = @subWithOverflow(0, child.value.asI32());
                    if (neg[1] != 0) return c.reportError("Integer overflow.", node);
                    const res = cy.TypeValue.init(c.sema.i32_t, Value.initInt32(neg[0]));
                    return Expr.initValue(res);
                },
                bt.I16 => {
                    const neg = @subWithOverflow(0, child.value.asI16());
                    if (neg[1] != 0) return c.reportError("Integer overflow.", node);
                    const res = cy.TypeValue.init(c.sema.i16_t, Value.initInt16(neg[0]));
                    return Expr.initValue(res);
                },
                bt.I8 => {
                    const neg = @subWithOverflow(0, child.value.asI8());
                    if (neg[1] != 0) return c.reportError("Integer overflow.", node);
                    const res = cy.TypeValue.init(c.sema.i8_t, Value.initInt8(neg[0]));
                    return Expr.initValue(res);
                },
                else => {},
            }

            const arg = cy.sema_func.Argument.initPreResolved(unary.child, sema.ExprResult.initCtValue(child));

            // Look for sym under child type's module.
            const childTypeSym = child.type.sym();
            const sym = try c.getResolvedSymOrFail(@ptrCast(childTypeSym), unary.op.name(), node);
            const func_sym = try sema_call.requireFuncSym(c, sym, node);
            const res = try callFuncSym(c, func_sym, &.{arg}, &.{}, node);
            return Expr.initValue(res);
        },
        .lnot => {
            const child = try evalTypeOperand(c, unary.child);
            defer c.heap.destructValue(child);

            switch (child.type.id()) {
                bt.Type => {
                    const sym = try cy.template.expand_template(c, c.sema.result_tmpl, &.{ c.sema.type_t, c.sema.type_t }, &.{ child.value, Value.initType(c.sema.error_t) });
                    return Expr.initSym(sym);
                },
                bt.Bool => {
                    const res = cy.TypeValue.init(c.sema.bool_t, Value.initBool(!child.value.asBool()));
                    return Expr.initValue(res);
                },
                else => {},
            }

            const arg = cy.sema_func.Argument.initPreResolved(unary.child, sema.ExprResult.initCtValue(child));

            const sym = try c.getResolvedSymOrFail(&child.type.sym().head, unary.op.name(), node);
            const func_sym = try sema_call.requireFuncSym(c, sym, node);
            const res = try callFuncSym(c, func_sym, &.{arg}, &.{}, node);
            return Expr.initValue(res);
        },
        .bitwiseNot => {
            // Only an integer target reaches the operand, as at runtime (`sema_expr.semaUnExpr`).
            const not_t = sema_expr.unaryOperandTarget(opt_target);
            const int_t = if (not_t != null and (not_t.?.kind() == .int or not_t.?.kind() == .raw)) not_t else null;
            const child = try evalTarget(c, unary.child, int_t);
            defer c.heap.destructValue(child);

            switch (child.type.id()) {
                bt.R8,
                bt.R16,
                bt.R32,
                bt.R64,
                bt.I8,
                bt.I16,
                bt.I32,
                bt.I64 => {
                    const res = cy.TypeValue.init(child.type, Value.initRaw(~child.value.val));
                    return Expr.initValue(res);
                },
                else => {},
            }

            const arg = cy.sema_func.Argument.initPreResolved(unary.child, sema.ExprResult.initCtValue(child));

            const childTypeSym = child.type.sym();
            const sym = try c.getResolvedSymOrFail(@ptrCast(childTypeSym), unary.op.name(), node);
            const func_sym = try sema_call.requireFuncSym(c, sym, node);
            const res = try callFuncSym(c, func_sym, &.{arg}, &.{}, node);
            return Expr.initValue(res);
        },
        else => {},
    }
    return c.reportErrorFmt("This compile-time expression is not supported: `{}`.", &.{v(node.type())}, node);
}

/// Whether `node` is the argument of the exact pass of an overloaded call (`Chunk.ct_exact_arg`), also inside
/// parentheses (`h((-i))`).
fn isExactArg(c: *cy.Chunk, node: *ast.Node) bool {
    var arg = c.ct_exact_arg orelse return false;
    while (true) {
        if (arg == node) return true;
        if (arg.type() != .group) return false;
        arg = arg.cast(.group).child;
    }
}

/// Whether `node` is a `-`, also inside parentheses.
fn isMinus(node: *ast.Node) bool {
    return switch (node.type()) {
        .group => isMinus(node.cast(.group).child),
        .unary_expr => node.cast(.unary_expr).op == .minus,
        else => false,
    };
}

/// Whether `node` is a `-` or a `~`, whose operand takes the expected type (`eval_un_expr`), or an operator whose left
/// operand is one (`-g32() * 1000000000 + 1`), as `sema_expr.semaArithLeft` passes the hint down the chain.
fn isNumberUnary(node: *ast.Node) bool {
    return switch (node.type()) {
        .group => isNumberUnary(node.cast(.group).child),
        .unary_expr => node.cast(.unary_expr).op == .minus or node.cast(.unary_expr).op == .bitwiseNot,
        .binExpr => sema_expr.isChainOp(node.cast(.binExpr).op) and isNumberUnary(node.cast(.binExpr).left),
        else => false,
    };
}

/// Converts the receiver `recv` between `str` and `EvalStr` for the method `name`. A `str` at compile time has the
/// methods of a string literal (`EvalStr`): `s.len()` and `s[i]` work for a `str` parameter or a `&str` receiver,
/// although `str.len` runs only at run time. A literal becomes a `str` for a method that `EvalStr` lacks:
/// `'ab'.upper()` goes on to `str.upper`, which reports that it cannot run at compile time. Returns a new value that
/// the caller destroys, or null to call on `recv` as it is.
fn strRecvForCt(c: *cy.Chunk, recv: TypeValue, name: []const u8, node: *ast.Node) !?TypeValue {
    const is_str = recv.type.id() == bt.Str or
        (recv.type.kind() == .borrow and recv.type.getRefLikeChild().?.id() == bt.Str);
    if (!is_str and recv.type.id() != bt.EvalStr) return null;
    const eval_has = try c.getResolvedSym(@ptrCast(c.sema.eval_str_t.sym()), name, node) != null;
    if (is_str and eval_has) {
        return TypeValue.init(c.sema.eval_str_t, try c.heap.init_eval_str(recv.value.asPtr(*cy.heap.Str).slice()));
    }
    if (recv.type.id() == bt.EvalStr and !eval_has) {
        const str = try c.heap.init_str(recv.value.as_eval_str());
        return TypeValue.init(c.sema.str_t, try c.heap.lift(bt.Str, str));
    }
    return null;
}

/// The bytes of a compile-time `EvalStr` or `str`.
fn ctStrBytes(val: TypeValue) []const u8 {
    if (val.type.id() == bt.EvalStr) return val.value.as_eval_str();
    return val.value.asPtr(*cy.heap.Str).slice();
}

fn eval_bin_expr2(c: *cy.Chunk, left: cy.TypeValue, left_n: *ast.Node, right: cy.TypeValue, right_n: *ast.Node, op: cy.BinaryExprOp, node: *ast.Node) !TypeValue {
    if (left.type.id() == right.type.id()) {
        if (try evalNumberOp(c, left, right, op, node)) |res| {
            return res;
        }
        if (left.type.id() == bt.EvalInt) {
            return c.reportErrorFmt("Unsupported inline eval: {}", &.{v(op)}, node);
        }
    }
    const leftTypeSym = left.type.sym();
    const sym = try c.getResolvedSymOrFail(@ptrCast(leftTypeSym), op.name(), node);
    const func_sym = try sema_call.requireFuncSym(c, sym, node);
    const args = [_]sema_func.Argument{
        sema_func.Argument.initReceiver(left_n, sema.ExprResult.initCtValue(left)),
        sema_func.Argument.initPreResolved(right_n, sema.ExprResult.initCtValue(right)),
    };
    return callFuncSym(c, func_sym, &args, &.{}, node);
}

/// Evaluates an operator of the built-in number types. Both operands have the same type. The value is the one that the
/// instructions give at runtime: a `Raw` integer wraps at its width, `/` truncates, `>>` is a logical shift, a shift of
/// 64 or more gives 0, and `**` of integers is `Int.**`. Where the runtime panics, this is a compile error: `/` and `%`
/// of integers by zero, and a signed result that does not fit ('Integer overflow.'). Returns null for any other type or
/// operator.
fn evalNumberOp(c: *cy.Chunk, left: TypeValue, right: TypeValue, op: cy.BinaryExprOp, node: *ast.Node) !?TypeValue {
    const l = left.value;
    const r = right.value;
    return switch (left.type.id()) {
        bt.F64 => evalFloatOp(f64, c, left.type, l.asF64(), r.asF64(), op),
        bt.F32 => evalFloatOp(f32, c, left.type, l.asF32(), r.asF32(), op),
        bt.EvalInt, bt.I64 => evalIntOp(i64, c, left.type, l.asInt(), r.asInt(), op, node),
        bt.I32 => evalIntOp(i32, c, left.type, l.asI32(), r.asI32(), op, node),
        bt.I16 => evalIntOp(i16, c, left.type, l.asI16(), r.asI16(), op, node),
        bt.I8 => evalIntOp(i8, c, left.type, l.asI8(), r.asI8(), op, node),
        bt.R64 => evalIntOp(u64, c, left.type, l.asUint(), r.asUint(), op, node),
        bt.R32 => evalIntOp(u32, c, left.type, l.asU32(), r.asU32(), op, node),
        bt.R16 => evalIntOp(u16, c, left.type, l.asU16(), r.asU16(), op, node),
        bt.R8 => evalIntOp(u8, c, left.type, l.asU8(), r.asU8(), op, node),
        else => null,
    };
}

fn evalIntOp(comptime T: type, c: *cy.Chunk, type_: *cy.Type, l: T, r: T, op: cy.BinaryExprOp, node: *ast.Node) !?TypeValue {
    const U = @Int(.unsigned, @bitSizeOf(T));
    const signed = @typeInfo(T).int.signedness == .signed;
    const res: T = switch (op) {
        .plus, .minus, .star => b: {
            if (!signed) break :b switch (op) {
                .plus => l +% r,
                .minus => l -% r,
                else => l *% r,
            };
            const res = switch (op) {
                .plus => @addWithOverflow(l, r),
                .minus => @subWithOverflow(l, r),
                else => @mulWithOverflow(l, r),
            };
            if (res[1] != 0) return c.reportError("Integer overflow.", node);
            break :b res[0];
        },
        .slash, .percent => b: {
            if (r == 0) {
                return c.reportError("Division by zero.", node);
            }
            if (signed and r == -1) {
                // The quotient of the smallest value by -1 does not fit. The remainder by -1 is 0.
                if (op == .percent) break :b 0;
                if (l == std.math.minInt(T)) return c.reportError("Integer overflow.", node);
                break :b -l;
            }
            break :b if (op == .slash) @divTrunc(l, r) else @rem(l, r);
        },
        .pow => b: {
            // `Raw` has no `**`.
            if (!signed) return null;
            break :b evalIntPow(T, l, r) orelse return c.reportError("Integer overflow.", node);
        },
        .bitwiseAnd => l & r,
        .bitwiseOr => l | r,
        .bitwiseXor => l ^ r,
        .bitwiseLeftShift, .bitwiseRightShift => b: {
            // The instructions shift the 64-bit register that holds the zero extended value. An amount of 64 or
            // more (a negative one is zero extended too) shifts out every bit.
            const wide: u64 = @as(U, @bitCast(l));
            const amt_wide: u64 = @as(U, @bitCast(r));
            if (amt_wide > 63) break :b 0;
            const amt: u6 = @intCast(amt_wide);
            const shifted = if (op == .bitwiseLeftShift) wide << amt else wide >> amt;
            break :b @bitCast(@as(U, @truncate(shifted)));
        },
        .less => return evalBool(c, l < r),
        .less_equal => return evalBool(c, l <= r),
        .greater => return evalBool(c, l > r),
        .greater_equal => return evalBool(c, l >= r),
        else => return null,
    };
    return TypeValue.init(type_, evalIntValue(type_, @as(U, @bitCast(res))));
}

/// The value of `Int.**`. A negative exponent gives `1 / base ** -exp` without its fraction: 0 except for a base of 1 or
/// -1, also for a base of 0. Null when the result does not fit.
pub fn evalIntPow(comptime T: type, base: T, exp: T) ?T {
    if (exp < 0) {
        if (base == -1) return if (exp & 1 == 0) 1 else -1;
        return if (base == 1) 1 else 0;
    }
    var b = base;
    var e = exp;
    var res: T = 1;
    while (true) {
        if (e & 1 != 0) {
            const m = @mulWithOverflow(res, b);
            if (m[1] != 0) return null;
            res = m[0];
        }
        e >>= 1;
        if (e == 0) break;
        const sq = @mulWithOverflow(b, b);
        if (sq[1] != 0) return null;
        b = sq[0];
    }
    return res;
}

fn evalFloatOp(comptime F: type, c: *cy.Chunk, type_: *cy.Type, l: F, r: F, op: cy.BinaryExprOp) ?TypeValue {
    const res: F = switch (op) {
        .plus => l + r,
        .minus => l - r,
        .star => l * r,
        .slash => l / r,
        // `fmod`.
        .percent => if (r == 0 or !std.math.isFinite(l)) std.math.nan(F) else @rem(l, r),
        .pow => std.math.pow(F, l, r),
        .less => return TypeValue.init(c.sema.bool_t, Value.initBool(l < r)),
        .less_equal => return TypeValue.init(c.sema.bool_t, Value.initBool(l <= r)),
        .greater => return TypeValue.init(c.sema.bool_t, Value.initBool(l > r)),
        .greater_equal => return TypeValue.init(c.sema.bool_t, Value.initBool(l >= r)),
        else => return null,
    };
    if (F == f32) {
        return TypeValue.init(type_, Value.initFloat32(res));
    }
    return TypeValue.init(type_, Value.initFloat64(res));
}

fn evalBool(c: *cy.Chunk, b: bool) ?TypeValue {
    return TypeValue.init(c.sema.bool_t, Value.initBool(b));
}

/// A value of the built-in integer type `type_` from its bits.
fn evalIntValue(type_: *cy.Type, bits: u64) Value {
    return switch (type_.id()) {
        bt.I8 => Value.initInt8(@bitCast(@as(u8, @truncate(bits)))),
        bt.R8 => Value.initR8(@truncate(bits)),
        bt.I16 => Value.initInt16(@bitCast(@as(u16, @truncate(bits)))),
        bt.R16 => Value.initR16(@truncate(bits)),
        bt.I32 => Value.initInt32(@bitCast(@as(u32, @truncate(bits)))),
        bt.R32 => Value.initR32(@truncate(bits)),
        bt.EvalInt => Value.init_eval_int(@bitCast(bits)),
        else => Value.initRaw(bits),
    };
}

/// The width and the value of a built-in integer that is a number: a sign extended value for `Int[W]` and a zero
/// extended one for `Raw[W]`. `symbol` and `error` are not numbers.
const EvalIntParts = struct {
    bits: u32,
    signed: bool,
    val: u64,
};

fn evalIntParts(tval: TypeValue) ?EvalIntParts {
    const val = tval.value;
    return switch (tval.type.id()) {
        bt.I64 => .{ .bits = 64, .signed = true, .val = val.asUint() },
        bt.I32 => .{ .bits = 32, .signed = true, .val = @bitCast(@as(i64, val.asI32())) },
        bt.I16 => .{ .bits = 16, .signed = true, .val = @bitCast(@as(i64, val.asI16())) },
        bt.I8 => .{ .bits = 8, .signed = true, .val = @bitCast(@as(i64, val.asI8())) },
        bt.R64 => .{ .bits = 64, .signed = false, .val = val.asUint() },
        bt.R32 => .{ .bits = 32, .signed = false, .val = val.asU32() },
        bt.R16 => .{ .bits = 16, .signed = false, .val = val.asU16() },
        bt.R8 => .{ .bits = 8, .signed = false, .val = val.asU8() },
        else => null,
    };
}

/// Casts a number to `target_t` where the runtime has an implicit cast (`sema_lit.semaFitTarget`): an integer to a
/// float, `f32` to `float`, and an integer to a wider one. A signed integer sign extends to `Int[W]`, and any integer
/// zero extends to `Raw[W]`, or keeps its bits at the same width. Returns null for any other pair of types. With
/// `to_float` false, the casts to a float are left out.
fn evalNumberCast(tval: TypeValue, target_t: *cy.Type, to_float: bool) ?Value {
    switch (target_t.id()) {
        bt.F64 => {
            if (!to_float) return null;
            if (tval.type.id() == bt.F32) {
                return Value.initFloat64(tval.value.asF32());
            }
            return Value.initFloat64(evalIntToFloat(f64, tval) orelse return null);
        },
        bt.F32 => {
            if (!to_float) return null;
            return Value.initFloat32(evalIntToFloat(f32, tval) orelse return null);
        },
        bt.I64, bt.I32, bt.I16, bt.I8 => {
            const src = evalIntParts(tval) orelse return null;
            const bits = target_t.cast(.int).bits;
            if (src.bits > bits or (src.signed and src.bits == bits)) return null;
            return evalIntValue(target_t, src.val);
        },
        bt.R64, bt.R32, bt.R16, bt.R8 => {
            const src = evalIntParts(tval) orelse return null;
            const bits = target_t.cast(.raw).bits;
            if (src.bits > bits or (!src.signed and src.bits == bits)) return null;
            // The bits of the source width, zero extended.
            const mask: u64 = if (src.bits == 64) std.math.maxInt(u64) else (@as(u64, 1) << @intCast(src.bits)) - 1;
            return evalIntValue(target_t, src.val & mask);
        },
        else => return null,
    }
}

/// A signed integer converts by its value and a raw integer by its unsigned value, as at runtime.
fn evalIntToFloat(comptime F: type, tval: TypeValue) ?F {
    return switch (tval.type.id()) {
        bt.EvalInt => @floatFromInt(tval.value.as_eval_int()),
        bt.I64 => @floatFromInt(tval.value.asInt()),
        bt.I32 => @floatFromInt(tval.value.asI32()),
        bt.I16 => @floatFromInt(tval.value.asI16()),
        bt.I8 => @floatFromInt(tval.value.asI8()),
        bt.R64 => @floatFromInt(tval.value.asUint()),
        bt.R32 => @floatFromInt(tval.value.asU32()),
        bt.R16 => @floatFromInt(tval.value.asU16()),
        bt.R8 => @floatFromInt(tval.value.asU8()),
        else => null,
    };
}

/// Gives the operands of a number operator one type, like `sema_expr.semaBinExpr` does at runtime. The right operand
/// converts to the type of the left one. When it cannot, the left one converts to the type of the right one. `n * 2.5`
/// is `2.5 * n`, and `a * n` with `a i8` is `int`. A bitwise operator does not convert to a float, and a comparison
/// does not convert a signed integer to a raw one (the zero extension turns -1 into a large number). When no implicit
/// cast joins the pair, a type error is reported at the right operand.
fn evalFitNumbers(c: *cy.Chunk, left: *TypeValue, right: *TypeValue, right_n: *ast.Node, op: cy.BinaryExprOp) !void {
    if (left.type.id() == right.type.id()) return;
    const to_float = switch (op) {
        .bitwiseAnd, .bitwiseOr, .bitwiseXor, .bitwiseLeftShift, .bitwiseRightShift => false,
        else => true,
    };
    if (evalNumberCast(right.*, left.type, to_float)) |val| {
        right.* = TypeValue.init(left.type, val);
        return;
    }
    const compare = switch (op) {
        .less, .less_equal, .greater, .greater_equal, .equal_equal, .bang_equal => true,
        else => false,
    };
    const signed_to_raw = left.type.kind() == .int and right.type.kind() == .raw;
    if (!(compare and signed_to_raw)) {
        if (evalNumberCast(left.*, right.type, to_float)) |val| {
            left.* = TypeValue.init(right.type, val);
            return;
        }
    }
    const exp_name = try c.sema.allocTypeName(left.type);
    defer c.alloc.free(exp_name);
    const act_name = try c.sema.allocTypeName(right.type);
    defer c.alloc.free(act_name);
    var hint_buf: [512]u8 = undefined;
    const hint = cy.sema_hint.redeclaredTypeHint(left.type, right.type, .expected_found, &hint_buf);
    return c.reportErrorFmt("Expected type `{}`, found `{}`.{}", &.{v(exp_name), v(act_name), v(hint)}, right_n);
}

/// An integer, a raw integer that is not a name (`symbol`, `error`), or a float.
fn isEvalNumberType(type_: *cy.Type) bool {
    if (type_.id() == bt.EvalInt) return true;
    return switch (type_.kind()) {
        .int, .float => true,
        .raw => !type_.cast(.raw).distinct,
        else => false,
    };
}

/// Evaluates the right operand of a number operator. The type `left_t` of the left one is only a hint, since
/// `evalFitNumbers` checks the pair.
fn evalNumberRight(c: *cy.Chunk, left_t: *cy.Type, right_n: *ast.Node) !TypeValue {
    var right_cstr = ExprCstr.init_check(left_t);
    right_cstr.pass_infer_placeholder = true;
    right_cstr.check = false;
    right_cstr.cast_number = false;
    return exprToValue(c, try evalExpr(c, right_n, right_cstr), right_n);
}

/// Gives a number literal expression in a comparison or a number operator the type of the other operand, on either side
/// (`7 / 2 + f`, `f + 7 / 2`), as `sema_expr.semaLeftToFloat` and `sema_expr.fitIntLitLeft` do. A literal on the right
/// was evaluated with an integer type as its hint.
fn evalFitLit(c: *cy.Chunk, left: *TypeValue, left_n: *ast.Node, right: *TypeValue, right_n: *ast.Node, op: cy.BinaryExprOp) !void {
    if (sema_lit.isLitTarget(right.type) and left.type.id() == bt.I64 and sema_lit.numberLit(left_n) == .int and
        sema_lit.numberLit(right_n) == null)
    {
        // Or its integer type (`300 + b` of `b byte`).
        left.* = try evalHint(c, left_n, right.type);
        return;
    }
    if (sema_lit.isBitwiseOp(op)) return;
    if (right.type.kind() == .float and left.type.id() != right.type.id() and isEvalNumberType(left.type) and sema_lit.numberLit(left_n) != null) {
        left.* = try evalFloatLit(c, left_n, right.type);
    } else if (left.type.kind() == .float and right.type.kind() != .float and isEvalNumberType(right.type) and sema_lit.numberLit(right_n) != null) {
        right.* = try evalFloatLit(c, right_n, left.type);
    }
}

/// A number literal expression computed as `float_t`.
fn evalFloatLit(c: *cy.Chunk, node: *ast.Node, float_t: *cy.Type) !TypeValue {
    const res = try evalHint(c, node, float_t);
    const val = evalNumberCast(res, float_t, true) orelse return res;
    return TypeValue.init(float_t, val);
}

fn eval_bin_expr(c: *cy.Chunk, opt_target: ?*cy.Type, left_n: *ast.Node, op: ast.BinaryExprOp, right_n: *ast.Node, node: *ast.Node) !TypeValue {
    switch (op) {
        .bang_equal,
        .equal_equal => {
            var left = try eval(c, left_n);
            defer c.heap.destructValue(left);
            const number = isEvalNumberType(left.type);
            var right = if (number) try evalNumberRight(c, left.type, right_n) else try evalCheck(c, right_n, left.type);
            defer c.heap.destructValue(right);
            if (number) {
                try evalFitLit(c, &left, left_n, &right, right_n, op);
                try evalFitNumbers(c, &left, &right, right_n, op);
            }

            const res = try evalCompare(c, left.type, left.value, right.value, node);
            return TypeValue.init(c.sema.bool_t, Value.initBool(if (op == .bang_equal) !res else res));
        },
        .star,
        .slash,
        .percent,
        .pow,
        .less,
        .less_equal,
        .greater,
        .greater_equal,
        .bitwiseAnd,
        .bitwiseOr,
        .bitwiseXor,
        .bitwiseLeftShift,
        .bitwiseRightShift,
        .plus,
        .minus => {
            if (sema_expr.isArithmeticOp(op)) {
                if (sema_lit.operandTarget(c, node, op, opt_target)) |target_t| {
                    if (target_t.kind() == .float) {
                        const left = try evalFloatLit(c, left_n, target_t);
                        const right = try evalFloatLit(c, right_n, target_t);
                        return eval_bin_expr2(c, left, left_n, right, right_n, op, node);
                    }
                }
            }
            switch (left_n.type()) {
                .floatLit => {
                    // Infer type from right. A `-` or a `~` on the right negates a float (`1.5 * -b`).
                    var right = if (isNumberUnary(right_n)) try evalHint(c, right_n, c.sema.f64_t) else try eval(c, right_n);
                    defer c.heap.destructValue(right);
                    var left = try evalHint(c, left_n, right.type);
                    try evalFitLit(c, &left, left_n, &right, right_n, op);
                    // The literal stays a float when the right operand is not one (`2.5 * n`).
                    try evalFitNumbers(c, &left, &right, right_n, op);
                    return eval_bin_expr2(c, left, left_n, right, right_n, op, node);
                },
                else => {},
            }
            // The operand of a `-` or a `~` on the left takes the expected type, as at runtime: with an `int` target,
            // `-g32() * 1000000000` widens `g32()` first (`sema_expr.semaArithLeft`, N-316).
            const left_t = sema_lit.operandTarget(c, node, op, opt_target);
            var left = if (left_t != null and isNumberUnary(left_n)) try evalHint(c, left_n, left_t.?) else try eval(c, left_n);
            // An operator method that borrows its receiver for the result keeps the operand (N-36).
            var keep_left = false;
            defer if (keep_left) keepCtTemp(c, left) else c.heap.destructValue(left);
            if (op == .bitwiseOr and left.type.id() == bt.Type) {
                // `A || B` of error sets.
                const right_t = try evalType(c, right_n);
                const union_t = try cy.sema_err.unionTypes(c, left.value.asPtr(*cy.Type), left_n, right_t, right_n);
                return TypeValue.init(c.sema.type_t, Value.initPtr(union_t));
            }
            // The operand is the placeholder of an infer parameter: a value parameter of a type alias
            // that is not known yet (`[N + 1]T`). The result is not known either.
            if (cy.template.isInferPlaceholder(left)) {
                return TypeValue.init(c.sema.type_t, Value.initPtr(c.sema.infer_t));
            }
            if (left.type.kind() == .int or left.type.kind() == .raw or left.type.kind() == .float or left.type.id() == bt.EvalInt) {
                var right = try evalNumberRight(c, left.type, right_n);
                defer c.heap.destructValue(right);
                if (cy.template.isInferPlaceholder(right)) {
                    return TypeValue.init(c.sema.type_t, Value.initPtr(c.sema.infer_t));
                }
                try evalFitLit(c, &left, left_n, &right, right_n, op);
                try evalFitNumbers(c, &left, &right, right_n, op);
                return eval_bin_expr2(c, left, left_n, right, right_n, op, node);
            }

            // A text literal is an `EvalStr` and a converted value (`str(i)`) is a `str`: `'field' + str(i)` joins
            // them into an `EvalStr`, which expands to a `str` where one is expected. Two `str` values join into a `str`.
            if (op == .plus and (left.type.id() == bt.EvalStr or left.type.id() == bt.Str)) {
                const right = try eval(c, right_n);
                defer c.heap.destructValue(right);
                const r_id = right.type.id();
                if ((r_id == bt.EvalStr or r_id == bt.Str) and r_id != left.type.id()) {
                    const l = ctStrBytes(left);
                    const r = ctStrBytes(right);
                    const ascii = cy.string.isAstring(l) and cy.string.isAstring(r);
                    const res = try c.heap.init_eval_str_concat(l, r, ascii);
                    return TypeValue.init(c.sema.eval_str_t, res);
                }
                // Two `str` values (`s + s` with a parameter `s str`) are joined here. The runtime `str.+` is a host
                // function that the evaluator cannot call.
                if (r_id == bt.Str and left.type.id() == bt.Str) {
                    const l = ctStrBytes(left);
                    const r = ctStrBytes(right);
                    const res = if (cy.string.isAstring(l) and cy.string.isAstring(r))
                        try c.heap.init_astr_concat(l, r)
                    else
                        try c.heap.init_ustr_concat(l, r);
                    return TypeValue.init(c.sema.str_t, try c.heap.lift(bt.Str, res));
                }
                return eval_bin_expr2(c, left, left_n, right, right_n, op, node);
            }

            const leftTypeSym = left.type.sym();
            const sym = try c.getResolvedSymOrFail(@ptrCast(leftTypeSym), op.name(), node);
            const func_sym = try sema_call.requireFuncSym(c, sym, node);
            const res = try callFuncSymRec(c, func_sym, left_n, sema.ExprResult.initCtValue(left), &.{ right_n }, node);
            keep_left = scopeRecvOverload(func_sym);
            return res;
        },
        .or_op => {
            const left = try evalCheck(c, left_n, c.sema.bool_t);
            if (left.value.asBool()) {
                return TypeValue.init(c.sema.bool_t, Value.True);
            }
            return evalCheck(c, right_n, c.sema.bool_t);
        },
        .and_op => {
            const left = try evalCheck(c, left_n, c.sema.bool_t);
            if (!left.value.asBool()) {
                return TypeValue.init(c.sema.bool_t, Value.False);
            }
            return evalCheck(c, right_n, c.sema.bool_t);
        },
        else => {
            return c.reportErrorFmt("Inline eval: Unsupported op: `{}`\n", &.{v(op)}, node);
        },
    }
}

/// Reports a slice literal that is evaluated at compile time, as in `const names = []str{'a', 'b'}`. Its value would be
/// expanded at each use, but copies of a slice share one buffer, so writes through one copy would show in the others.
/// The fix turns the slice type into a fixed array of the same length.
fn reportSliceConst(c: *cy.Chunk, init_expr: *ast.InitExpr) !void {
    return reportSliceConst2(c, init_expr.left.cast(.slice_type), init_expr.lit.args.len, @ptrCast(init_expr));
}

/// Reports the error of `reportSliceConst` at the declared type, for `const names []str = {'a', 'b'}`.
pub fn reportSliceConstType(c: *cy.Chunk, slice_n: *ast.SliceType, right: *ast.Node) !void {
    if (right.type() != .init_lit) {
        return reportSliceConst2(c, slice_n, null, @ptrCast(slice_n));
    }
    return reportSliceConst2(c, slice_n, right.cast(.init_lit).args.len, @ptrCast(slice_n));
}

fn reportSliceConst2(c: *cy.Chunk, slice_n: *ast.SliceType, opt_len: ?usize, node: *ast.Node) !void {
    const elem = c.nodeString(slice_n.child);
    const n = opt_len orelse {
        return c.reportErrorFmt("A slice cannot be a constant, because its copies share one buffer. Use a fixed array `[N]{}`, or `global` for a value that changes.", &.{v(elem)}, node);
    };
    const fix_text = try std.fmt.allocPrint(c.alloc, "[{}]", .{n});
    defer c.alloc.free(fix_text);
    return c.reportErrorFix("A slice cannot be a constant, because its copies share one buffer. Use a fixed array `[{}]{}`, or `global` for a value that changes.", &.{v(n), v(elem)}, node, .{
        .pos = slice_n.pos,
        .end_pos = slice_n.child.pos(),
        .text = fix_text,
    });
}

fn evalStringLiteral(c: *cy.Chunk, str: []const u8, opt_target: ?*cy.Type, node: *ast.Node) !Expr {
    if (opt_target) |target_t| {
        // if (target_t.isPointer()) {
        //     const target_ptr = target_t.cast(.pointer);
        //     if (target_ptr.child_t.id() == bt.R8 or target_ptr.child_t.id() == bt.I8) {
        //         return Expr.initValue(.{
        //             .type = target_t,
        //             .value = try c.heap.newStrZ(str),
        //         });
        //     }
        // }

        if (target_t.id() == bt.EvalInt) {
            if (try sema_lit.semaTryStringLitCodepoint(c, str, 64, node)) |val| {
                return Expr.initValue(.{
                    .type = c.sema.eval_int_t,
                    .value = val,
                });
            }
        }

        // `type` is a host type with an integer layout. A code point is not a type.
        if (target_t.id() == bt.Type) {
            // Falls through to `EvalStr`.
        } else if (target_t.kind() == .int) {
            if (try sema_lit.semaTryStringLitCodepoint(c, str, target_t.cast(.int).bits, node)) |val| {
                return Expr.initValue(.{
                    .type = target_t,
                    .value = val,
                });
            }
        } else if (target_t.kind() == .raw) {
            if (try sema_lit.semaTryStringLitCodepoint(c, str, target_t.cast(.raw).bits, node)) |val| {
                return Expr.initValue(.{
                    .type = target_t,
                    .value = val,
                });
            }
        }
    }

    // Escapes are read as in a runtime string: `const Tab = '\t'` is one byte.
    const raw = c.unescapeString(str) catch |err| {
        if (err == error.InvalidEscapeSeq) return sema_lit.reportEscapeError(c, str, node);
        return err;
    };
    return Expr.initValue(.{
        .type = c.sema.eval_str_t,
        .value = try c.heap.init_eval_str(raw),
    });
}

fn accessValue(c: *cy.Chunk, recv: cy.TypeValue, name: []const u8, name_n: *ast.Node) !Expr {
    if (recv.type.id() == bt.Type) {
        const type_ = recv.value.asPtr(*cy.Type);
        const sym = try c.getResolvedSymOrFail(@ptrCast(type_.sym()), name, name_n);
        try c.checkResolvedSymIsDistinct(sym, name_n);
        return Expr.initSym(sym);
    }
    switch (recv.type.kind()) {
        .struct_t => {
            const struct_t = recv.type.cast(.struct_t);
            const field = try getStructField(c, struct_t, name, name_n);
            const src = recv.value.asPtr([*]const u8);
            const res = try c.heap.copyValue3(field.type, src + field.offset);
            return Expr.initValue2(field.type, res);
        },
        .pointer => {
            const pointer = recv.type.cast(.pointer);
            if (pointer.ref) {
                if (pointer.child_t.kind() == .struct_t) {
                    const struct_t = pointer.child_t.cast(.struct_t);
                    const field = try getStructField(c, struct_t, name, name_n);
                    const res = try c.heap.copyValue3(field.type, recv.value.asPtr([*]const u8) + field.offset);
                    return Expr.initValue2(field.type, res);
                }
            }
        },
        .borrow, .ex_borrow => {
            const child_t = recv.type.getRefLikeChild().?;
            if (child_t.kind() == .struct_t) {
                const struct_t = child_t.cast(.struct_t);
                const field = try getStructField(c, struct_t, name, name_n);
                const res = try c.heap.copyValue3(field.type, recv.value.asPtr([*]const u8) + field.offset);
                return Expr.initValue2(field.type, res);
            }
        },
        else => {}
    }
    return c.reportErrorFmt("Inline eval: Cannot access receiver. {}", &.{v(recv.type.kind())}, name_n);
}

pub fn callFuncSym(c: *cy.Chunk, sym: *cy.sym.FuncSym, pre_args: []const cy.sema_func.Argument, args: []*ast.Node, node: *ast.Node) !TypeValue {
    const res = try cy.sema_func.matchFuncSym2(c, sym, pre_args, args, true, node);
    if (res.resType != .ct_value) {
        return error.Unexpected;
    }
    return res.data.ct_value;
}

pub fn callFuncSymRec(c: *cy.Chunk, sym: *cy.sym.FuncSym, rec: *ast.Node, rec_res: sema.ExprResult,
    args: []const *ast.Node, node: *ast.Node) !TypeValue {
    const rec_arg = cy.sema_func.Argument.initReceiver(rec, rec_res);
    if (sym.first.type == .trait) {
        return c.reportErrorFmt("TODO", &.{}, node);
    } else {
        const res = try cy.sema_func.matchFuncSym2(c, sym, &.{rec_arg}, args, true, node);
        if (res.resType != .ct_value) {
            return error.Unexpected;
        }
        return res.data.ct_value;
    }
}

pub fn evalCZero(c: *cy.Chunk, type_: *cy.Type, node: *ast.Node) !Value {
    switch (type_.id()) {
        bt.Bool  => return Value.False,
        bt.R8,
        bt.I8  => return Value.initInt8(0),
        bt.R16,
        bt.I16 => return Value.initInt16(0),
        bt.R32,
        bt.F32,
        bt.I32   => return Value.initInt32(0),
        bt.R64,
        bt.I64,
        bt.F64 => return Value.initInt(0),
        else => {
            switch (type_.kind()) {
                .struct_t => {
                    const struct_t = type_.cast(.struct_t);
                    if (!struct_t.cstruct) {
                        const name = try c.sema.allocTypeName(type_);
                        defer c.alloc.free(name);
                        return c.reportErrorFmt("Cannot initialize `{}` with zeros.", &.{v(name)}, node);
                    }

                    const fields = struct_t.fields();
                    const arg_start = c.valueStack.items.len;
                    defer {
                        for (c.valueStack.items[arg_start..], 0..) |arg, i| {
                            const field = fields[i];
                            c.heap.destructValue2(field.type, arg);
                        }
                        c.valueStack.items.len = arg_start;
                    }

                    for (fields) |field| {
                        const arg = try evalCZero(c, field.type, node);
                        try c.valueStack.append(c.alloc, arg);
                    }

                    const new = try c.heap.new_object_undef(struct_t.base.id(), struct_t.size);
                    const dst = new.object.getBytePtr();

                    for (fields, 0..) |field, i| {
                        const arg = c.valueStack.items[arg_start + i];
                        try c.heap.copyValueTo2(field.type, dst + field.offset, arg);
                    }
                    return Value.initPtr(new);
                },
                // .fixed_array => {
                //     const array_t = type_.cast(.fixed_array);
                //     const args = try c.ir.allocArray(*ir.Expr, array_t.n);
                //     for (0..array_t.n) |i| {
                //         const arg = try semaCZero(c, array_t.elem_t, node);
                //         args[i] = arg.ir;
                //     }
                //     return semaFixedArray(c, type_, args, node);
                // },
                // .pointer => {
                //     const pointer = type_.cast(.pointer);
                //     if (!pointer.ref) {
                //         return c.semaConst(0, type_, node);
                //     }
                // },
                .func_ptr => {
                    const func_ptr = type_.cast(.func_ptr);
                    if (func_ptr.sig.extern_) {
                        return Value.initInt(0);
                    }
                },
                else => {},
            }
            const name = try c.sema.allocTypeName(type_);
            defer c.alloc.free(name);
            return c.reportErrorFmt("Cannot initialize `{}` with zeros.", &.{v(name)}, node);
        },
    }
}

fn evalSignedLiteral(c: *cy.Chunk, literal: []const u8, target_t: *cy.Type, base: u8, node: *ast.Node) !?Expr {
    switch (target_t.id()) {
        bt.R8 => {
            const val = try sema_lit.semaParseInt(c, u8, literal, base, node);
            return Expr.initValue(.{
                .type = c.sema.r8_t,
                .value = Value.initR8(val),
            });
        },
        bt.I8 => {
            const val = try sema_lit.semaParseInt(c, i8, literal, base, node);
            return Expr.initValue(.{
                .type = c.sema.i8_t,
                .value = Value.initInt8(val),
            });
        },
        bt.R16 => {
            const val = try sema_lit.semaParseInt(c, u16, literal, base, node);
            return Expr.initValue(.{
                .type = c.sema.r16_t,
                .value = Value.initR16(val),
            });
        },
        bt.I16 => {
            const val = try sema_lit.semaParseInt(c, i16, literal, base, node);
            return Expr.initValue(.{
                .type = c.sema.i16_t,
                .value = Value.initInt16(val),
            });
        },
        bt.R32 => {
            const val = try sema_lit.semaParseInt(c, u32, literal, base, node);
            return Expr.initValue(.{
                .type = c.sema.r32_t,
                .value = Value.initR32(val),
            });
        },
        bt.I32 => {
            const val = try sema_lit.semaParseInt(c, i32, literal, base, node);
            return Expr.initValue(.{
                .type = c.sema.i32_t,
                .value = Value.initInt32(val),
            });
        },
        bt.EvalInt => {
            // A negated literal (`case -5..5`) is signed. Before, it was parsed as `u64` and did not fit (N-93).
            const val: i64 = if (literal.len > 0 and literal[0] == '-')
                try sema_lit.semaParseInt(c, i64, literal, base, node)
            else
                @bitCast(try sema_lit.semaParseInt(c, u64, literal, base, node));
            return Expr.initValue(.{
                .type = c.sema.eval_int_t,
                .value = Value.init_eval_int(val),
            });
        },
        bt.F32 => {
            const val = try std.fmt.parseFloat(f32, literal);
            return Expr.initValue(.{
                .type = c.sema.f32_t,
                .value = Value.initFloat32(val),
            });
        },
        bt.F64 => {
            const val = try std.fmt.parseFloat(f64, literal);
            return Expr.initValue(.{
                .type = c.sema.f64_t,
                .value = Value.initFloat64(val),
            });
        },
        bt.R64 => {
            const val = try sema_lit.semaParseInt(c, u64, literal, base, node);
            return Expr.initValue(.{
                .type = c.sema.r64_t,
                .value = Value.initR64(val),
            });
        },
        else => {
            return null;
        },
    }
}

fn evalUnsignedLiteral(c: *cy.Chunk, literal: []const u8, target_t: *cy.Type, base: u8, node: *ast.Node) !?Expr {
    switch (target_t.id()) {
        bt.R8 => {
            const val = try sema_lit.semaParseInt(c, u8, literal, base, node);
            return Expr.initValue(.{
                .type = c.sema.r8_t,
                .value = Value.initR8(val),
            });
        },
        bt.I8 => {
            const val = try sema_lit.semaParseInt(c, u8, literal, base, node);
            return Expr.initValue(.{
                .type = c.sema.i8_t,
                .value = Value.initR8(val),
            });
        },
        bt.R16 => {
            const val = try sema_lit.semaParseInt(c, u16, literal, base, node);
            return Expr.initValue(.{
                .type = c.sema.r16_t,
                .value = Value.initR16(val),
            });
        },
        bt.I16 => {
            const val = try sema_lit.semaParseInt(c, u16, literal, base, node);
            return Expr.initValue(.{
                .type = c.sema.i16_t,
                .value = Value.initR16(val),
            });
        },
        bt.R32 => {
            const val = try sema_lit.semaParseInt(c, u32, literal, base, node);
            return Expr.initValue(.{
                .type = c.sema.r32_t,
                .value = Value.initR32(val),
            });
        },
        bt.I32 => {
            const val = try sema_lit.semaParseInt(c, u32, literal, base, node);
            return Expr.initValue(.{
                .type = c.sema.i32_t,
                .value = Value.initR32(val),
            });
        },
        bt.EvalInt => {
            const val = try sema_lit.semaParseInt(c, u64, literal, base, node);
            return Expr.initValue(.{
                .type = c.sema.eval_int_t,
                .value = Value.init_eval_int(@bitCast(val)),
            });
        },
        bt.F32 => {
            if (base != 10) {
                return null;
            }
            const val = try sema_lit.semaParseFloat(c, f32, literal, node);
            return Expr.initValue(.{
                .type = c.sema.f32_t,
                .value = Value.initFloat32(val),
            });
        },
        bt.F64 => {
            if (base != 10) {
                return null;
            }
            const val = try sema_lit.semaParseFloat(c, f64, literal, node);
            return Expr.initValue(.{
                .type = c.sema.f64_t,
                .value = Value.initFloat64(val),
            });
        },
        bt.R64 => {
            const val = try sema_lit.semaParseInt(c, u64, literal, base, node);
            return Expr.initValue(.{
                .type = c.sema.r64_t,
                .value = Value.initR64(val),
            });
        },
        else => {
            return null;
        },
    }
}