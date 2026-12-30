const std = @import("std");
const cy = @import("cyber.zig");
const C = @import("capi.zig");
const ast = cy.ast;
const sema = cy.sema;
const sema_init = cy.sema_init;
const sema_expr = cy.sema_expr;
const sema_lit = cy.sema_lit;
const sema_resolve = cy.sema_resolve;
const sema_stmt = cy.sema_stmt;
const cte = cy.cte;
const v = cy.fmt.v;
const Value = cy.Value;
const bt = cy.types.BuiltinTypes;
const ir = cy.ir;

// Borrows `val_`.
pub fn value(c: *cy.Chunk, val_: cy.TypeValue, target_opt: ?*cy.Type, node: *ast.Node) !sema.ExprResult {
    var val = val_;
    // A value that fits the target is new and is released after it is expanded.
    var fitted = false;
    if (target_opt) |target_t| {
        if (target_t.id() != val_.type.id()) {
            if (try cte.evalFitTarget(c, val, target_t, node)) |new| {
                val = cy.TypeValue.init(target_t, new);
                fitted = true;
            }
        }
    }
    defer if (fitted) c.heap.destructValue(val);
    switch (val.type.id()) {
        bt.Void => {
            return c.semaVoid(node);
        },
        bt.Bool => {
            if (val.value.isTrue()) {
                return c.semaTrue(node);
            } else {
                return c.semaFalse(node);
            }
        },
        bt.R8,
        bt.I8 => {
            return c.semaConst8(val.value.asU8(), val.type, node);
        },
        bt.R16,
        bt.I16 => {
            return c.semaConst16(val.value.asU16(), val.type, node);
        },
        bt.R32,
        bt.F32,
        bt.I32 => {
            return c.semaConst32(val.value.asU32(), val.type, node);
        },
        bt.R64,
        bt.F64,
        bt.I64 => {
            return c.semaConst(val.value.asUint(), val.type, node);
        },
        bt.EvalInt => {
            if (target_opt) |target_t| {
                const i = val.value.as_eval_int();
                switch (target_t.id()) {
                    bt.R8 => {
                        if (i >> 8 == 0) {
                            const u: u64 = @bitCast(i);
                            return c.semaConst8(@truncate(u), c.sema.r8_t, node);
                        }
                    },
                    bt.R16 => {
                        if (i >> 16 == 0) {
                            const u: u64 = @bitCast(i);
                            return c.semaConst16(@truncate(u), c.sema.r16_t, node);
                        }
                    },
                    bt.R32 => {
                        if (i >> 32 == 0) {
                            const u: u64 = @bitCast(i);
                            return c.semaConst32(@truncate(u), c.sema.r32_t, node);
                        }
                    },
                    else => {},
                }
            }
            return c.semaConst(@bitCast(val.value.as_eval_int()), c.sema.i64_t, node);
        },
        bt.EvalStr => {
            // Ensure ct string outlives sema.
            const slice = val.value.asPtr(*cy.heap.EvalStr).slice();
            const dupe = try c.ir.alloc.dupe(u8, slice);

            if (target_opt) |target_t| {
                if (target_t.isPointer()) {
                    const target_ptr = target_t.cast(.pointer);
                    if (target_ptr.child_t.id() == bt.R8 or target_ptr.child_t.id() == bt.I8) {
                        return c.semaRawStringAs(dupe, target_t, node);
                    }
                }
            }

            return c.semaRawString(dupe, node);
        },
        // A `str` in a const struct or array becomes a string literal again.
        bt.Str => {
            const slice = val.value.asPtr(*cy.heap.Str).slice();
            return c.semaRawString(try c.ir.alloc.dupe(u8, slice), node);
        },
        bt.Symbol => {
            const id = val.value.asSymbol();
            return c.semaConst(id, c.sema.symbol_t, node);
        },
        // `error.Name` holds the id of its symbol.
        bt.Error => {
            return c.semaConst(val.value.val, c.sema.error_t, node);
        },
        else => {
            if (cy.types.errSetOf(val.type) != null) {
                return c.semaConst(val.value.val, val.type, node);
            }
            switch (val.type.kind()) {
                .partial_vector => {
                    const vector_t = val.type.cast(.partial_vector);
                    const len = val.value.asPtr(*usize).*;
                    const args = try c.ir.allocArray(*ir.Expr, len + 1);
                    args[0] = (try sema_lit.semaConst(c, len, c.sema.i64_t, node)).ir;
                    const src = val.value.asPtr([*]const u8) + 8;

                    for (0..len) |i| {
                        const copy = try c.heap.copyValue3(vector_t.elem_t, src + i * vector_t.elem_t.size());
                        defer c.heap.destructValue2(vector_t.elem_t, copy);
                        const arg = try value(c, cy.TypeValue.init(vector_t.elem_t, copy), null, node);
                        args[i+1] = arg.ir;
                    }
                    return sema_expr.semaPartialVector(c, val.type, args, node);
                },
                .vector => {
                    const vector_t = val.type.cast(.vector);
                    const args = try c.ir.allocArray(*ir.Expr, vector_t.n);
                    const src = val.value.asPtr([*]const u8);

                    for (0..vector_t.n) |i| {
                        const copy = try c.heap.copyValue3(vector_t.elem_t, src + i * vector_t.elem_t.size());
                        defer c.heap.destructValue2(vector_t.elem_t, copy);
                        const arg = try value(c, cy.TypeValue.init(vector_t.elem_t, copy), null, node);
                        args[i] = arg.ir;
                    }
                    return sema_expr.semaVector(c, val.type, args, node);
                },
                .enum_t => {
                    return c.semaConst(val.value.val, val.type, node);
                },
                .func_sym => {
                    // `const K = h`: the same as the name of the function.
                    return cy.sema_call.sema_func_sym(c, val.value.asPtr(*cy.Func), false, target_opt, node);
                },
                .option => {
                    // A constant used where an option is expected (`var d ?Duration = Timeout`, a `?Duration`
                    // field): `none`, or the payload expanded and wrapped.
                    const option = val.type.cast(.option);
                    if (option.zero_union) {
                        if (val.value.val == 0) {
                            return c.semaConst(0, val.type, node);
                        }
                        // The value is the payload (a reference).
                        const inner = try value(c, cy.TypeValue.init(option.child_t, val.value), null, node);
                        return sema_init.semaWrapSome(c, option, inner, node);
                    }
                    // A tag of 8 bytes, then the payload.
                    const src = val.value.asPtr([*]const u8);
                    if (@as(*const i64, @ptrCast(@alignCast(src))).* == 0) {
                        return sema_expr.semaNone(c, val.type, node);
                    }
                    const payload_t = option.child_t;
                    const copy = try c.heap.copyValue3(payload_t, src + option.fields()[1].offset);
                    defer c.heap.destructValue2(payload_t, copy);
                    const inner = try value(c, cy.TypeValue.init(payload_t, copy), null, node);
                    return sema_init.semaWrapSome(c, option, inner, node);
                },
                .choice => {
                    // A tag of 8 bytes, then the payload of the case: `const CM = Shape.mid(7)`.
                    const choice_t = val.type.cast(.choice);
                    const src = val.value.asPtr([*]const u8);
                    const tag: u32 = @intCast(@as(*const i64, @ptrCast(@alignCast(src))).*);
                    const case = choice_t.getCaseByTag(tag);
                    if (case.payload_t.id() == bt.Void) {
                        return sema_init.semaInitChoiceNoPayload(c, case, node);
                    }
                    const copy = try c.heap.copyValue3(case.payload_t, src + choice_t.fields_arr[1].offset);
                    defer c.heap.destructValue2(case.payload_t, copy);
                    const payload = try value(c, cy.TypeValue.init(case.payload_t, copy), case.payload_t, node);
                    return sema_init.semaInitChoice(c, val.type, case.idx, case.val, payload, node);
                },
                .borrow => {
                    // Only emit if address is 0.
                    if (val.value.val == 0) {
                        return c.semaConst(0, val.type, node);
                    }
                },
                .pointer => {
                    // Should be ok to allow pointer as const as long as pointers are forbidden in sandbox mode.
                    return c.semaConst(@intFromPtr(val.value.ptr), val.type, node);
                },
                .func_ptr => {
                    if (val.type.cast(.func_ptr).sig.extern_) {
                        if (val.value.val == 0) {
                            return c.semaConst(0, val.type, node);
                        }
                    }
                },
                .struct_t => {
                    // TODO: Only emit nested IR if type is determined to contain pointer values
                    //       or values that depend on heap memory.
                    //       Otherwise, it should simply read a copy from static data.
                    const struct_t = val.type.cast(.struct_t);
                    std.debug.assert(val.type.isResolved());

                    const fields = struct_t.fields();
                    const ir_args = try c.ir.allocArray(*ir.Expr, fields.len);
                    const src = val.value.asPtr([*]const u8);

                    for (fields, 0..) |field, i| {
                        const copy = try c.heap.copyValue3(field.type, src + field.offset);
                        defer c.heap.destructValue2(field.type, copy);
                    
                        const arg = try value(c, cy.TypeValue.init(field.type, copy), null, node);
                        ir_args[i] = arg.ir;
                    }

                    const res = try c.ir.newExpr(.init, @ptrCast(struct_t), node, .{
                        .nargs = @as(u32, @intCast(struct_t.fields_len)),
                        .args = ir_args.ptr,
                    });
                    // A new value, as a struct literal is: an option can take it without a copy.
                    return sema.ExprResult.initOwned(res);
                },
                else => {},
            }
            const type_n = try c.sema.allocTypeName(val.type);
            defer c.alloc.free(type_n);
            return c.reportErrorFmt("A compile-time value of the type `{}` cannot be expanded here.", &.{v(type_n)}, node);
        },
    }
}

pub fn evalTopStmts(c: *cy.Chunk, stmts: []const *ast.Node) !void {
    for (stmts) |stmt| {
        switch (stmt.type()) {
            .trait_decl,
            .struct_decl,
            .cstruct_decl,
            .cunion_decl,
            .passStmt,
            .const_decl,
            .global_decl,
            .custom_type_decl,
            .type_alias_decl,
            .template,
            .enumDecl,
            .use_alias,
            .import_stmt,
            .funcDecl => {
                // Nop.
            },
            .ct_stmt => {
                const ct_stmt = stmt.cast(.ct_stmt);
                try evalStmt(c, ct_stmt);
            },
            else => {
                if (c.compiler.main_chunk != c) {
                    return c.reportError("Only compile-time statements are allowed here.", stmt);
                }
            },
        }
    }
}

pub fn evalStmts(c: *cy.Chunk, stmts: []const *ast.Node) anyerror!void {
    const ctx = sema_resolve.getResolveContext(c);
    if (ctx.allow_rt_stmts) {
        // Function body evaluation.
        for (stmts) |stmt| {
            switch (stmt.type()) {
                .trait_decl,
                .struct_decl,
                .cstruct_decl,
                .cunion_decl,
                .const_decl,
                .global_decl,
                .custom_type_decl,
                .type_alias_decl,
                .use_alias,
                .import_stmt,
                .template,
                .enumDecl,
                .funcDecl => {
                    return c.reportError("A declaration is not allowed here.", stmt);
                },
                else => {
                    try sema_stmt.semaStmt(c, stmt);
                },
            }
        }
    } else {
        for (stmts) |stmt| {
            switch (stmt.type()) {
                .trait_decl,
                .struct_decl,
                .cstruct_decl,
                .cunion_decl,
                .passStmt,
                .const_decl,
                .global_decl,
                .custom_type_decl,
                .type_alias_decl,
                .template,
                .enumDecl,
                .use_alias,
                .funcDecl => {
                    // Nop.
                },
                .ct_stmt => {
                    const ct_stmt = stmt.cast(.ct_stmt);
                    try evalStmt(c, ct_stmt);
                },
                .import_stmt => {
                    try sema_resolve.declareUseImport(c, stmt.cast(.import_stmt));
                },
                else => {
                    return c.reportError("Only compile-time statements are allowed here.", stmt);
                },
            }
        }
    }
}

pub fn switchCaseInner(c: *cy.Chunk, case_stmt: *ast.CaseStmt, _: ?*anyopaque, _: ?*cy.Type) anyerror!void {
    // Outside of a function body there is no block to add a runtime statement to. `evalStmts` reports it.
    try evalStmts(c, case_stmt.body_data.block.slice());
}

fn forRangeInner(c: *cy.Chunk, for_range: *ast.ForRangeStmt, _: ?*anyopaque) anyerror!bool {
    // The body is checked once for each iteration, always in the same block. So no statement of the body is the
    // last use of a local of the block (`sema_call.reuseSliceBuffer`).
    const saved_ctx = c.stmt_ctx;
    c.stmt_ctx = .{};
    defer c.stmt_ctx = saved_ctx;
    try evalStmts(c, for_range.stmts);
    return true;
}

pub fn evalStmt(c: *cy.Chunk, ct_stmt: *ast.ComptimeStmt) !void {
    switch (ct_stmt.child.type()) {
        .if_stmt => {
            try ifStmt(c, ct_stmt.child.cast(.if_stmt));
        },
        .if_unwrap_stmt => {
            try ifUnwrapStmt(c, ct_stmt.child.cast(.if_unwrap_stmt));
        },
        .switch_stmt => {
            try cte.switchStmt(c, ct_stmt.child.cast(.switch_stmt), true, switchCaseInner, null, null);
        },
        .var_decl => {
            try cte.localDecl(c, ct_stmt.child.cast(.var_decl));
        },
        .multi_stmt => {
            // `#a, b := 1, 2` declares `a` and then `b`, like `#a := 1` and `#b := 2`.
            const multi = ct_stmt.child.cast(.multi_stmt);
            if (!multi.decl) {
                return c.reportError("A compile-time variable cannot be assigned. Declare another one: `#b := ...`.", @ptrCast(ct_stmt));
            }
            for (multi.stmts) |stmt| {
                try cte.localDecl(c, stmt.cast(.var_decl));
            }
        },
        .assign_stmt, .op_assign_stmt => {
            return c.reportError("A compile-time variable cannot be assigned. Declare another one: `#b := ...`.", @ptrCast(ct_stmt));
        },
        .for_range_stmt => {
            try cte.forRangeStmt(c, ct_stmt.child.cast(.for_range_stmt), forRangeInner, null);
        },
        .exprStmt => {
            const expr_stmt = ct_stmt.child.cast(.exprStmt);
            const val = try cte.eval(c, expr_stmt.child);
            defer c.heap.destructValue(val);
        },
        else => {
            return c.reportErrorFmt("This compile-time statement is not supported: {}.", &.{v(ct_stmt.child.type())}, @ptrCast(ct_stmt));
        },
    }
}

pub fn ifStmt(c: *cy.Chunk, if_stmt: *ast.IfStmt) !void {
    const cond_res = try cte.evalCheck(c, if_stmt.cond, c.sema.bool_t);
    if (cond_res.value.asBool()) {
        const start = try pushCtBlock(c, @ptrCast(if_stmt));
        try evalStmts(c, if_stmt.stmts);
        try popInlineCtBlock(c, start);
        return;
    }
    try elseBlocks(c, if_stmt.else_blocks);
}

/// `#if <opt> |x|:` where `<opt>` is a compile-time optional.
/// Binds `x` as a compile-time variable for the block when the optional has a value.
pub fn ifUnwrapStmt(c: *cy.Chunk, stmt: *ast.IfUnwrapStmt) !void {
    const opt = try cte.eval(c, stmt.opt);
    defer c.heap.destructValue(opt);
    if (opt.type.kind() != .option) {
        return c.reportErrorFmt("Expected an option type, found `{}`.", &.{v(opt.type.name())}, stmt.opt);
    }
    const option_t = opt.type.cast(.option);
    if (try c.heap.unwrap_option_or(option_t, opt.value)) |unwrapped| {
        if (stmt.unwrap.type() != .ident) {
            c.heap.destructValue2(option_t.child_t, unwrapped);
            return c.reportErrorFmt("Unsupported unwrap declaration: {}", &.{v(stmt.unwrap.type())}, stmt.unwrap);
        }
        const start = try pushCtBlock(c, @ptrCast(stmt));
        try cte.localDecl2(c, stmt.unwrap.cast(.ident).name.slice(), option_t.child_t, unwrapped, stmt.unwrap);
        try evalStmts(c, stmt.stmts);
        try popInlineCtBlock(c, start);
        return;
    }
    try elseBlocks(c, stmt.else_blocks);
}

fn elseBlocks(c: *cy.Chunk, else_blocks: []*ast.Node) !void {
    for (else_blocks) |ct_else| {
        if (ct_else.type() != .ct_stmt) {
            return c.reportErrorFmt("Expected a compile-time `else`.", &.{}, ct_else);
        }
        const else_b = ct_else.cast(.ct_stmt).child;
        if (else_b.type() == .elseif_block) {
            const else_ = else_b.cast(.elseif_block);
            if (else_.unwrap) |unwrap| {
                // `#else opt |x|:`, like `#if opt |x|:` (`ifUnwrapStmt`).
                const opt = try cte.eval(c, else_.cond);
                defer c.heap.destructValue(opt);
                if (opt.type.kind() != .option) {
                    return c.reportErrorFmt("Expected an option type, found `{}`.", &.{v(opt.type.name())}, else_.cond);
                }
                const option_t = opt.type.cast(.option);
                const unwrapped = (try c.heap.unwrap_option_or(option_t, opt.value)) orelse continue;
                if (unwrap.type() != .ident) {
                    c.heap.destructValue2(option_t.child_t, unwrapped);
                    return c.reportErrorFmt("Unsupported unwrap declaration: {}", &.{v(unwrap.type())}, unwrap);
                }
                const start = try pushCtBlock(c, @ptrCast(else_b));
                try cte.localDecl2(c, unwrap.cast(.ident).name.slice(), option_t.child_t, unwrapped, unwrap);
                try evalStmts(c, else_.stmts);
                try popInlineCtBlock(c, start);
                return;
            }
            const cond_res = try cte.evalCheck(c, else_.cond, c.sema.bool_t);
            if (!cond_res.value.asBool()) {
                continue;
            }
            const start = try pushCtBlock(c, @ptrCast(else_b));
            try evalStmts(c, else_.stmts);
            try popInlineCtBlock(c, start);
        } else {
            const else_ = else_b.cast(.else_block);
            const start = try pushCtBlock(c, @ptrCast(else_b));
            try evalStmts(c, else_.stmts);
            try popInlineCtBlock(c, start);
        }
        return;
    }
}

fn pushCtBlock(c: *cy.Chunk, node: *ast.Node) !usize {
    _ = node;
    // Each `#for` iteration and `#if` block analyzes its nodes anew, with other compile-time values.
    c.ct_block_gen +%= 1;
    const ctx = sema_resolve.getResolveContext(c);
    return ctx.pushCtBlock();
}

fn popInlineCtBlock(c: *cy.Chunk, local_start: usize) !void {
    const ctx = sema_resolve.getResolveContext(c);
    ctx.popCtBlock(c, local_start);
}
