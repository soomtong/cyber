const std = @import("std");
const cy = @import("cyber.zig");
const ir = cy.ir;
const bt = cy.types.BuiltinTypes;
const fmt = cy.fmt;
const v = fmt.v;
const ast = cy.ast;
const Sym = cy.Sym;
const sema = cy.sema;
const sema_local = cy.sema_local;
const sema_borrow = cy.sema_borrow;
const sema_call = cy.sema_call;
const sema_expr = cy.sema_expr;
const sema_access = cy.sema_access;
const sema_move = cy.sema_move;
const sema_lit = cy.sema_lit;
const sema_resolve = cy.sema_resolve;

pub fn semaTupleInit(c: *cy.Chunk, type_: *cy.Type, fields: []const cy.types.Field, lit: *ast.InitLit) !sema.ExprResult {
    if (lit.args.len != fields.len) {
        return c.reportErrorFmt("Expected {} arguments, found {}.", &.{v(fields.len), v(lit.args.len)}, @ptrCast(lit));
    }

    const args = try c.ir.allocArray(*ir.Expr, fields.len);
    var owner: ?sema.LocalId = null;
    {
        // An element is evaluated before a statement that a later element adds (`seqFlush`).
        const seq_start = c.seq_pending.items.len;
        defer sema_move.seqPop(c, seq_start);
        const held_start = c.call_arg_borrows.items.len;
        defer c.call_arg_borrows.items.len = @min(c.call_arg_borrows.items.len, held_start);
        const parts_start = c.literal_parts.items.len;
        defer c.literal_parts.items.len = parts_start;
        const record_borrows = c.scope_start_lit == @as(*ast.Node, @ptrCast(lit));
        for (fields, 0..) |field, i| {
            // A positional value initializes the field as `T{name: ...}` does, so a `-` field is private here too.
            try cy.module.check_sym_visible(c, @ptrCast(field.sym), lit.args.ptr[i]);
            const pending_start = c.borrow_pending.items.len;
            var arg = try c.semaExprCstr(lit.args.ptr[i], field.type);
            const part_owner = sema_borrow.borrowOwner(c, arg);
            if (field.type.info.borrow_only) {
                try sema_borrow.holdIfBorrow(c, arg, lit.args.ptr[i]);
                try sema_borrow.noteBorrowValue(c, arg);
                owner = sema_borrow.shorterOwner(c, owner, sema_borrow.borrowOwner(c, arg));
            }
            if (record_borrows and field.type.info.borrow_only) {
                try c.scope_start_borrows.append(c.alloc, .{
                    .owner = sema_borrow.borrowOwner(c, arg),
                    .ex = field.type.info.ex_borrow,
                    .node = lit.args.ptr[i],
                });
            }
            arg = try sema_move.semaOwn(c, arg, lit.args.ptr[i]);
            try sema_borrow.addLiteralPart(c, parts_start, arg.ir, part_owner, pending_start, lit.args.ptr[i]);
            args[i] = arg.ir;
            try sema_move.seqPush(c, &args[i], true, lit.args.ptr[i]);
        }
        try sema_move.seqSettle(c, seq_start);
    }

    const init = try c.ir.newExpr(.init, type_, @ptrCast(lit), .{
        .nargs = @as(u32, @intCast(fields.len)), .args = args.ptr,
    });
    if (c.scope_start_lit == @as(*ast.Node, @ptrCast(lit))) c.scope_start_lit_ir = init;
    var res = sema.ExprResult.initOwned(init);
    res.data.value.parent_local = owner;
    return res;
}

pub fn semaInitPartialVector(c: *cy.Chunk, vector_t: *cy.types.PartialVector, init_n: *ast.InitLit) !sema.ExprResult {
    const nargs = init_n.args.len;
    if (nargs > vector_t.n) {
        return c.reportErrorFmt("Expected at most `{}` elements, found `{}`.", &.{v(vector_t.n), v(nargs)}, @ptrCast(init_n));
    }
    const args = try c.ir.allocArray(*ir.Expr, nargs + 1);
    args[0] = (try sema_lit.semaConst(c, nargs, c.sema.i64_t, @ptrCast(init_n))).ir;
    var owner: ?sema.LocalId = null;
    {
        const seq_start = c.seq_pending.items.len;
        defer sema_move.seqPop(c, seq_start);
        const parts_start = c.literal_parts.items.len;
        defer c.literal_parts.items.len = parts_start;
        for (init_n.args.slice(), 0..) |arg_n, i| {
            const pending_start = c.borrow_pending.items.len;
            var arg = try c.semaExprCstr(arg_n, vector_t.elem_t);
            const part_owner = sema_borrow.borrowOwner(c, arg);
            owner = try noteElemOwner(c, owner, vector_t.elem_t, arg);
            arg = try sema_move.semaOwn(c, arg, arg_n);
            try sema_borrow.addLiteralPart(c, parts_start, arg.ir, part_owner, pending_start, arg_n);
            args[i+1] = arg.ir;
            try sema_move.seqPush(c, &args[i+1], true, arg_n);
        }
        try sema_move.seqSettle(c, seq_start);
    }
    var res = try sema_expr.semaPartialVector(c, &vector_t.base, args, @ptrCast(init_n));
    if (res.resType == .value) res.data.value.parent_local = owner;
    return res;
}

/// Notes an element of a vector literal of borrows (`[2]&int{&y, &x}`) and returns the owner of the vector so far. The
/// element borrows from its owner, like a field of a struct literal. The vector lives as long as the owner that goes
/// out of scope first, and the other owners are its loans.
fn noteElemOwner(c: *cy.Chunk, cur: ?sema.LocalId, elem_t: *cy.Type, arg: sema.ExprResult) !?sema.LocalId {
    if (!elem_t.info.borrow_only) return cur;
    const arg_owner = sema_borrow.borrowOwner(c, arg);
    try sema_borrow.noteBorrowValue(c, arg);
    return sema_borrow.shorterOwner(c, cur, arg_owner);
}

pub fn semaInitVector(c: *cy.Chunk, vector_t: *cy.types.Vector, init_n: *ast.InitLit) !sema.ExprResult {
    const nargs = init_n.args.len;
    const args = try c.ir.allocArray(*ir.Expr, nargs);
    var owner: ?sema.LocalId = null;
    {
        const seq_start = c.seq_pending.items.len;
        defer sema_move.seqPop(c, seq_start);
        const parts_start = c.literal_parts.items.len;
        defer c.literal_parts.items.len = parts_start;
        for (init_n.args.slice(), 0..) |arg_n, i| {
            const pending_start = c.borrow_pending.items.len;
            var arg = try c.semaExprCstr(arg_n, vector_t.elem_t);
            const part_owner = sema_borrow.borrowOwner(c, arg);
            owner = try noteElemOwner(c, owner, vector_t.elem_t, arg);
            arg = try sema_move.semaOwn(c, arg, arg_n);
            try sema_borrow.addLiteralPart(c, parts_start, arg.ir, part_owner, pending_start, arg_n);
            args[i] = arg.ir;
            try sema_move.seqPush(c, &args[i], true, arg_n);
        }
        try sema_move.seqSettle(c, seq_start);
    }

    const loc = try c.ir.newExpr(.init, @ptrCast(vector_t), @ptrCast(init_n), .{
        .nargs = @intCast(nargs), .args = args.ptr,
    });
    var res = sema.ExprResult.initOwned(loc);
    res.data.value.parent_local = owner;
    return res;
}

pub fn semaInitGenericArray(c: *cy.Chunk, generic_t: *cy.types.GenericVector, init_n: *ast.InitLit) !sema.ExprResult {
    const array_t = try sema.getVectorType(c, generic_t.elem_t, @intCast(init_n.args.len));
    return semaInitVector(c, array_t.cast(.vector), init_n);
}

/// Emits the default initializer. Ignores `@init_record`.
pub fn semaInitStruct(c: *cy.Chunk, struct_t: *cy.types.Struct, initializer: *ast.InitLit) !sema.ExprResult {
    const node: *ast.Node = @ptrCast(initializer);
    const sym = struct_t.base.sym();

    // Set up a temp buffer to map initializer entries to type fields.
    const fieldsDataStart = c.listDataStack.items.len;
    try c.listDataStack.resize(c.alloc, c.listDataStack.items.len + struct_t.fields_len);
    defer c.listDataStack.items.len = fieldsDataStart;

    const undecl_start = c.listDataStack.items.len;
    _ = undecl_start;

    // Initially null, so that a linear scan finds the fields that the initializer does not name.
    const fieldNodes = c.listDataStack.items[fieldsDataStart..];
    @memset(fieldNodes, .{ .node = null });

    for (initializer.args.slice()) |arg| {
        if (arg.type() != .keyValue) {
            return c.reportError("Expected a key and a value.", arg);
        }
        const pair = arg.cast(.keyValue);
        const fieldName = pair.key.nameOrNull() orelse {
            return c.reportError("Expected a field name.", pair.key);
        };
        const info = try sema_access.checkSymInitField(c, @ptrCast(sym), fieldName, pair.key);
        // if (info.use_get_method) {
        //     try c.listDataStack.append(c.alloc, .{ .node = entryId });
        //     entryId = entry.next();
        //     continue;
        // }

        fieldNodes[info.idx] = .{ .node = pair.value };
    }

    const ir_args = try c.ir.allocArray(*ir.Expr, struct_t.fields_len);

    // A field value is evaluated before a statement that the value of a later field adds (`seqFlush`).
    // The order is the order of the fields in the type.
    const seq_start = c.seq_pending.items.len;
    errdefer sema_move.seqPop(c, seq_start);
    const held_start = c.call_arg_borrows.items.len;
    defer c.call_arg_borrows.items.len = @min(c.call_arg_borrows.items.len, held_start);
    const parts_start = c.literal_parts.items.len;
    defer c.literal_parts.items.len = parts_start;
    // The owner that goes out of scope first among those that the borrow fields borrow from.
    var owner: ?sema.LocalId = null;
    for (0..fieldNodes.len) |i| {
        const item = c.listDataStack.items[fieldsDataStart+i];
        const fieldT = struct_t.fields_ptr[i].type;
        if (item.node == null) {
            if (struct_t.fields_ptr[i].init_n != null) {
                ir_args[i] = (try semaFieldDefault(c, struct_t, i)).ir;
            } else {
                if (!struct_t.cstruct) {
                    return c.reportErrorFmt("The field `{}` has no default value and must be initialized.", &.{v(struct_t.fields_ptr[i].sym.head.name())}, node);
                }
                ir_args[i] = (try sema_lit.semaCZero(c, fieldT, node)).ir;
            }
        } else {
            const pending_start = c.borrow_pending.items.len;
            var arg = try c.semaExprCstr(item.node.?, fieldT);
            const part_owner = sema_borrow.borrowOwner(c, arg);
            if (fieldT.info.borrow_only) {
                // A later field cannot move what this one borrows (`V{r: &m, o: move m}`).
                try sema_borrow.holdIfBorrow(c, arg, item.node.?);
                try sema_borrow.noteBorrowValue(c, arg);
                owner = sema_borrow.shorterOwner(c, owner, sema_borrow.borrowOwner(c, arg));
            }
            arg = try sema_move.semaOwn(c, arg, item.node.?);
            try sema_borrow.addLiteralPart(c, parts_start, arg.ir, part_owner, pending_start, item.node.?);
            ir_args[i] = arg.ir;
            try sema_move.seqPush(c, &ir_args[i], true, item.node.?);
        }
    }
    try sema_move.seqSettle(c, seq_start);
    sema_move.seqPop(c, seq_start);

    const loc = try c.ir.newExpr(.init, @ptrCast(struct_t), node, .{
        .nargs = @as(u32, @intCast(struct_t.fields_len)),
        .args = ir_args.ptr,
    });
    var res = sema.ExprResult.initOwned(loc);
    res.data.value.parent_local = owner;
    return res;
}

/// Checks the default value of the field `idx` where a struct literal leaves it out. The names in the default are
/// looked up in the struct's declaration (its module and template parameters), not among the locals of the literal's
/// code.
///
/// The value is owned, like the value of an explicit field, so each literal gets its own value. A default that reads a
/// place (`s str = G`) is copied, and a `NoCopy` one is an error.
pub fn semaFieldDefault(c: *cy.Chunk, struct_t: *cy.types.Struct, idx: usize) !sema.ExprResult {
    const field = struct_t.fields_ptr[idx];
    try sema_resolve.pushSymResolveContext(c, @ptrCast(struct_t.base.sym()), field.init_n);
    defer sema_resolve.popResolveContext(c);
    const prev_hide = c.hide_locals_below;
    c.hide_locals_below = c.semaProcs.items.len;
    defer c.hide_locals_below = prev_hide;
    const res = try sema_expr.semaExprCstr(c, field.init_n.?, field.type);
    return sema_move.semaOwn(c, res, field.init_n.?);
}

/// Makes a value of `struct_t` from the record literal `initializer`, with the `@init_record` of the type when it has
/// one.
pub fn semaObjectInit2(c: *cy.Chunk, struct_t: *cy.types.Struct, initializer: *ast.InitLit) !sema.ExprResult {
    const sym = struct_t.base.sym();
    if (try c.getResolvedSym(@ptrCast(sym), "@init_record", @ptrCast(initializer))) |init_pairs| {
        return semaInitRecord(c, init_pairs, initializer);
    }
    return semaInitStruct(c, struct_t, initializer);
}

pub fn semaInitExpr(c: *cy.Chunk, node: *ast.InitExpr, cstr: sema.Cstr) !sema.ExprResult {
    const left = try c.semaExprSkipSym(node.left, .{});
    if (left.resType != .sym) {
        return c.reportError("Expected a type for the initializer.", node.left);
    }

    const sym = left.data.sym.resolved();
    switch (sym.type) {
        .type => {
            const type_sym = sym.cast(.type);
            const type_ = type_sym.type;
            return semaInitLitTarget(c, node.lit, type_, false, cstr.assign_to_local);
        },
        .enum_case => {
            const str = c.nodeString(node.left);
            return c.reportErrorFmt("Cannot initialize enum case `{}`.", &.{v(str)}, node.left);
        },
        .union_case => {
            const str = c.nodeString(node.left);
            return c.reportErrorFmt("Cannot initialize cunion case `{}`.", &.{v(str)}, node.left);
        },
        .choice_case => {
            const str = c.nodeString(node.left);
            return c.reportErrorFmt("Cannot initialize choice case `{}`.", &.{v(str)}, node.left);
        },
        .template => {
            const str = c.nodeString(node.left);
            return c.reportErrorFmt("Expected a type, found a type template. Expand `{}` to a type.", &.{v(str)}, node.left);
        },
        else => {
            const str = c.nodeString(node.left);
            return c.reportErrorFmt("Cannot initialize `{}`.", &.{v(str)}, node.left);
        }
    }
}

pub fn semaInitLitTarget(c: *cy.Chunk, init_lit: *ast.InitLit, target_t: *cy.Type, return_infer_error: bool, assign_to_local: bool) !sema.ExprResult {
    const node: *ast.Node = @ptrCast(init_lit);
    if (target_t.sym().instance) |instance| {
        if (assign_to_local) {
            if (sema.isSpanLike(c, target_t)) {
                // Overrides `Span[T].init_sequence` (and that of `ConstSpan[T]`) and extends the lifetime of the
                // vector.
                const elem_t = instance.params[0].asPtr(*cy.Type);
                if (isLargeLit(elem_t, init_lit.args.len)) {
                    const elem_name = try c.sema.allocTypeName(elem_t);
                    defer c.alloc.free(elem_name);
                    return c.reportErrorFmt("A span literal that a local keeps holds its elements in the function frame, which can take at most 65535 bytes. {} elements of `{}` need more. Keep them in a list (`xs := []{}{...}`) and take a span of it (`xs.span()`).", &.{v(init_lit.args.len), v(elem_name), v(elem_name)}, node);
                }

                const vec_t = try sema.getVectorType(c, elem_t, @intCast(init_lit.args.len));
                const vec_var = try sema_local.reserveLocalName(c, "_vec", vec_t, true, true, node);
                // `_vec` is declared now and set below. An element can declare hidden locals (the temporary of
                // `'a' + str(1)`), and the IR locals have to be declared in the order they were reserved. `_vec` stays
                // dead until it is set.
                const vec_id = c.varStack.items[vec_var].inner.local.id;
                const vec_decl = try c.ir.pushStmt(.declare_local, node, .{
                    .name_ptr = c.varStack.items[vec_var].namePtr,
                    .name_len = @as(u16, @intCast(c.varStack.items[vec_var].nameLen)),
                    .decl_t = vec_t,
                    .id = vec_id,
                    .init = null,
                });
                c.varStack.items[vec_var].inner.local.declIrStart = vec_decl;
                c.varStack.items[vec_var].type = .dead;

                const args = try c.ir.allocArray(*ir.Expr, init_lit.args.len);
                {
                    // An element is evaluated before a statement that a later element adds (`seqFlush`).
                    const seq_start = c.seq_pending.items.len;
                    defer sema_move.seqPop(c, seq_start);
                    for (init_lit.args.slice(), 0..) |arg, i| {
                        var res = try c.semaExprTarget(arg, elem_t);
                        if (res.type.info.borrow_only) {
                            // The vector outlives the statement, a temporary does not (`[&][&]int{{1, 2}}`).
                            if (sema_borrow.borrowOwner(c, res)) |owner| {
                                if (c.varStack.items[owner].lifetime.kind == .temp) {
                                    return c.reportError("An element of a `[&]T` literal kept in a local cannot borrow from a temporary value. Keep the value in a local first.", arg);
                                }
                            }
                        }
                        res = try sema_move.semaOwn(c, res, arg);
                        args[i] = res.ir;
                        try sema_move.seqPush(c, &args[i], true, arg);
                    }
                    try sema_move.seqSettle(c, seq_start);
                }

                const vec_init = try sema_expr.semaVector(c, vec_t, args, node);
                _ = try c.ir.pushStmt(.set_local, node, .{
                    .id = vec_id,
                    .right = vec_init.ir,
                });
                c.varStack.items[vec_var].decl_t = vec_t;
                c.varStack.items[vec_var].type = .local;
                if (c.compiler.record_refs) cy.refs.recordLocalType(c, &c.varStack.items[vec_var]);

                const vec = try sema_expr.semaLocal(c, vec_var, node);
                const borrow_t = try sema.getBorrowType(c, elem_t);
                const addr_of = try c.ir.newExpr(.address_of, borrow_t, node, .{
                    .expr = vec.ir,
                });
                const borrow = sema.ExprResult.init2(addr_of);

                var res = try sema_span(c, target_t, borrow, @intCast(args.len), node);
                res.data.value.has_aux_local = true;
                return res;
            }
        }
        if (instance.getSymTemplate() == c.sema.as_span_tmpl) {
            // Default to Slice[T].
            const elem_t = instance.params[0].asPtr(*cy.Type);
            const slice_t = try sema.get_slice_type(c, elem_t);
            const init_seq = (try c.getResolvedSym(@ptrCast(slice_t.sym()), "@init_sequence", node)).?;
            return semaInitSequence(c, init_seq, init_lit);
        }
    }

    if (init_lit.array_like) {
        if (try c.getResolvedSym(@ptrCast(target_t.sym()), "@init_sequence", node)) |init_seq| {
            return semaInitSequence(c, init_seq, init_lit);
        }
        if (init_lit.args.len == 0) {
            if (try c.getResolvedSym(@ptrCast(target_t.sym()), "@init_record", node)) |init_pairs| {
                return semaInitRecord(c, init_pairs, init_lit);
            }
        }
    } else {
        if (try c.getResolvedSym(@ptrCast(target_t.sym()), "@init_record", node)) |init_pairs| {
            return semaInitRecord(c, init_pairs, init_lit);
        }
    }

    switch (target_t.kind()) {
        .struct_t => b: {
            const struct_t = target_t.cast(.struct_t);
            if (init_lit.array_like) {
                if (struct_t.tuple) {
                    return c.semaTupleInit(target_t, struct_t.fields(), init_lit);
                } else if (init_lit.args.len > 0) {
                    if (!return_infer_error) {
                        return c.reportError("Expected an initializer with fields.", @ptrCast(init_lit));
                    }
                    break :b;
                }
            }
            return c.semaObjectInit2(struct_t, init_lit);
        },
        .enum_t => {
            return c.reportErrorFmt("An enum value is one of its cases. An initializer cannot make one.", &.{}, @ptrCast(init_lit));
        },
        .c_union => {
            if (init_lit.args.len > 0) {
                return c.reportError("A `cunion` type only takes an empty initializer.", @ptrCast(init_lit));
            }
            return sema_lit.semaCZero(c, target_t, @ptrCast(init_lit));
        },
        .result => {
            const result_t = target_t.cast(.result);
            return semaInitLitTarget(c, init_lit, result_t.child_t, return_infer_error, false);
        },
        .vector => {
            const vec_t = target_t.cast(.vector);
            if (vec_t.n != init_lit.args.len) {
                if (return_infer_error) {
                    return sema.ExprResult.initInferError(error.InitLit);
                }
                const type_name = try c.sema.allocTypeName(target_t);
                defer c.alloc.free(type_name);
                return c.reportErrorFmt("`{}` takes {} elements, found {}. Write `[N]T(v)` for `N` copies of `v`, or `[_]T{...}` to count the elements.", &.{ v(type_name), v(vec_t.n), v(init_lit.args.len) }, @ptrCast(init_lit));
            }
            return semaInitVector(c, vec_t, init_lit);
        },
        .partial_vector => {
            return semaInitPartialVector(c, target_t.cast(.partial_vector), init_lit);
        },
        .generic_vector => {
            return semaInitGenericArray(c, target_t.cast(.generic_vector), init_lit);
        },
        else => {},
    }

    if (return_infer_error) {
        return sema.ExprResult.initInferError(error.InitLit);
    } else {
        const type_name = try c.sema.allocTypeName(target_t);
        defer c.alloc.free(type_name);
        if (target_t.kind() == .choice) {
            return c.reportErrorFmt("`{}` is a choice, and `{...}` does not make a choice. Name a case and pass its payload: `.case(value)`.", &.{v(type_name)}, @ptrCast(init_lit));
        }
        return c.reportErrorFmt("Cannot make a value of type `{}` from this initializer.", &.{v(type_name)}, @ptrCast(init_lit));
    }
}

fn sema_object(c: *cy.Chunk, impl: sema.ExprResult, node: *ast.Node) !sema.ExprResult {
    var b: InitBuilder = .{ .c = c };
    try b.begin(c.sema.object_t, 1, node);
    const impl_ptr = try sema_expr.semaBitcast(c, impl, c.sema.ptr_void_t, node);
    try b.pushArg(impl_ptr, node);
    const loc = b.end();
    return sema.ExprResult.initOwned(loc);
}

fn semaInitPair(c: *cy.Chunk, pair_t: *cy.Type, key: sema.ExprResult, val: sema.ExprResult, node: *ast.Node) !sema.ExprResult {
    var b: InitBuilder = .{ .c = c };
    try b.begin(pair_t, 2, node);
    try b.pushArg(key, node);
    try b.pushArg(val, node);
    const loc = b.end();
    return sema.ExprResult.initOwned(loc);
}

pub fn sema_span(c: *cy.Chunk, span_t: *cy.Type, borrow: sema.ExprResult, len: i64, node: *ast.Node) !sema.ExprResult {
    const len_expr = try c.semaConst(@bitCast(len), c.sema.i64_t, node);
    var b: InitBuilder = .{ .c = c };
    try b.begin(span_t, 2, node);
    try b.pushArg(borrow, node);
    try b.pushArg(len_expr, node);
    const loc = b.end();
    return sema.ExprResult.initOwned(loc);
}

pub fn sema_init_seq2(c: *cy.Chunk, init_seq: *cy.Sym, args: []*ir.Expr, node: *ast.Node) !sema.ExprResult {
    const func_sym = try sema_call.requireFuncSym(c, init_seq, node);
    const sig = func_sym.first.sig;
    if (sig.params_len != 1) {
        return c.reportError("Expected `@init_sequence` to take one parameter.", node);
    }
    const init_span_t = sig.params_ptr[0].get_type();
    const instance = init_span_t.sym().instance orelse {
        return c.reportError("Expected a `[&]T` parameter.", node);
    };
    if (instance.getSymTemplate() != c.sema.span_tmpl) {
        return c.reportError("Expected a `[&]T` parameter.", node);
    }
    const elem_t = instance.params[0].asPtr(*cy.Type);
    const borrow_t = try sema.getBorrowType(c, elem_t);
    if (args.len == 0) {
        const ptr = try c.semaConst(0, borrow_t, node);
        const init_span = try sema_span(c, init_span_t, ptr, 0, node);
        return c.semaCallFuncSym1(try litInit(c, func_sym, node), node, init_span, node);
    } else {
        return sema_call_init_span(c, func_sym, init_span_t, borrow_t, elem_t, args, node);
    }
}

/// `{a, b}` without a target type is a `[]T` where `T` is the type of the first element.
pub fn semaInferSliceLit(c: *cy.Chunk, lit: *ast.InitLit) !sema.ExprResult {
    const node: *ast.Node = @ptrCast(lit);
    const nargs = lit.args.len;
    const args = try c.ir.allocArray(*ir.Expr, nargs);

    // An element is evaluated before a statement that a later element adds (`seqFlush`).
    const seq_start = c.seq_pending.items.len;
    errdefer sema_move.seqPop(c, seq_start);

    const first = lit.args.ptr[0];
    var res = try c.semaExpr(first, .{});
    res = try sema_move.semaOwn(c, res, first);
    const elem_t = res.type;
    var large_buf: LargeLit = undefined;
    var large: ?*LargeLit = null;
    var slice_init: *cy.sym.FuncSym = undefined;
    if (isLargeLit(elem_t, nargs)) {
        const slice_t = try sema.get_slice_type(c, elem_t);
        slice_init = try sema_call.requireFuncSym(c, (try c.getResolvedSym(@ptrCast(slice_t.sym()), "@init_sequence", node)).?, node);
        try large_buf.begin(c, slice_init, elem_t, nargs, node);
        large = &large_buf;
        // The first element was analyzed before the slice was made, so it is added as an element with a call.
        try large_buf.start(c, null);
        large_buf.elem_calls -%= 1;
        try large_buf.add(c, res.ir, first);
    } else {
        args[0] = res.ir;
        try sema_move.seqPush(c, &args[0], true, first);
    }
    for (lit.args.slice()[1..], 1..) |arg, i| {
        if (large) |l| try l.start(c, arg);
        // The list has the type of its first element. A literal of another kind is not converted to that type:
        // `{1, 'a'}` is not `{1, 97}` and `{1.5, 2}` is not `{1.5, 2.0}`. When the first element is a `str`, an
        // integer, a float or a `bool`, the same note is given in either order: `{'a', 1}`.
        const elem_is_str = elem_t.id() == bt.Str;
        const elem_kind = elem_t.kind();
        const lit_name: ?[]const u8 = switch (arg.type()) {
            .string_lit, .string_multi_lit, .sq_string_lit, .sq_string_multi_lit, .raw_string_lit => if (!elem_is_str) "str" else null,
            .decLit, .hexLit, .binLit, .octLit => if (elem_is_str or elem_kind == .float or elem_kind == .bool) "int" else null,
            .floatLit => if (elem_is_str or elem_kind == .int or elem_kind == .bool) "float" else null,
            .trueLit, .falseLit => if (elem_is_str or elem_kind == .int or elem_kind == .float) "bool" else null,
            else => null,
        };
        if (lit_name) |name| {
            const elem_name = try c.sema.allocTypeName(elem_t);
            defer c.alloc.free(elem_name);
            return c.reportErrorFmt("Expected type `{}`, found `{}`. A list literal without a type takes the type of its first element and does not convert the others. Write the element type: `[]T{...}`.", &.{v(elem_name), v(name)}, arg);
        }
        res = try c.semaExprCstr(arg, elem_t);
        res = try sema_move.semaOwn(c, res, arg);
        if (large) |l| {
            try l.add(c, res.ir, arg);
            continue;
        }
        args[i] = res.ir;
        try sema_move.seqPush(c, &args[i], true, arg);
    }
    if (large) |l| return l.end(c, slice_init, node);
    try sema_move.seqSettle(c, seq_start);
    sema_move.seqPop(c, seq_start);

    const slice_t = try sema.get_slice_type(c, elem_t);
    const init_seq = (try c.getResolvedSym(@ptrCast(slice_t.sym()), "@init_sequence", node)).?;
    const func_sym = try sema_call.requireFuncSym(c, init_seq, node);
    const span_t = func_sym.first.sig.params_ptr[0].get_type();
    const borrow_t = try sema.getBorrowType(c, elem_t);
    return sema_call_init_span(c, func_sym, span_t, borrow_t, elem_t, args, node);
}

fn semaInitSequence(c: *cy.Chunk, init_seq: *cy.Sym, lit: *ast.InitLit) !sema.ExprResult {
    const node: *ast.Node = @ptrCast(lit);
    const func_sym = try sema_call.requireFuncSym(c, init_seq, node);

    const sig = func_sym.first.sig;
    if (sig.params_len != 1) {
        return c.reportError("Expected `@init_sequence` to take one parameter.", node);
    }
    const span_t = sig.params_ptr[0].get_type();
    const instance = span_t.sym().instance orelse {
        return c.reportError("Expected a `[&]T` parameter.", node);
    };
    if (instance.getSymTemplate() != c.sema.span_tmpl) {
        return c.reportError("Expected a `[&]T` parameter.", node);
    }
    const elem_t = instance.params[0].asPtr(*cy.Type);
    const borrow_t = try sema.getBorrowType(c, elem_t);
    if (lit.args.len == 0) {
        const ptr = try c.semaConst(0, borrow_t, node);
        const init_span = try sema_span(c, span_t, ptr, 0, node);
        return c.semaCallFuncSym1(try litInit(c, func_sym, node), node, init_span, node);
    } else if (isLargeLit(elem_t, lit.args.len)) {
        var large: LargeLit = undefined;
        try large.begin(c, func_sym, elem_t, lit.args.len, node);
        for (lit.args.slice()) |arg| {
            try large.start(c, arg);
            var res = try c.semaExprCstr(arg, elem_t);
            res = try sema_move.semaOwn(c, res, arg);
            try large.add(c, res.ir, arg);
        }
        return large.end(c, func_sym, node);
    } else {
        const nargs = lit.args.len;
        const args = try c.ir.allocArray(*ir.Expr, nargs);
        {
            // An element is evaluated before a statement that a later element adds (`seqFlush`).
            const seq_start = c.seq_pending.items.len;
            defer sema_move.seqPop(c, seq_start);
            for (lit.args.slice(), 0..) |arg, i| {
                var res = try c.semaExprCstr(arg, elem_t);
                res = try sema_move.semaOwn(c, res, arg);
                args[i] = res.ir;
                try sema_move.seqPush(c, &args[i], true, arg);
            }
            try sema_move.seqSettle(c, seq_start);
        }
        return sema_call_init_span(c, func_sym, span_t, borrow_t, elem_t, args, node);
    }
}

/// The initializer of a literal: a builtin list takes the bytes of the elements (`@lit_sequence`). Its
/// `@init_sequence` copies them, for a span that the program keeps (N-251). An empty literal calls it too, so that the
/// copying `@init_sequence` is made only for a program that calls it.
fn litInit(c: *cy.Chunk, init: *cy.sym.FuncSym, node: *ast.Node) !*cy.sym.FuncSym {
    if (!std.mem.eql(u8, init.head.name(), "@init_sequence")) return init;
    const lit_sym = (try cy.module.getCompilerSym(c, init.head.parent.?, "@lit_sequence", node)) orelse return init;
    if (lit_sym.type != .func) return init;
    return lit_sym.cast(.func);
}

/// init_record or init_sequence.
fn sema_call_init_span(c: *cy.Chunk, init: *cy.sym.FuncSym, span_t: *cy.Type, borrow_t: *cy.Type, elem_t: *cy.Type, args: []*ir.Expr, node: *ast.Node) !sema.ExprResult {
    // The elements first go into a temporary vector `[N]T` in the frame, which holds at most 65535 bytes.
    const elem_size = elem_t.size();
    if (elem_size > 0 and args.len > cy.sema_type.max_value_size / elem_size) {
        var large: LargeLit = undefined;
        try large.begin(c, init, elem_t, args.len, node);
        for (args) |arg| {
            try large.start(c, null);
            try large.add(c, arg, node);
        }
        return large.end(c, init, node);
    }
    const init_fn = try litInit(c, init, node);
    const moves = init_fn != init;
    const vec_t = try sema.getVectorType(c, elem_t, @intCast(args.len));
    const loc = try c.ir.newExpr(.init, vec_t, node, .{
        .nargs = @intCast(args.len), .args = args.ptr,
    });
    const array_var = try sema_local.declareHiddenLocal(c, "_vec", vec_t, sema.ExprResult.init(loc, vec_t), node);
    const array = try sema_expr.semaLocal(c, array_var.id, node);
    const addr_of = try c.ir.newExpr(.address_of, borrow_t, node, .{
        .expr = array.ir,
    });
    const borrow = sema.ExprResult.init2(addr_of);
    const init_span = try sema_span(c, span_t, borrow, @intCast(args.len), node);
    var res = try c.semaCallFuncSym1(init_fn, node, init_span, node);
    if (res.resType == .value and res.type.info.borrow_only and res.data.value.parent_local == null) {
        // A `[&]T` from `Span[T].init_sequence` borrows the temporary vector, which dies with the statement. A local
        // cannot keep `H{c: {1, 2}}` or `id({1, 2})`.
        c.varStack.items[array_var.id].lifetime = .initTemp();
        res.data.value.parent_local = array_var.id;
    }
    if (moves or !elem_t.is_copyable()) {
        // Elements that cannot be copied are moved, and so are those that `@lit_sequence` gets. The initializer takes
        // the bytes of the elements (`@memcpy`), so the temporary vector is dead after the call and its elements are
        // not destructed.
        c.varStack.items[array_var.id].type = .dead;
    }
    return res;
}

/// Whether `n` elements of `elem_t` take more than the 65535 bytes of a vector (`LargeLit`).
fn isLargeLit(elem_t: *cy.Type, n: usize) bool {
    const size = elem_t.size();
    return size > 0 and n > cy.sema_type.max_value_size / size;
}

/// Builds a literal whose elements take more than the 65535 bytes of a vector. The elements go into a `[]T` on the heap
/// (`Slice.@lit_new`). A `[]T` literal is that slice. Any other initializer gets the elements as a span
/// (`Map[K, V]{...}`), and the slice ends with the statement.
///
/// Simple elements (no call, no hidden local) go up to `chunk` at a time. Each part is a vector in the frame that
/// `@lit_push_span` moves from. A call for each element would make a block of the body for each (`mir_bc`), which is
/// slow to lay out by the thousand.
///
/// An element with a call goes by itself (`@lit_push`), after the simple ones before it, and ends the hidden locals of
/// its expression. Otherwise thousands of elements would use up the locals of the function, and holding the elements
/// before it (`seqFlush`) would cost a local for each.
const LargeLit = struct {
    const chunk = 32;

    lit: sema.LocalId,
    slice_t: *cy.Type,
    elem_t: *cy.Type,
    push_fn: *cy.Func,
    push_span_fn: *cy.Func,
    to_slice: bool,
    n: usize,
    added: usize = 0,
    /// The number of elements of a part: `chunk`, or fewer when `chunk` elements take more than 65535 bytes. A part of
    /// one element is not used: the elements then go one by one.
    part_len: usize,
    /// The vector of a full part, reserved before any element.
    part_var: ?sema.LocalId = null,
    pending: [chunk]*ir.Expr = undefined,
    len: usize = 0,
    /// Where the hidden locals of the pending elements start, and where their entries in `seq_pending` start.
    var_start: usize = 0,
    seq_start: usize = 0,
    /// Set by `start`: the number of locals and calls before the element.
    elem_vars: usize = 0,
    elem_calls: u32 = 0,

    fn begin(self: *LargeLit, c: *cy.Chunk, init: *cy.sym.FuncSym, elem_t: *cy.Type, n: usize, node: *ast.Node) !void {
        // A `[]T` holds only elements that can be copied.
        if (!elem_t.is_copyable()) {
            const elem_name = try c.sema.allocTypeName(elem_t);
            defer c.alloc.free(elem_name);
            const size = elem_t.size();
            return c.reportErrorFmt("The literal has {} elements of `{}`. Elements that cannot be copied are held in the function frame, which has room for at most {} of them ({} bytes each, 65535 bytes in all). Split the literal into smaller ones and add them one after another, or read the data from a file.", &.{v(n), v(elem_name), v(cy.sema_type.max_value_size / size), v(size)}, node);
        }
        const slice_t = try sema.get_slice_type(c, elem_t);
        const slice_sym: *cy.Sym = @ptrCast(slice_t.sym());
        const slice_init = try sema_call.requireFuncSym(c, (try c.getResolvedSym(slice_sym, "@init_sequence", node)).?, node);
        const new_fn = (try sema_call.requireFuncSym(c, (try cy.module.getCompilerSym(c, slice_sym, "@lit_new", node)).?, node)).first;
        const push_fn = (try sema_call.requireFuncSym(c, (try cy.module.getCompilerSym(c, slice_sym, "@lit_push", node)).?, node)).first;
        const push_span_fn = (try sema_call.requireFuncSym(c, (try cy.module.getCompilerSym(c, slice_sym, "@lit_push_span", node)).?, node)).first;
        const cap = try c.semaConst(@bitCast(@as(i64, @intCast(n))), c.sema.i64_t, node);
        const new_args = try c.ir.allocArray(*ir.Expr, 1);
        new_args[0] = cap.ir;
        const new_call = try sema_call.sema_call_ir(c, new_fn, new_args, node);
        const lit = try sema_local.declareHiddenLocal(c, "_lit", slice_t, new_call, node);
        self.* = .{
            .lit = lit.id, .slice_t = slice_t, .elem_t = elem_t, .push_fn = push_fn, .push_span_fn = push_span_fn,
            .to_slice = init == slice_init, .n = n,
            .part_len = @min(chunk, cy.sema_type.max_value_size / elem_t.size()),
        };
        if (self.part_len > 1 and n >= self.part_len) {
            // Declared now and set later (`flushPart`): an element can declare hidden locals, and the IR locals have
            // to be declared in the order they were reserved.
            const vec_t = try sema.getVectorType(c, elem_t, @intCast(self.part_len));
            const id = try sema_local.reserveLocalName(c, "_part", vec_t, true, true, node);
            const local = &c.varStack.items[id];
            const decl = try c.ir.pushStmt(.declare_local, node, .{
                .name_ptr = local.namePtr,
                .name_len = @as(u16, @intCast(local.nameLen)),
                .decl_t = vec_t,
                .id = local.inner.local.id,
                .init = null,
            });
            local.inner.local.declIrStart = decl;
            local.type = .dead;
            self.part_var = id;
        }
        self.var_start = c.varStack.items.len;
    }

    /// Prepares for the next element, before its expression `elem_n` is analyzed: pushes the pending elements when
    /// `elem_n` can add a statement (a call, a branch), which would hold each of them in a local (`seqFlush`).
    fn start(self: *LargeLit, c: *cy.Chunk, elem_n: ?*ast.Node) !void {
        if (elem_n) |n| {
            if (!isPlainNode(n)) {
                try self.pushPending(c, n);
                try sema_local.popLocals(c, self.var_start, n);
                self.var_start = c.varStack.items.len;
            }
        }
        self.elem_vars = c.varStack.items.len;
        self.elem_calls = c.ir.call_count;
    }

    /// Whether `node` is built only of literals, names, members, operators that do not branch, and initializer literals
    /// of them (`v`, `.red`, `p.x * 60`, `P{name: 'a', n: k}`). Such a node adds no statement in the usual case. A wrong
    /// guess costs only time: `seqFlush` keeps the order.
    fn isPlainNode(node: *ast.Node) bool {
        return switch (node.type()) {
            .decLit, .hexLit, .binLit, .octLit, .floatLit, .trueLit, .falseLit, .noneLit, .string_lit, .sq_string_lit,
            .raw_string_lit, .string_multi_lit, .sq_string_multi_lit, .raw_string_multi_lit, .special_string_lit,
            .ident, .dot_lit => true,
            .accessExpr => isPlainNode(node.cast(.accessExpr).left),
            .unary_expr => isPlainNode(node.cast(.unary_expr).child),
            .binExpr => b: {
                const bin = node.cast(.binExpr);
                break :b bin.op != .and_op and bin.op != .or_op and isPlainNode(bin.left) and isPlainNode(bin.right);
            },
            .group => isPlainNode(node.cast(.group).child),
            .as_expr => isPlainNode(node.cast(.as_expr).expr),
            .keyValue => isPlainNode(node.cast(.keyValue).value),
            .init_expr => isPlainNode(@ptrCast(node.cast(.init_expr).lit)),
            .init_lit => {
                for (node.cast(.init_lit).args.slice()) |arg| {
                    if (!isPlainNode(arg)) return false;
                }
                return true;
            },
            else => false,
        };
    }

    /// Adds the owned element `elem`, whose expression began at `start`.
    fn add(self: *LargeLit, c: *cy.Chunk, elem: *ir.Expr, node: *ast.Node) !void {
        self.added += 1;
        const simple = c.ir.call_count == self.elem_calls and c.varStack.items.len == self.elem_vars;
        if (!simple) {
            // Where the expression added a statement, the simple elements before it are held already.
            try self.pushPending(c, node);
            try self.pushOne(c, elem, node);
            try sema_local.popLocals(c, @min(self.var_start, self.elem_vars), node);
            self.var_start = c.varStack.items.len;
            return;
        }
        if (self.len == 0) {
            self.var_start = self.elem_vars;
            self.seq_start = c.seq_pending.items.len;
        }
        self.pending[self.len] = elem;
        // Evaluated before a statement that a later element adds (`seqFlush`).
        try sema_move.seqPush(c, &self.pending[self.len], true, node);
        self.len += 1;
        if (self.len == self.part_len) {
            if (self.part_var != null) {
                try self.flushPart(c, node);
            } else {
                try self.pushPending(c, node);
                try sema_local.popLocals(c, self.var_start, node);
            }
        } else if (self.added == self.n) {
            try self.pushPending(c, node);
            try sema_local.popLocals(c, self.var_start, node);
        }
    }

    /// Pushes the pending simple elements one by one.
    fn pushPending(self: *LargeLit, c: *cy.Chunk, node: *ast.Node) !void {
        if (self.len == 0) return;
        try sema_move.seqSettle(c, self.seq_start);
        sema_move.seqPop(c, self.seq_start);
        for (self.pending[0..self.len]) |e| try self.pushOne(c, e, node);
        self.len = 0;
    }

    fn pushOne(self: *LargeLit, c: *cy.Chunk, elem: *ir.Expr, node: *ast.Node) !void {
        // A lent type is managed from the caller side (`sema_func.ownOrManageArg`): the callee copies what it keeps.
        const arg = if (self.elem_t.lentByCaller())
            (try sema_move.semaManage(c, sema.ExprResult.initOwned(elem), node)).ir
        else
            elem;
        const lit = try sema_expr.semaLocal(c, self.lit, node);
        const args = try c.ir.allocArray(*ir.Expr, 2);
        args[0] = try c.ir.newExpr(.address_of, try sema.get_ex_borrow_type(c, self.slice_t), node, .{ .expr = lit.ir });
        args[1] = arg;
        const call = try sema_call.sema_call_ir(c, self.push_fn, args, node);
        _ = try c.ir.pushStmt(.discard, node, .{ .expr = call.ir });
    }

    /// Pushes a full part of simple elements through the vector. The vector is dead again after that, because its
    /// elements were moved.
    fn flushPart(self: *LargeLit, c: *cy.Chunk, node: *ast.Node) !void {
        try sema_move.seqSettle(c, self.seq_start);
        sema_move.seqPop(c, self.seq_start);
        const var_id = self.part_var.?;
        const vec_t = try sema.getVectorType(c, self.elem_t, @intCast(self.part_len));
        const args = try c.ir.allocArray(*ir.Expr, self.part_len);
        @memcpy(args, self.pending[0..self.part_len]);
        const vec_init = try sema_expr.semaVector(c, vec_t, args, node);
        _ = try c.ir.pushStmt(.set_local, node, .{
            .id = c.varStack.items[var_id].inner.local.id,
            .right = vec_init.ir,
        });
        c.varStack.items[var_id].type = .local;

        const lit = try sema_expr.semaLocal(c, self.lit, node);
        const vec = try sema_expr.semaLocal(c, var_id, node);
        const span_t = self.push_span_fn.sig.params()[1].get_type();
        const borrow = sema.ExprResult.init2(try c.ir.newExpr(.address_of, try sema.getBorrowType(c, self.elem_t), node, .{ .expr = vec.ir }));
        const span = try sema_span(c, span_t, borrow, @intCast(self.part_len), node);
        const call_args = try c.ir.allocArray(*ir.Expr, 2);
        call_args[0] = try c.ir.newExpr(.address_of, try sema.get_ex_borrow_type(c, self.slice_t), node, .{ .expr = lit.ir });
        call_args[1] = span.ir;
        const call = try sema_call.sema_call_ir(c, self.push_span_fn, call_args, node);
        _ = try c.ir.pushStmt(.discard, node, .{ .expr = call.ir });
        c.varStack.items[var_id].type = .dead;
        try sema_local.popLocals(c, self.var_start, node);
        self.len = 0;
    }

    fn end(self: *LargeLit, c: *cy.Chunk, init: *cy.sym.FuncSym, node: *ast.Node) !sema.ExprResult {
        if (self.to_slice) {
            return sema.ExprResult.initOwned(try sema_expr.takeHiddenResult(c, self.lit, node));
        }
        // The span borrows the slice, which the initializer copies from before the statement ends.
        c.varStack.items[self.lit].lifetime = .initTemp();
        const slice_sym: *cy.Sym = @ptrCast(self.slice_t.sym());
        const span_fn = (try sema_call.requireFuncSym(c, (try c.getResolvedSym(slice_sym, "span", node)).?, node)).first;
        const args = try c.ir.allocArray(*ir.Expr, 1);
        const local = try sema_expr.semaLocal(c, self.lit, node);
        args[0] = try c.ir.newExpr(.address_of, try sema.getBorrowType(c, self.slice_t), node, .{ .expr = local.ir });
        const span_call = try sema_call.sema_call_ir(c, span_fn, args, node);
        var res = try c.semaCallFuncSym1(init, node, sema.ExprResult.init(span_call.ir, span_call.ir.type), node);
        if (res.resType == .value and res.type.info.borrow_only and res.data.value.parent_local == null) {
            res.data.value.parent_local = self.lit;
        }
        return res;
    }
};

fn semaEmptyRecord(c: *cy.Chunk, func_sym: *cy.sym.FuncSym, span_t: *cy.Type, borrow_t: *cy.Type, node: *ast.Node) !sema.ExprResult {
    const ptr = try c.semaConst(0, borrow_t, node);
    const init_span = try sema_span(c, span_t, ptr, 0, node);
    return c.semaCallFuncSym1(func_sym, node, init_span, node);
}

/// An empty value from `@init_record` (`Map[K, V]{}`), for a global that a method call takes (`sema_move.takeGlobal`).
pub fn sema_init_record_empty(c: *cy.Chunk, init_pairs: *cy.Sym, node: *ast.Node) !?sema.ExprResult {
    const func_sym = try sema_call.requireFuncSym(c, init_pairs, node);
    const sig = func_sym.first.sig;
    if (sig.params_len != 1) return null;
    const span_t = sig.params_ptr[0].get_type();
    const instance = span_t.sym().instance orelse return null;
    if (instance.getSymTemplate() != c.sema.span_tmpl) return null;
    const pair_t = instance.params[0].asPtr(*cy.Type);
    const borrow_t = try sema.getBorrowType(c, pair_t);
    return try semaEmptyRecord(c, func_sym, span_t, borrow_t, node);
}

fn semaInitRecord(c: *cy.Chunk, init_pairs: *cy.Sym, init_n: *ast.InitLit) !sema.ExprResult {
    const node: *ast.Node = @ptrCast(init_n);
    const func_sym = try sema_call.requireFuncSym(c, init_pairs, node);

    // TODO: Check signature once per `sym`.
    const sig = func_sym.first.sig;
    if (sig.params_len != 1) {
        return c.reportError("Expected `@init_record` to take one parameter.", node);
    }
    const span_t = sig.params_ptr[0].get_type();
    const instance = sig.params_ptr[0].get_type().sym().instance orelse {
        return c.reportError("Expected a `[&]Pair{_, _}` parameter.", node);
    };
    if (instance.getSymTemplate() != c.sema.span_tmpl) {
        return c.reportError("Expected a `[&]Pair{_, _}` parameter.", node);
    }
    const pair_t = instance.params[0].asPtr(*cy.Type);
    const pair_instance = pair_t.sym().instance orelse {
        return c.reportError("Expected a `[&]Pair{_, _}` parameter.", node);
    };
    const key_t = pair_instance.params[0].asPtr(*cy.Type);
    const val_t = pair_instance.params[1].asPtr(*cy.Type);
    const borrow_t = try sema.getBorrowType(c, pair_t);
    if (init_n.args.len == 0) {
        return semaEmptyRecord(c, func_sym, span_t, borrow_t, node);
    } else {
        var large_buf: LargeLit = undefined;
        var large: ?*LargeLit = null;
        if (isLargeLit(pair_t, init_n.args.len)) {
            try large_buf.begin(c, func_sym, pair_t, init_n.args.len, node);
            large = &large_buf;
        }
        const pairs = try c.ir.allocArray(*ir.Expr, if (large != null) 0 else init_n.args.len);
        const seq_start = c.seq_pending.items.len;
        errdefer sema_move.seqPop(c, seq_start);
        for (init_n.args.slice(), 0..) |arg, i| {
            if (arg.type() != .keyValue) {
                return c.reportError("Expected a key and a value.", arg);
            }
            const kv = arg.cast(.keyValue);
            if (large) |l| try l.start(c, arg);

            var key: sema.ExprResult = undefined;
            if (kv.key.type() == .ident) {
                key = try c.semaString(kv.key.cast(.ident).name.slice(), kv.key);
            } else {
                key = try c.semaExprCstr(kv.key, key_t);
                key = try sema_move.semaOwn(c, key, kv.key);
            }
            // The key is evaluated before a statement that the value adds (`seqFlush`).
            const key_start = c.seq_pending.items.len;
            try sema_move.seqPushValue(c, &key, &.{kv.value}, kv.key);
            var val = try c.semaExprCstr(kv.value, val_t);
            val = try sema_move.semaOwn(c, val, kv.value);
            try sema_move.seqSettle(c, key_start);
            sema_move.seqPop(c, key_start);
            const pair = try semaInitPair(c, pair_t, key, val, arg);
            if (large) |l| {
                try l.add(c, pair.ir, arg);
                continue;
            }
            pairs[i] = pair.ir;
            try sema_move.seqPush(c, &pairs[i], true, arg);
        }
        if (large) |l| return l.end(c, func_sym, node);
        try sema_move.seqSettle(c, seq_start);
        sema_move.seqPop(c, seq_start);
        return sema_call_init_span(c, func_sym, span_t, borrow_t, pair_t, pairs, node);
    }
}

pub fn semaInit2(c: *cy.Chunk, init_t: *cy.Type, arg0: sema.ExprResult, arg1: sema.ExprResult, node: *ast.Node) !sema.ExprResult {
    var b: InitBuilder = .{ .c = c };
    try b.begin(init_t, 2, node);
    try b.pushArg2(arg0, arg0.type, node);
    try b.pushArg2(arg1, arg1.type, node);
    const irIdx = b.end();
    return sema.ExprResult.initOwned(irIdx);
}

pub fn semaWrapSome(c: *cy.Chunk, option_t: *cy.types.Option, res: sema.ExprResult, node: *ast.Node) !sema.ExprResult {
    // `?&T` and an option of a borrow container borrow from what the payload borrows from.
    const owner: ?sema.LocalId = if (option_t.base.info.borrow_only) sema_borrow.borrowOwner(c, res) else null;
    // The value has the owner at its root. A place in a container (`&w.x`) and the other owners of a copy are noted.
    if (owner != null) try sema_borrow.noteBorrowValue(c, res);
    const owned = try sema_move.semaOwn(c, res, node);
    var some: sema.ExprResult = undefined;
    if (option_t.zero_union) {
        some = try sema_expr.semaBitcast(c, owned, &option_t.base, node);
        some.owned = true;
    } else {
        const tag = try c.semaConst(1, c.sema.i64_t, node);
        some = try semaInit2(c, &option_t.base, tag, owned, node);
    }
    if (owner != null and some.resType == .value) {
        some.data.value.parent_local = owner;
    }
    return some;
}

pub fn semaInitCunionCase(c: *cy.Chunk, union_t: *cy.Type, case: u32, payload: sema.ExprResult, node: *ast.Node) !sema.ExprResult {
    var b: InitBuilder = .{ .c = c };
    try b.begin(union_t, 1, node);
    const case_arg = try c.ir.newExpr(.init_case, union_t, node, .{
        .child = payload.ir,
        .case = case,
    });
    const final_payload = sema.ExprResult.init2(case_arg);
    try b.pushArg2(final_payload, union_t, node);
    const irIdx = b.end();
    return sema.ExprResult.initOwned(irIdx);
}

pub fn semaInitCunionNoPayload(c: *cy.Chunk, union_t: *cy.Type, case: u32, node: *ast.Node) !sema.ExprResult {
    // No payload type.
    var b: InitBuilder = .{ .c = c };
    try b.begin(union_t, 1, node);
    const payload = try c.semaVoid(node);
    const case_arg = try c.ir.newExpr(.init_case, union_t, node, .{
        .child = payload.ir,
        .case = case,
    });
    const final_payload = sema.ExprResult.init2(case_arg);
    try b.pushArg2(final_payload, union_t, node);
    const irIdx = b.end();
    return sema.ExprResult.initOwned(irIdx);
}

pub fn semaInitChoice(c: *cy.Chunk, union_t: *cy.Type, case: u32, val: u32, payload: sema.ExprResult, node: *ast.Node) !sema.ExprResult {
    var b: InitBuilder = .{ .c = c };
    try b.begin(union_t, 2, node);
    const tag = try c.semaConst(val, c.sema.i64_t, node);
    try b.pushArg(tag, node);
    const case_arg = try c.ir.newExpr(.init_case, union_t, node, .{
        .child = payload.ir,
        .case = case,
    });
    const final_payload = sema.ExprResult.init2(case_arg);
    try b.pushArg2(final_payload, union_t, node);
    const irIdx = b.end();
    var res = sema.ExprResult.initOwned(irIdx);
    // `!&T` and a choice with a borrow payload borrow from what the payload borrows from, like `semaWrapSome`.
    if (union_t.info.borrow_only) {
        res.data.value.parent_local = sema_borrow.borrowOwner(c, payload);
        if (payload.type.info.borrow_only) try sema_borrow.noteBorrowValue(c, payload);
    }
    return res;
}

pub fn semaInitChoiceNoPayload(c: *cy.Chunk, case: *cy.sym.ChoiceCase, node: *ast.Node) !sema.ExprResult {
    // No payload type.
    var b: InitBuilder = .{ .c = c };
    try b.begin(case.type, 2, node);
    const tag = try c.semaConst(case.val, c.sema.i64_t, node);
    try b.pushArg(tag, node);
    const payload = try c.semaVoid(node);
    const case_arg = try c.ir.newExpr(.init_case, case.type, node, .{
        .child = payload.ir,
        .case = case.idx,
    });
    const final_payload = sema.ExprResult.init2(case_arg);
    try b.pushArg2(final_payload, case.type, node);
    const irIdx = b.end();
    return sema.ExprResult.initOwned(irIdx);
}

pub const InitBuilder = struct {
    ir: *ir.Expr = undefined,
    irArgs: []*ir.Expr = undefined,

    /// Generic typeId so choice types can also be instantiated.
    type: *cy.Type = undefined,
    fields: []const cy.types.Field = undefined,

    c: *cy.Chunk,
    argIdx: u32 = undefined,

    pub fn begin(b: *InitBuilder, type_: *cy.Type, numFields: usize, node: *ast.Node) !void {
        b.type = type_;
        b.irArgs = try b.c.ir.allocArray(*ir.Expr, numFields);
        b.ir = try b.c.ir.newExpr(.init, type_, node, .{
            .nargs = @as(u32, @intCast(numFields)), .args = b.irArgs.ptr,
        });
        b.argIdx = 0;
        b.fields = type_.fields().?;
    }

    pub fn pushArg(b: *InitBuilder, expr: sema.ExprResult, node: *ast.Node) !void {
        try b.pushArg2(expr, b.fields[b.argIdx].type, node);
    }

    pub fn pushArg2(b: *InitBuilder, expr: sema.ExprResult, exp_t: *cy.Type, node: *cy.ast.Node) !void {
        std.debug.assert(b.argIdx < b.fields.len);
        if (expr.type != exp_t) {
            return sema_expr.reportIncompatType(b.c, exp_t, expr.type, node);
        }
        b.irArgs[b.argIdx] = expr.ir;
        b.argIdx += 1;
    }

    pub fn end(b: *InitBuilder) *ir.Expr {
        return b.ir;
    }
};
