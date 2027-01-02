const std = @import("std");
const cy = @import("cyber.zig");
const ir = cy.ir;
const sema_func = cy.sema_func;
const Argument = cy.sema_func.Argument;
const cte = cy.cte;
const fmt = cy.fmt;
const v = fmt.v;
const module = cy.module;
const ast = cy.ast;
const log = cy.log.scoped(.sema);
const sema = cy.sema;
const sema_stmt = cy.sema_stmt;
const sema_local = cy.sema_local;
const sema_borrow = cy.sema_borrow;
const sema_call = cy.sema_call;
const sema_expr = cy.sema_expr;
const sema_access = cy.sema_access;
const sema_move = cy.sema_move;

fn semaAssignToIndexStmt(c: *cy.Chunk, left: *ast.IndexExpr, right: *ast.Node, op_assign: bool, node: *ast.Node) !void {
    var rec = try c.semaExpr(left.left, .{});
    // An element of a vector in the copy (`d.v[0] = 1`) belongs to the copy. A list shares its buffer, so
    // `d.items[0] = 1` changes the element's list.
    if (rec.type.kind() == .vector) try checkElemCopyWriteNode(c, left.left, node);
    // An element of an array value that is not a place (`mk().v[1] = 5`, a call result): the write would be lost.
    if (rec.type.kind() == .vector and (!rec.addressable or isHeldOperand(c, rec) or isTempPart(c, rec))) {
        return c.reportErrorFmt("Cannot assign to an element of a temporary value. Assign the value to a variable first.", &.{}, left.left);
    }
    // rec = try semaManage(c, rec, left.left);
    try sema_access.checkRangeIndexes(c, left, rec.type, node);
    const written = try cy.sema_alias.holdWrittenSlice(c, &rec, left, right, left.left);
    const saved_range_index = c.range_index_expr;
    c.range_index_expr = left;
    defer c.range_index_expr = saved_range_index;

    // `T`, `&T`, `^T` will look for `T.@set_index`
    // `Ptr[T]` will skip @set_index.
    // `x[k] += v` reads and writes the place when there is one (`@index_addr`): the right side reads `x[k]`, which
    // `@set_index` would see as an argument that reads its receiver.
    const op_place = op_assign and (try c.accessResolvedSym(rec.type, "@index_addr", node)) != null;
    if (!rec.type.isPointer() and !op_place) {
        // First look for `@set_index`.
        if (try c.accessResolvedSym(rec.type, "@set_index", node)) |set_index_sym| {
            const func_sym = try sema_call.requireFuncSym(c, set_index_sym, @ptrCast(left));
            try sema_access.checkIndexArity(c, func_sym, rec.type, left.args.len, 1, @ptrCast(left));
            var args_buf: [sema_access.MaxIndexArgs + 2]sema_func.Argument = undefined;
            var args = sema_access.indexCallArgs(&args_buf, left.left, rec, left, right);
            if (written) |w| {
                args_buf[1] = sema_func.Argument.initPreResolved(left.args.ptr[0], w.index);
                args_buf[2] = sema_func.Argument.initPreResolved(right, w.value);
                args = args_buf[0..3];
            }
            // A `&&` receiver of a global (`G[k] = v` of a global `Map`) takes the global for the call and puts it
            // back after it, as a method call does (`sema_call.semaCallFuncSymRec`).
            const saved_rec = c.global_take_rec;
            const saved_take = c.global_take;
            const saved_set = c.set_index_rec;
            c.global_take_rec = left.left;
            c.global_take = null;
            c.set_index_rec = left.left;
            defer {
                c.global_take_rec = saved_rec;
                c.global_take = saved_take;
                c.set_index_rec = saved_set;
            }
            var res = try c.semaCallFuncSymRec2(func_sym, args, node);
            if (c.global_take) |take| {
                res = try sema_move.restoreGlobal(c, take, res, node);
                return;
            }
            if (res.ir.code == .call) {
                // `@set_index` destructs the old element when it is managed. An element that holds a case in place
                // takes away the payload that a borrow can point to (N-229).
                const params = res.ir.cast(.call).func.sig.params();
                const elem_t = if (params.len == args.len) params[params.len - 1].get_type() else c.sema.void_t;
                if (elem_t.isBorrowMarked()) {
                    // An element that owns no memory is written in place: the runtime check below sees a borrow into
                    // it, which is marked where it is taken (`project_case_payload_borrows.md`).
                    if (elem_t.isManaged()) try sema_borrow.checkWriteAccess(c, rec, node);
                    // A call or a loop up the stack that borrows inside the old element (`&G.es[0].tags[0]`) marks
                    // the container, as the element place of `@index_addr` does (N-52). A reference receiver (`p[0]` of
                    // `p ^[]E`) checks its target (N-54). A captured value has no address to mark.
                    // Copies of a slice share its elements (N-61).
                    const index = if (params.len == 3) res.ir.cast(.call).args[1] else null;
                    const saved_consumer = c.alias_pad_consumer;
                    // A call that `sema_alias.endCallMarks` emitted already ran: its operands are not alive after it.
                    c.alias_pad_consumer = if (res.resType == .ct_value) null else res.ir;
                    defer c.alias_pad_consumer = saved_consumer;
                    if (rec.type.getRefLikeChild()) |child_t| {
                        try cy.sema_alias.checkSliceIndexAssign(c, try c.ir.newExpr(.deref, child_t, node, .{ .expr = rec.ir }), index, node);
                    } else try cy.sema_alias.checkSliceIndexAssign(c, rec.ir, index, node);
                    if (rec.type.isRefPointer()) {
                        const target_t = rec.type.cast(.pointer).child_t;
                        try cy.sema_alias.checkWrite(c, try c.ir.newExpr(.deref, target_t, node, .{ .expr = rec.ir }), node);
                    } else if (rec.type.kind() != .pointer and rec.ir.code != .captured) {
                        try cy.sema_alias.checkWrite(c, rec.ir, node);
                    }
                }
            }
            // A call that marks its receiver (`q[0] = v` of `q ^[]T`) was emitted by `sema_alias.endCallMarks`, which
            // returns a void value that only names the call (N-74).
            if (res.resType == .ct_value) return;
            _ = try sema_local.declareHiddenLocal(c, "_res", res.type, res, node);
            return;
        }
    }

    var ptr: sema.ExprResult = undefined;
    if (rec.type.isPointer()) {
        if (left.args.len != 1) {
            return c.reportErrorFmt("A pointer takes one index.", &.{}, @ptrCast(left));
        }
        const idx = try c.semaExprCstr(left.args.ptr[0], c.sema.i64_t);
        ptr = try sema_access.sema_ptr_index(c, rec, idx, node);
    } else if (try c.accessResolvedSym(rec.type, "@index_addr", node)) |index_addr_sym| {
        // Default to `@index_addr` and `set_deref`.
        const index_addr_fsym = try sema_call.requireFuncSym(c, index_addr_sym, @ptrCast(left));
        try sema_access.checkIndexArity(c, index_addr_fsym, rec.type, left.args.len, 0, @ptrCast(left));
        var args_buf: [sema_access.MaxIndexArgs + 2]sema_func.Argument = undefined;
        const args = sema_access.indexCallArgs(&args_buf, left.left, rec, left, null);
        if (written) |w| args_buf[1] = sema_func.Argument.initPreResolved(left.args.ptr[0], w.index);
        ptr = try c.semaCallFuncSymRec2(index_addr_fsym, args, node);
    } else {
        const name = try c.sema.allocTypeName(rec.type);
        defer c.alloc.free(name);
        if (rec.type.isInstanceOf(c.sema.const_span_tmpl)) {
            return c.reportErrorFmt("Cannot write an element of `{}`, a read-only span. Take `[&]T` to write the elements.", &.{v(name)}, @ptrCast(left));
        }
        return c.reportErrorFmt("Cannot assign to an element of `{}` by index.", &.{v(name)}, @ptrCast(left));
    }

    const ptr_t = ptr.type;
    const target_t = ptr_t.getRefLikeChild().?;
    const store = try StorePlace.begin(c, ptr.ir, node);
    defer store.end(c);
    // `holdWrittenSlice` computed the value before it held the slice (`m[k][0] += v`).
    var val = if (written) |w| w.value else try c.semaExprCstr(right, target_t);
    try sema_borrow.checkFieldBorrowOutlives(c, rec, val, right);
    try sema_borrow.addFieldBorrowLoan(c, rec, val);
    val = try sema_move.semaOwn(c, val, right);

    if (!target_t.isManaged() and target_t.holdsUnsafeCase(0)) {
        // Another case takes away the payload that a borrow can point into (`switch cs[0]: case .f |&x|`, N-229,
        // `project_case_payload_borrows.md`). Nothing is freed, so the value is stored as it is. An element of a span or
        // a slice is checked at runtime only, against the borrows that marked it where they were taken.
        const checked_ = try c.ir.newExpr(.deref, target_t, node, .{ .expr = ptr.ir });
        try sema_borrow.checkCaseWriteAccess(c, rec, null, try cy.sema_alias.inMarkedBuffer(c, checked_), node);
        const checked = try c.ir.newExpr(.deref, target_t, node, .{ .expr = ptr.ir });
        try cy.sema_alias.checkWrite(c, checked, node);
        ptr.ir = checked.cast(.deref).expr;
    }
    if (target_t.isManaged()) {
        try sema_borrow.checkWriteAccess(c, rec, node);
        const res = try sema_local.declareHiddenLocal(c, "_res", target_t, val, right);
        const res_local = try sema_expr.semaLocal(c, res.id, right);
        try sema_call.semaPlacePads(c, ptr.ir);
        // The check can hold the pointer in a hidden local (`sema_alias.holdPointer`): the write uses that one.
        const checked = try c.ir.newExpr(.deref, target_t, node, .{ .expr = ptr.ir });
        try cy.sema_alias.checkWrite(c, checked, node);
        ptr.ir = checked.cast(.deref).expr;
        try replaceManaged(c, store, ptr, target_t, res.id, res_local.ir, @ptrCast(left), node);
    } else if (op_place) {
        // `m[k] += f()`: the place is found after the right side, which can change `m` and move the place.
        const res = try sema_local.declareHiddenLocal(c, "_res", target_t, val, right);
        const res_local = try sema_expr.semaLocal(c, res.id, right);
        try sema_call.semaPlacePads(c, ptr.ir);
        _ = try c.ir.pushStmt(.set_deref, node, .{
            .ptr = ptr.ir,
            .right = res_local.ir,
        });
        c.varStack.items[res.id].type = .dead;
    } else {
        const right_ir = try store.value(c, val.ir, right);
        try sema_call.semaPlacePads(c, ptr.ir);
        _ = try c.ir.pushStmt(.set_deref, node, .{
            .ptr = ptr.ir,
            .right = right_ir,
        });
    }
}

/// Reports an assignment to a field or a vector element of the copy of an element (`d.n = 1` or `d.v[0] = 1` of
/// `for xs |d|`). It changes only the copy, not the element, and the error points to `|&&d|` (N-123). `rec_n` is the
/// receiver of the assignment: the capture or a field path of it (`d` of `d.items = ...`, `d.v` of `d.v.n = 1`). Only
/// the nodes are read, so a field assignment is checked before its receiver is analyzed. A write through a pointer in
/// the copy (`d.p.n`) changes what the element points to, and `d = ...` assigns the capture as a whole: neither is an
/// error.
fn checkElemCopyWriteNode(c: *cy.Chunk, rec_n: *ast.Node, node: *ast.Node) !void {
    var root = rec_n;
    while (root.type() == .accessExpr) root = root.cast(.accessExpr).left;
    if (root.type() != .ident or c.semaProcs.items.len == 0) return;
    const entry = c.proc().var_cache_entries.get(c.nodeString(root)) orelse return;
    if (entry.type != .local) return;
    const id = entry.data.local.varId;
    if (!c.varStack.items[id].elem_copy) return;
    // A step through a pointer (`d.p.n` with `p ^N`) leaves the copy.
    var t = c.varStack.items[id].decl_t;
    var cur = rec_n;
    var path: [16]*ast.Node = undefined;
    var n: usize = 0;
    while (cur.type() == .accessExpr and n < path.len) : (n += 1) {
        path[n] = cur.cast(.accessExpr).right;
        cur = cur.cast(.accessExpr).left;
    }
    if (n == path.len) return;
    while (n > 0) {
        n -= 1;
        switch (t.kind()) {
            .pointer, .borrow, .ex_borrow => return,
            else => {},
        }
        if (t.kind() != .struct_t) return;
        const name = c.nodeString(path[n]);
        var next: ?*cy.Type = null;
        for (t.cast(.struct_t).fields()) |field| {
            if (std.mem.eql(u8, field.sym.head.name(), name)) next = field.type;
        }
        t = next orelse return;
    }
    switch (t.kind()) {
        .pointer, .borrow, .ex_borrow => return,
        else => {},
    }
    return reportElemCopyWrite(c, id, node);
}

/// `checkElemCopyWriteNode` for the analyzed receiver `rec` of a field assignment (`d.n = 1` of `for xs |d|`). A
/// receiver that is a pointer or a borrow is allowed, since the write changes what it points to.
fn checkElemCopyWrite(c: *cy.Chunk, rec: sema.ExprResult, node: *ast.Node) !void {
    const local = rec.recParentLocal() orelse return;
    if (local >= c.varStack.items.len or !c.varStack.items[local].elem_copy) return;
    switch (rec.type.kind()) {
        .pointer, .borrow, .ex_borrow => return,
        else => {},
    }
    return reportElemCopyWrite(c, local, node);
}

fn reportElemCopyWrite(c: *cy.Chunk, local: sema.LocalId, node: *ast.Node) anyerror {
    const name = c.varStack.items[local].name();
    return c.reportErrorFmt("`{}` is a copy of the element, so this changes only the copy. Write `|&&{}|` to change the elements in place, or assign the copy to a new variable.", &.{v(name), v(name)}, node);
}

fn semaAssignToAccessStmt(c: *cy.Chunk, var_start: usize, rec_n: *ast.Node, rec_: sema.ExprResult, access_right_n: *ast.Node, access_right_name: []const u8, right: *ast.Node, opts: AssignOptions, node: *ast.Node) anyerror!void {
    if (rec_.resType == .sym) {
        const right_sym = try c.getResolvedSymOrFail(rec_.data.sym, access_right_name, access_right_n);
        try c.checkResolvedSymIsDistinct(right_sym, right);
        try sema_local.referenceSym(c, right_sym, right);

        const sym = try sema_expr.symbol(c, right_sym, false, right);
        if (sym.resType == .varSym) {
            const cstr = sema.Cstr.initRequire((try c.getSymValueType(sym.data.varSym)).?);
            var right_res = try c.semaExprOrOpAssignBinExpr(right, cstr, opts.rhsOpAssignBinExpr);
            right_res = try sema_move.semaOwn(c, right_res, right);

            try semaAssignToGlobal(c, sym, rec_n, right_res, right, node);
            return;
        } else {
            return c.reportError("This is not supported.", rec_n);
        }
    }

    try checkElemCopyWrite(c, rec_, node);
    // `hr.n = 1` of `hr &&^H` assigns through every reference like `hr.*.n = 1` (N-10).
    const rec = try sema_expr.derefToOneRef(c, rec_, rec_n);
    var type_ = rec.type.getBaseType();
    const mod = type_.sym().getMod();

    const sym = mod.getSym(access_right_name) orelse {
        // A field of an embedded member (`h.a = 8` of `b use Base`) is assigned in the member, also through a
        // reference (N-15).
        if (type_.has_embeddings()) {
            if (try sema_call.get_embedded_sym(c, type_.cast(.struct_t), access_right_name, access_right_n)) |embedded_res| {
                if (embedded_res.sym.type == .field) {
                    const member = try sema_access.semaField(c, rec, rec_n, embedded_res.field_idx, embedded_res.embedded_t, access_right_n);
                    return semaAssignToAccessStmt(c, var_start, rec_n, member, access_right_n, access_right_name, right, opts, node);
                }
            }
        }
        if (try c.getResolvedSym(&type_.sym().head, "@set", access_right_n)) |sym| {
            const func_sym = try sema_call.requireFuncSym(c, sym, node);

            // const child_cstr = Cstr.init(func_sym.first.sig.params_ptr[2].get_type());
            const right_res = try c.semaExprOrOpAssignBinExpr(right, .{}, opts.rhsOpAssignBinExpr);

            const field_name = try c.heap.init_eval_str(access_right_name);
            defer c.heap.release(field_name);

            const args = [3]sema_func.Argument{
                sema_func.Argument.initReceiver(rec_n, rec),
                sema_func.Argument.initPreResolved(access_right_n, sema.ExprResult.initCtValue2(c.sema.eval_str_t, field_name)),
                sema_func.Argument.initPreResolved(right, right_res),
            };
            const call = try c.semaCallFuncSymRec2(func_sym, &args, node);
            // A call that marks its receiver (`b.x = v` of `b ^Foo`) was emitted by `sema_alias.endCallMarks` (N-74).
            if (call.resType != .ct_value) {
                _ = try sema_local.declareHiddenLocal(c, "_res", call.type, call, node);
            }
            try sema_local.popLocals(c, var_start, node);
            return;
        }

        const type_name = try c.sema.allocTypeName(type_);
        defer c.alloc.free(type_name);
        // A close name, like a field that is read (`h.gama = 3` for `gamma`).
        const hint = try cy.sema_hint.suggestField(c, rec.type, access_right_name, access_right_n);
        return c.reportErrorFix("Field `{}` does not exist in `{}`.{}", &.{v(access_right_name), v(type_name), v(hint)}, access_right_n, assignFix(c, access_right_name, access_right_n));
    };

    try cy.module.check_sym_visible(c, sym, access_right_n);
    // A field or a case of a value that is not a place (`mk().a = 3`, a call result): the write would be lost.
    if ((sym.type == .field or sym.type == .union_case) and !rec.type.isRefLike() and (!rec.addressable or isHeldOperand(c, rec) or isTempPart(c, rec))) {
        return c.reportErrorFmt("Cannot assign to a field of a temporary value. Assign the value to a variable first.", &.{}, rec_n);
    }
    if (sym.type == .union_case and type_.kind() == .c_union) {
        // `u.a = 9` of a `cunion` stores the payload at the start of the union, like C (N-14).
        const case = sym.cast(.union_case);
        const loc = try c.ir.newExpr(.field, case.payload_t, access_right_n, .{
            .idx = 0,
            .rec = rec.ir,
        });
        const store = try StorePlace.begin(c, loc, node);
        defer store.end(c);
        var right_res = try c.semaExprOrOpAssignBinExpr(right, sema.Cstr.initRequire(case.payload_t), opts.rhsOpAssignBinExpr);
        right_res.ir = try store.value(c, right_res.ir, right);
        try sema_call.semaPlacePads(c, loc);
        const right_ir = try checkUnmanagedWrite(c, loc, case.payload_t, right_res, right, node);
        _ = try c.ir.pushStmt(.set_field, node, .{
            .field = loc,
            .right = right_ir,
        });
        return;
    }
    if (sym.type != .field) {
        if (sym.type == .func) {
            // A method cannot be assigned: the hint of a read (`total()`) has no fix here.
            return c.reportErrorFmt("Type `{}` does not have a field named `{}`. `{}` is a method.", &.{v(type_.name()), v(access_right_name), v(access_right_name)}, access_right_n);
        }
        return sema_access.reportNotField(c, type_.name(), access_right_name, sym, access_right_n);
    }
    const field_s = sym.cast(.field);

    // Assigning to a member that was moved out revives it (F-79). `rec` carries the access path
    // when its root local has inactive members. Resolve the member's states before the rhs is
    // evaluated since the rhs can overwrite `c.temp_access_path`.
    var revive: ?ReviveMember = null;
    if (rec.check_struct_field_access and rec.type.kind() == .struct_t) {
        const var_id = c.temp_access_path.var_id;
        sema_access.step_member_access_path(c, rec.type, field_s.idx, field_s.type);
        const offset = c.temp_access_path.struct_field_offset;
        const len = c.temp_access_path.state_len;
        const fields = c.proc().var_active_struct_fields.get(var_id).?;
        const states = fields[offset..offset + len];
        if (std.mem.findScalar(bool, states, false) != null) {
            // The owner must be declared in the same block so the state is known at the block end.
            // (Same rule as reassigning a partially moved variable: no runtime drop flags.)
            if (var_id < c.block().varStart) {
                return c.reportError("A moved member can only be assigned in the block that declares its variable.", access_right_n);
            }
            revive = .{
                .var_id = var_id,
                .offset = offset,
                .len = len,
                .partial = std.mem.findScalar(bool, states, true) != null,
            };
        }
    }

    const loc = try c.ir.newExpr(.field, field_s.type, access_right_n, .{
        .idx = @intCast(field_s.idx),
        .rec = rec.ir,
    });

    const store = try StorePlace.begin(c, loc, node);
    defer store.end(c);
    const cstr = sema.Cstr.initRequire(field_s.type);
    var right_res = try c.semaExprOrOpAssignBinExpr(right, cstr, opts.rhsOpAssignBinExpr);
    try sema_borrow.checkFieldBorrowOutlives(c, rec, right_res, right);
    if (right_res.type.info.borrow_only) try cy.sema_alias.holdElemIndexes(c, right_res.ir, right);
    try sema_borrow.addFieldBorrowLoan(c, rec, right_res);
    if (field_s.type.isManaged()) {
        try sema_borrow.checkFieldWriteAccess(c, rec, @intCast(field_s.idx), node);
    } else if (staticCaseCheck(field_s.type)) {
        // Another case takes away the payload that a borrow can point into (N-231). In the elements of a slice the
        // runtime check sees it.
        try sema_borrow.checkCaseWriteAccess(c, rec, @intCast(field_s.idx), try cy.sema_alias.inMarkedBuffer(c, rec.ir), node);
    }
    right_res = try sema_move.semaOwn(c, right_res, right);

    if (revive) |rv| {
        if (field_s.type.isManaged()) {
            // Store new value.
            const res = try sema_local.declareHiddenLocal(c, "_res", field_s.type, right_res, right);
            const res_local = try sema_expr.semaLocal(c, res.id, right);

            if (rv.partial) {
                // Some members of the old value are still alive. Destruct those only, after the new value is in
                // the place: an old `@deinit` that suspends and is cancelled finds the new value there (N-72).
                // (The moved out members belong to their new owners.)
                const field = sema.ExprResult.init(loc, field_s.type);
                const temp = try sema_local.declareHiddenLocal(c, "_temp", field_s.type, field, access_right_n);
                _ = try c.ir.pushStmt(.set_field, node, .{
                    .field = loc,
                    .right = res_local.ir,
                });
                c.varStack.items[res.id].type = .dead;
                const temp_ir = (try sema_expr.semaLocal(c, temp.id, access_right_n)).ir;
                // A fiber cancelled inside the destructor must not destruct the old value again, as
                // `sema_local.semaDestructLocal` does: its moved out members are gone, and the rest is being destructed.
                const saved_skip = c.cancel_pad_skip;
                const saved_skip_proc = c.cancel_pad_skip_proc;
                c.cancel_pad_skip = temp.id;
                c.cancel_pad_skip_proc = c.semaProcs.items.len;
                defer {
                    c.cancel_pad_skip = saved_skip;
                    c.cancel_pad_skip_proc = saved_skip_proc;
                }
                // The member holds the new value: a cancel pad of the destructor destructs it (`reviveMember`).
                const fields = c.proc().var_active_struct_fields.get(rv.var_id).?;
                const old_states = try c.alloc.dupe(bool, fields[rv.offset..rv.offset + rv.len]);
                defer c.alloc.free(old_states);
                reviveMember(c, rv);
                try sema_call_partial_destruct_member(c, temp_ir, field_s.type, old_states, access_right_n);
                c.varStack.items[temp.id].type = .dead;
                return;
            } else {
                // Move new value. The old value is not destructed: it was moved out.
                _ = try c.ir.pushStmt(.set_field, node, .{
                    .field = loc,
                    .right = res_local.ir,
                });
                c.varStack.items[res.id].type = .dead;
            }
        } else {
            _ = try c.ir.pushStmt(.set_field, node, .{
                .field = loc,
                .right = right_res.ir,
            });
        }

        reviveMember(c, rv);
        return;
    }

    if (field_s.type.isManaged()) {
        // Store new value.
        const res = try sema_local.declareHiddenLocal(c, "_res", field_s.type, right_res, right);
        const res_local = try sema_expr.semaLocal(c, res.id, right);
        try sema_call.semaPlacePads(c, loc);
        try cy.sema_alias.checkWrite(c, loc, node);

        if (placeHasCall(loc)) {
            // `v[next()].r = x`: the place is found once (`replaceManaged`).
            const ptr_t = try sema.getPtrType(c, field_s.type);
            const addr = try sema_expr.semaAddressOf(c, sema.ExprResult.init(loc, field_s.type), ptr_t, node);
            try replaceManaged(c, store, addr, field_s.type, res.id, res_local.ir, access_right_n, node);
        } else {
            // Move existing to temp local.
            const field = sema.ExprResult.init(loc, field_s.type);
            const temp = try sema_local.declareHiddenLocal(c, "_temp", field_s.type, field, access_right_n);

            // Move new value, then destruct the old one: a destructor that suspends and is cancelled finds the new
            // value in the place, not the half destructed old one.
            _ = try c.ir.pushStmt(.set_field, node, .{
                .field = loc,
                .right = res_local.ir,
            });
            c.varStack.items[res.id].type = .dead;
            try sema_local.semaDestructLocal(c, &c.varStack.items[temp.id], access_right_n);
            c.varStack.items[temp.id].type = .dead;
        }
    } else {
        right_res.ir = try store.value(c, right_res.ir, right);
        try sema_call.semaPlacePads(c, loc);
        const right_ir = try checkUnmanagedWrite(c, loc, field_s.type, right_res, right, node);
        _ = try c.ir.pushStmt(.set_field, node, .{
            .field = loc,
            .right = right_ir,
        });
    }
}

/// The place of an assignment while its right side is analyzed. The keys of the place (`k` of `xs[k].v = f()`) are
/// evaluated first, then the right side. The place is found last, because the right side can free what the place was in
/// (`docs/decisions/project_eval_order.md` "받는 쪽 포인터", N-79).
const StorePlace = struct {
    seq_start: usize,
    calls: u32,
    early: bool,

    fn begin(c: *cy.Chunk, place: *ir.Expr, node: *ast.Node) !StorePlace {
        const self = StorePlace{
            .seq_start = c.seq_pending.items.len,
            .early = sema_move.placeFoundEarly(place),
            // A builtin index (`xs[j]`) changes nothing but can panic, so it counts here: the place keeps its order
            // after the value (`ps[i].v = xs[j]`).
            .calls = c.ir.any_call_count,
        };
        if (self.early) try sema_move.seqPushPlaceKeys(c, place, node);
        return self;
    }

    /// Returns the value to store in a place that owns nothing. It is `right`, or a read of the hidden local that
    /// `right` is evaluated into when it calls and the place would be found before it.
    fn value(self: StorePlace, c: *cy.Chunk, right: *ir.Expr, right_n: *ast.Node) !*ir.Expr {
        if (!self.early or c.ir.any_call_count == self.calls or right.code == .local) return right;
        const res = try sema_local.declareHiddenLocal(c, "_res", right.type, sema.ExprResult.init(right, right.type), right_n);
        const read = try sema_expr.semaLocal(c, res.id, right_n);
        c.varStack.items[res.id].type = .dead;
        return read.ir;
    }

    /// Ends the keys of the place, once the place is found or before the locals of the statement are popped. A second
    /// call does nothing.
    fn end(self: StorePlace, c: *cy.Chunk) void {
        sema_move.seqPop(c, self.seq_start);
    }
};

/// Writes the managed value `res` (the hidden local `res_id`, dead after) to the place that `ptr` points to and
/// destructs the old value. The address is evaluated once, into a hidden local, because it can call (`v[next()] = x`).
/// The new value is written before the old one is destructed. So a destructor that suspends and is cancelled finds the
/// new value in the place, not the half destructed old one, and a destructor that changes the container does not write
/// through a stale address.
fn replaceManaged(c: *cy.Chunk, store: StorePlace, ptr: sema.ExprResult, t: *cy.Type, res_id: sema.LocalId, res: *ir.Expr, place_n: *ast.Node, node: *ast.Node) !void {
    var ptr_ir = ptr.ir;
    var place_id: ?sema.LocalId = null;
    if (ptr.ir.code != .local) {
        // The place is found here, after the right side: a cancel inside it destructs `_res` too.
        try sema_call.semaPlacePads(c, ptr.ir);
        const ptr_t = try sema.getPtrType(c, t);
        var addr = ptr;
        if (ptr.type != ptr_t) {
            addr = sema.ExprResult.init(try c.ir.newExpr(.bitcast, ptr_t, node, .{ .expr = ptr.ir }), ptr_t);
        }
        const place = try sema_local.declareHiddenLocal(c, "_place", ptr_t, addr, node);
        place_id = place.id;
        ptr_ir = (try sema_expr.semaLocal(c, place.id, node)).ir;
    }
    // Finding the place, here or in the local of `ptr`, took its managed keys. A destructor of the old value that
    // suspends and is cancelled must not release them again.
    store.end(c);
    const old = try c.ir.newExpr(.deref, t, node, .{ .expr = ptr_ir });
    const temp = try sema_local.declareHiddenLocal(c, "_temp", t, sema.ExprResult.init(old, t), place_n);
    const dst = if (place_id) |id| (try sema_expr.semaLocal(c, id, node)).ir else ptr_ir;
    _ = try c.ir.pushStmt(.set_deref, node, .{
        .ptr = dst,
        .right = res,
    });
    c.varStack.items[res_id].type = .dead;
    if (place_id) |id| c.varStack.items[id].type = .dead;
    try sema_local.semaDestructLocal(c, &c.varStack.items[temp.id], place_n);
    c.varStack.items[temp.id].type = .dead;
}

/// Whether finding the place `expr` calls a function (`v[next()].r`, `v[next()].o.?.r`).
fn placeHasCall(expr: *ir.Expr) bool {
    var cur = expr;
    while (true) {
        switch (cur.code) {
            .address_of => cur = cur.cast(.address_of).expr,
            .deref => cur = cur.cast(.deref).expr,
            .field => cur = cur.cast(.field).rec,
            .case => cur = cur.cast(.case).child,
            .unwrap_nz => cur = cur.cast(.unwrap_nz).option,
            .unwrap_addr => cur = cur.cast(.unwrap_addr).choice,
            .call, .call_ptr, .call_union, .call_trait => return true,
            else => return false,
        }
    }
}

/// The quick fix of a name hint on an assignment. None for a method (`p.total() = 3`), which cannot be assigned.
fn assignFix(c: *cy.Chunk, name: []const u8, node: *ast.Node) cy.compiler.ReportFix {
    const fix = cy.sema_hint.suggestedFix(c, name, node);
    if (std.mem.endsWith(u8, fix.text, ")")) return .{ .pos = cy.NullId, .end_pos = 0, .text = "" };
    return fix;
}

/// Whether the borrow checker needs exclusive access to replace a value of type `t`: the old value is destructed
/// (`isManaged`), or another case takes away the payload that a borrow can point into (`holdsUnsafeCase`, N-231). An
/// option or a choice of borrows (`?&int`) is left out: the borrow checker sees a local of it as the borrow that it
/// holds, and a capture of it (`while w |q|`) as a copy of that borrow, so the check would ask for its lender. A borrow
/// into its payload (`&w.?`) is a known hole (N-232).
fn staticCaseCheck(t: *cy.Type) bool {
    if (t.isManaged()) return true;
    if (t.info.borrow_only and t.kind() != .struct_t) return false;
    return t.holdsUnsafeCase(0);
}

/// Checks a write of a value that owns no memory to `place` and returns what to write. A value that holds a case with a
/// payload that is not plain data (`Type.holdsUnsafeCase`: `?fn() -> int`, `case f fn() -> int`) can be borrowed past
/// its unwrap (`&m.cb.?`, `switch c: case .f |&x|`), so the runtime exclusivity check has to see the write (N-231).
/// Its right side is held in a hidden local first, like a managed value.
fn checkUnmanagedWrite(c: *cy.Chunk, place: *ir.Expr, t: *cy.Type, right: sema.ExprResult, right_n: *ast.Node, node: *ast.Node) !*ir.Expr {
    if (!t.holdsUnsafeCase(0)) return right.ir;
    const res = try sema_local.declareHiddenLocal(c, "_res", t, right, right_n);
    const read = try sema_expr.semaLocal(c, res.id, right_n);
    try cy.sema_alias.checkWrite(c, place, node);
    return read.ir;
}

/// A member that is assigned to while some of its partial-move states are dead.
const ReviveMember = struct {
    var_id: sema.LocalId,
    /// Offset of the member's states in the owner's state vector.
    offset: usize,
    len: usize,
    /// Some states of the member are still alive. The old value needs a partial destruct.
    partial: bool,
};

/// The member `rv` is alive again.
fn reviveMember(c: *cy.Chunk, rv: ReviveMember) void {
    const fields = c.proc().var_active_struct_fields.get(rv.var_id).?;
    @memset(fields[rv.offset..rv.offset + rv.len], true);
    if (std.mem.findScalar(bool, fields, false) == null) {
        // Every member is alive. The variable is whole again.
        _ = c.proc().var_active_struct_fields.remove(rv.var_id);
        c.varStack.items[rv.var_id].has_inactive_struct_fields = false;
    }
}

/// Partially destruct the struct member `field_loc`: only its members that `states` marks alive.
fn sema_call_partial_destruct_member(c: *cy.Chunk, field_loc: *ir.Expr, field_t: *cy.Type, states: []bool, node: *ast.Node) !void {
    const ptr_t = try sema.getPtrType(c, field_t);
    const field = sema.ExprResult.init(field_loc, field_t);
    const addr = try sema_expr.semaAddressOf(c, field, ptr_t, node);
    const layout = try sema_access.ensure_partial_struct_layout(c, states);
    const dtor = try sema.get_partial_dtor(c, field_t, layout, node);
    const arg = Argument.initPreResolved(node, addr);
    const call = try c.semaCallFunc2(dtor, &.{arg}, &.{}, node);
    _ = try c.ir.pushStmt(.discard, node, .{ .expr = call.ir });
}

fn semaAssignToGlobal(c: *cy.Chunk, left: sema.ExprResult, left_n: *ast.Node, right: sema.ExprResult, right_n: *ast.Node, node: *ast.Node) !void {
    const var_t = (try c.getSymValueType(left.data.varSym)).?;
    if (var_t.isManaged()) {
        const res = try sema_local.declareHiddenLocal(c, "_res", var_t, right, right_n);
        const res_local = try sema_expr.semaLocal(c, res.id, right_n);
        try cy.sema_alias.checkWrite(c, left.ir, node);

        // Write the new value, then destruct the old one: an old `@deinit` that suspends and is cancelled finds the
        // new value in the global, not the half destructed old one (N-72).
        const temp = try sema_local.declareHiddenLocal(c, "_temp", var_t, left, left_n);
        _ = try c.ir.pushStmt(.set_global, node, .{
            .sym = left.data.varSym,
            .expr = res_local.ir,
        });
        c.varStack.items[res.id].type = .dead;
        try sema_local.semaDestructLocal(c, &c.varStack.items[temp.id], left_n);
        c.varStack.items[temp.id].type = .dead;
    } else {
        const right_ir = try checkUnmanagedWrite(c, left.ir, var_t, right, right_n, node);
        _ = try c.ir.pushStmt(.set_global, node, .{
            .sym = left.data.varSym,
            .expr = right_ir,
        });
    }
}

/// A node of the left side of `x op= y` whose value is held in the hidden local `id` for the statement.
pub const PlaceSubst = struct {
    node: *ast.Node,
    id: sema.LocalId,
    /// The node is read once and takes the value out of the local (`semaMultiStmt`), which then has nothing to
    /// destruct. Without it the node reads the local each time (`stabilizeOpAssignLeft`).
    take: bool = false,
    /// The value that `semaMultiStmt` evaluated into the local, for the checks that look at how a borrow was made
    /// (`out.p, n = &G, 1`).
    orig: ?*ir.Expr = null,
};

/// Whether `node` was evaluated into a hidden local. Its node is then not the source of its value.
fn isPlaceSubst(c: *cy.Chunk, node: *ast.Node) bool {
    for (c.place_subst.items) |e| {
        if (e.node == node) return true;
    }
    return false;
}

/// Whether `res` is a hidden local that holds a temporary (`sema_move.semaManage`) or a part of one, reached without a
/// reference: `mk().n` of a type with `@deinit`, `mkW().a.n`, `(move w.a).n`, `mkC().!one.n`. A write there is lost when
/// the temporary is destructed (N-261).
fn isTempPart(c: *cy.Chunk, res: sema.ExprResult) bool {
    var cur = res.ir;
    while (true) {
        switch (cur.code) {
            .field => cur = cur.cast(.field).rec,
            .case => cur = cur.cast(.case).child,
            .deref => {
                // A part in place of the value: the payload of a choice (`mkC().!one`, `*unwrap_addr(&value, tag)`) or
                // an element of a vector (`mkArr()[0]`, `*value.@index_addr(i)`). Any other pointer or borrow is memory
                // that outlives the statement.
                const inner = cur.cast(.deref).expr;
                const addr = switch (inner.code) {
                    .unwrap_addr => inner.cast(.unwrap_addr).choice,
                    .call => b: {
                        const call = inner.cast(.call);
                        if (call.numArgs == 0 or !std.mem.eql(u8, call.func.name(), "@index_addr")) return false;
                        break :b call.args[0];
                    },
                    else => return false,
                };
                if (addr.code != .address_of) return false;
                cur = addr.cast(.address_of).expr;
                if (inner.code == .call and cur.type.kind() != .vector and cur.type.kind() != .partial_vector) return false;
            },
            .local => break,
            else => return false,
        }
        if (cur.type.isRefLike()) return false;
    }
    const id = cy.sema_alias.liveLocalOfIr(c, cur.cast(.local).id) orelse return false;
    return c.varStack.items[id].lifetime.kind == .temp;
}

/// Whether `res` is a value made for the statement, not a place. It is one when it reads a hidden local that
/// `stabilizeOpAssignLeft` evaluated a call into (`mk().a += 1`), or a field in the value of such a local
/// (`mk().i.a += 1`). A field behind a reference is not (`get_ref().i.a += 1`).
pub fn isHeldOperand(c: *cy.Chunk, res: sema.ExprResult) bool {
    var cur = res.ir;
    while (true) {
        switch (cur.code) {
            .field => cur = cur.cast(.field).rec,
            .case => cur = cur.cast(.case).child,
            .local => break,
            else => return false,
        }
        if (cur.type.isRefLike()) return false;
    }
    const ir_id = cur.cast(.local).id;
    for (c.place_subst.items) |e| {
        if (!e.take and c.varStack.items[e.id].inner.local.id == ir_id and c.varStack.items[e.id].type == .local) return true;
    }
    return false;
}

/// The value that a hidden local of `semaMultiStmt` was given, when `res` reads one, else `res.ir`.
pub fn multiOrigIr(c: *cy.Chunk, res: sema.ExprResult) *ir.Expr {
    const id = res.recParentLocal() orelse return res.ir;
    for (c.place_subst.items) |e| {
        if (e.take and e.id == id) return e.orig orelse res.ir;
    }
    return res.ir;
}

/// Whether `id` is a hidden local of `semaMultiStmt` that took a borrow without an owner local (`g, n = &G, 1`). It
/// ends with the statement, so the place that takes the borrow is bound to no owner, like `g = &G` (N-58).
pub fn isOwnerlessMultiTemp(c: *cy.Chunk, id: sema.LocalId) bool {
    if (c.varStack.items[id].parent_local != cy.NullId) return false;
    for (c.place_subst.items) |e| {
        if (e.take and e.id == id) return true;
    }
    return false;
}

/// Returns a read of the hidden local that `stabilizeOpAssignLeft` or `semaMultiStmt` evaluated `node` into, or null
/// when they did not evaluate it.
pub fn semaPlaceSubst(c: *cy.Chunk, node: *ast.Node) !?sema.ExprResult {
    var i = c.place_subst.items.len;
    while (i > 0) {
        i -= 1;
        const e = c.place_subst.items[i];
        if (e.node != node) continue;
        // The node is analyzed again when a call tries another overload (`@set_index` of `int` and of `str`), and the
        // IR of the first analysis is dropped. The value is taken once, by the IR that is kept.
        if (e.take) c.varStack.items[e.id].type = .local;
        var res = try sema_expr.semaLocal(c, e.id, node);
        if (e.take) {
            c.varStack.items[e.id].type = .dead;
            res.owned = true;
        }
        return res;
    }
    return null;
}

/// Holds the receivers and indexes in the left side of `x op= y` that call a function in hidden locals. Each is
/// evaluated once, before the right side. Examples are `f()[g()] += 1`, `get(p).a += 1`, `ptr().* += 1`,
/// `a[ix + 1] += 1` with a user `+`, and `h.items[0] += 1` with a user `@get`. `x op= y` is `x = x op y`, and the left
/// side is analyzed twice: once to read and once to write. Both analyses then read the local. A variable, a field, a
/// constant and a builtin operation of those are analyzed twice as before, so `x += 1`, `a[i] += 1` and `a[i + 1] += 1`
/// keep their IR.
fn stabilizeOpAssignLeft(c: *cy.Chunk, node: *ast.Node, top: bool) !void {
    switch (node.type()) {
        .ident, .at_lit => {},
        .group => try stabilizeOpAssignLeft(c, node.cast(.group).child, top),
        .accessExpr => {
            try stabilizeOpAssignLeft(c, node.cast(.accessExpr).left, false);
            // A receiver `h.items` that `@get` gives.
            if (!top) try holdPath(c, node);
        },
        .deref => try stabilizeOpAssignLeft(c, node.cast(.deref).left, false),
        // `xs[f()].o.?.n += 1` (N-73).
        .unwrap => {
            try stabilizeOpAssignLeft(c, node.cast(.unwrap).opt, false);
            try holdPath(c, node);
        },
        .index_expr => {
            const index = node.cast(.index_expr);
            try stabilizeOpAssignLeft(c, index.left, false);
            for (index.args.slice()) |arg| {
                if (arg.type() == .range) {
                    // `m[f()..g(), j] += v` reads the bounds once.
                    const range = arg.cast(.range);
                    if (range.start) |start| if (!isConstOperand(start)) try holdOperand(c, start, true);
                    if (range.end) |end| if (!isConstOperand(end)) try holdOperand(c, end, true);
                } else if (!isConstOperand(arg)) {
                    try holdOperand(c, arg, true);
                }
            }
            // A receiver `m[k]` that a user `@index` gives.
            if (!top) try holdPath(c, node);
        },
        .callExpr => {
            const call = node.cast(.callExpr);
            if (top) {
                // `meta.access(rec, name) op= y`.
                if (call.args.len == 2) try stabilizeOpAssignLeft(c, call.args.ptr[0], false);
                return;
            }
            try holdOperand(c, node, false);
        },
        else => {
            if (!isConstOperand(node)) try holdOperand(c, node, false);
        },
    }
}

/// A variable or a literal. Evaluating it twice gives the same value and nothing else.
fn isConstOperand(node: *ast.Node) bool {
    return switch (node.type()) {
        .ident, .at_lit, .binLit, .decLit, .hexLit, .octLit, .floatLit, .trueLit, .falseLit, .noneLit, .void_lit,
        .string_lit, .raw_string_lit, .sq_string_lit, .string_multi_lit, .raw_string_multi_lit, .sq_string_multi_lit,
        .dot_lit, .error_lit => true,
        .group => isConstOperand(node.cast(.group).child),
        else => false,
    };
}

/// A literal: its value does not depend on the variables that a `multi_stmt` stores to. A group or a unary operation
/// is one when its operand is (`(1)`, `-4`), not when it reads a variable (`(a)`, `-(x)`).
pub fn isLiteralOperand(node: *ast.Node) bool {
    return switch (node.type()) {
        .ident, .at_lit => false,
        .group => isLiteralOperand(node.cast(.group).child),
        .unary_expr => isLiteralOperand(node.cast(.unary_expr).child),
        else => isConstOperand(node),
    };
}

/// Analyzes a multiple assignment (`a, b = b, a + b`) or declaration (`a, b := 0, 1`). Every right side that is not a
/// literal is evaluated, from left to right, into a hidden local first. Then each pair is analyzed as its own
/// assignment or declaration, whose right side reads the hidden local (`place_subst`). A literal is left in place, so
/// that it takes the type of its target (`i32` `x, y = 0, 1`).
pub fn semaMultiStmt(c: *cy.Chunk, node: *ast.Node) !void {
    const multi = node.cast(.multi_stmt);
    const var_start = c.varStack.items.len;
    const subst_start = c.place_subst.items.len;
    defer c.place_subst.items.len = subst_start;
    // The pairs whose right side moved the local that they assign.
    var moved_by_right: [256]bool = @splat(false);
    if (multi.stmts.len > 256) return c.reportError("Too many places in a multiple assignment.", node);
    for (multi.stmts, 0..) |stmt, pair_idx| {
        const right = if (multi.decl) stmt.cast(.var_decl).right else stmt.cast(.assign_stmt).right;
        if (isLiteralOperand(right)) continue;
        // The type of the place is a hint, like the target type of a single assignment (`i32` `a, b = b * 2, 1 + 1`,
        // `p, q = {x: 1, y: 2}, p`). The assignment then checks the value as before.
        var cstr: sema.Cstr = .{};
        if (!multi.decl) {
            if (placeTypeHint(c, stmt.cast(.assign_stmt).left)) |place_t| {
                cstr = .{ .target_t = place_t, .fit_target = true };
            }
        }
        // The right side of a pair can move the local that the pair assigns (`xs, n = xs.appended(v), n + 1`, the
        // buffer reuse of `sema_call.reuseSliceBuffer`): the assignment gives it a value again, as in `xs = ...`.
        const revive_id: ?sema.LocalId = if (multi.decl) null else placeLocal(c, stmt.cast(.assign_stmt).left);
        const revive = AssignRevive{ .id = revive_id orelse 0, .block = @intCast(c.semaBlocks.items.len - 1), .prev = c.assign_revive };
        const saved_revive = c.assign_revive;
        if (revive_id != null) c.assign_revive = &revive;
        const res = blk: {
            defer c.assign_revive = saved_revive;
            break :blk try c.semaExpr(right, cstr);
        };
        if (revive_id) |id| {
            if (c.varStack.items[id].type == .dead) moved_by_right[pair_idx] = true;
        }
        if (res.type.kind() == .void or res.type.kind() == .never) {
            return c.reportError("Expected a value.", right);
        }
        // A declaration keeps the value past the statement, so it cannot borrow a temporary, like `r := &mk().x`.
        if (multi.decl and res.type.info.borrow_only and (res.resType == .value or res.resType == .value_field)) {
            if (res.recParentLocal()) |parent_local| {
                if (c.varStack.items[parent_local].lifetime.kind == .temp) {
                    const name = c.nodeString(stmt.cast(.var_decl).name);
                    return c.reportErrorFmt("Cannot assign to local `{}` a value that has a shorter lifetime.", &.{v(name)}, right);
                }
            }
        }
        const owned = try sema_move.semaOwn(c, res, right);
        if (owned.type.info.borrow_only) try cy.sema_alias.holdElemIndexes(c, owned.ir, right);
        const temp = try sema_local.declareHiddenLocal(c, "_multi", owned.type, owned, right);
        // A borrow (`r, q = &x, 1`) keeps its owner borrowed while it waits in the hidden local, and the place that
        // takes it is bound to that owner, not to the hidden local.
        // The hidden local is a declaration (`_multi := &G.xs[0]`), checked like one.
        try sema_borrow.checkBindBorrow(c, temp.id, owned, right);
        try sema_borrow.bindBorrowLocal(c, temp.id, owned);
        // A value that holds no borrow (`r = f(first(&xs[0]))` of an `int`) keeps none of those of the arguments.
        if (owned.type.info.borrow_only) {
            try cy.sema_alias.keepLocalBorrow(c, temp.id, c.varStack.items[temp.id].parent_local, owned.ir);
        }
        try c.place_subst.append(c.alloc, .{ .node = right, .id = temp.id, .take = true, .orig = owned.ir });
    }
    for (multi.stmts, 0..) |stmt, pair_idx| {
        if (multi.decl) {
            try sema_local.localDecl(c, stmt.cast(.var_decl));
        } else {
            const assign = stmt.cast(.assign_stmt);
            try semaAssignStmt(c, stmt, assign.left, assign.right, .{ .moved_by_right = moved_by_right[pair_idx] });
        }
    }
    // The borrows moved to their places.
    for (c.place_subst.items[subst_start..]) |e| {
        sema_borrow.unbindBorrowLocal(c, &c.varStack.items[e.id]);
    }
    // The hidden locals end with the statement, so that `a, b = b, a` in a loop body or many times in a function
    // does not use up the locals. Their values were taken, and they have nothing to destruct. The hidden locals of a
    // declaration stay below the names it declares until the block ends.
    if (!multi.decl) try sema_local.popLocals(c, var_start, node);
}

/// The local that a place of a `multi_stmt` names (`a`), if an assignment can give it a value again. A hidden local and
/// a top level local that the next input of a session reads are not such locals.
fn placeLocal(c: *cy.Chunk, node: *ast.Node) ?sema.LocalId {
    if (node.type() != .ident or c.semaProcs.items.len == 0) return null;
    const entry = c.proc().var_cache_entries.get(c.nodeString(node)) orelse return null;
    if (entry.type != .local) return null;
    const id = entry.data.local.varId;
    const local = &c.varStack.items[id];
    if (local.type != .local or local.inner.local.hidden or sema_move.isPersistedMainLocal(c, id)) return null;
    return id;
}

/// The type of a place of a `multi_stmt` that is known without analyzing it: a local (`a`) or a field of one
/// (`p.x`, `self.x`). Analyzing the place would evaluate it before the right side and could move or borrow. Other
/// places (`xs[i]`, `f().x`, a global) give no hint.
fn placeTypeHint(c: *cy.Chunk, node: *ast.Node) ?*cy.Type {
    switch (node.type()) {
        .group => return placeTypeHint(c, node.cast(.group).child),
        .ident => {
            if (c.semaProcs.items.len == 0) return null;
            const entry = c.proc().var_cache_entries.get(c.nodeString(node)) orelse return null;
            if (entry.type != .local) return null;
            const local = &c.varStack.items[entry.data.local.varId];
            if (local.type != .local) return null;
            return local.decl_t;
        },
        .accessExpr => {
            const access = node.cast(.accessExpr);
            if (access.right.type() != .ident) return null;
            var rec_t = placeTypeHint(c, access.left) orelse return null;
            if (rec_t.getRefLikeChild()) |child_t| rec_t = child_t;
            if (rec_t.kind() != .struct_t) return null;
            const name = c.nodeString(access.right);
            for (rec_t.cast(.struct_t).fields()) |field| {
                if (std.mem.eql(u8, field.sym.head.name(), name)) return field.type;
            }
            return null;
        },
        else => return null,
    }
}

/// `holdOperand` of a path whose calls are in hidden locals already. The IR of a path that is a place is dropped, so its
/// analysis must not add a statement (`Chunk.place_trial`): the key that it would hold has no consumer.
fn holdPath(c: *cy.Chunk, node: *ast.Node) !void {
    const saved = c.place_trial;
    c.place_trial = true;
    defer c.place_trial = saved;
    try holdOperand(c, node, false);
}

/// Evaluates `node` into a hidden local that lives until the statement ends, when its evaluation calls a function:
/// a call, a user operator (`` `+` ``, `@index`, `@get`) or a builtin one that is a function (`str` `+`). An
/// expression without a call (a field, `i + 1` of `int`, `p.*`) is analyzed again by the read and the write, so its
/// IR does not change. The IR of this analysis is then not used, and what it generated is discarded
/// (`sema_func.Probe`, N-181).
///
/// A `key` (an index or a bound of `m[k] op= y`) that is a place and calls a function (`M[pick(&ss).*]`, `M[ss[f()]]`,
/// `xs[get(p).n]`) is copied into the local, so that the read and the write call it once (N-236). A place on the path
/// to the write is not copied: the write would go to the copy.
fn holdOperand(c: *cy.Chunk, node: *ast.Node, key: bool) !void {
    const calls_before = c.ir.call_count;
    const key_calls_before = c.ir.key_call_count;
    const probe = try sema_func.Probe.begin(c);
    const res = c.semaExprSkipSym(node, .{}) catch |err| {
        probe.keep(c);
        return err;
    };
    const held = held: {
        if (c.ir.call_count == calls_before) break :held false;
        // `.value_field`: what `@get` gives.
        if (res.resType != .value and res.resType != .value_field) break :held false;
        // A place is read again like a variable, except a key.
        if (res.addressable) {
            // The release of a temporary (`@destruct`) is not a call of the key.
            if (!key or c.ir.key_call_count == key_calls_before) break :held false;
            if (res.type.kind() == .borrow or res.type.kind() == .ex_borrow or res.type.info.borrow_only or res.type.info.no_copy) break :held false;
            if (res.type.kind() == .void or res.type.kind() == .never) break :held false;
            break :held true;
        }
        if (res.type.kind() == .void or res.type.kind() == .never) break :held false;
        // A managed value that is not owned has no local to own it.
        if (res.type.isManaged() and !res.owned) break :held false;
        break :held true;
    };
    if (!held) {
        probe.discard(c);
        return;
    }
    probe.keep(c);
    // A copied key is owned by the local, as `sema_move.holdPlaceKeys` copies a lent key.
    const init = if (res.addressable) try sema_expr.sema_copy(c, res, node) else res;
    const temp = try sema_local.declareHiddenLocal(c, "_place", res.type, init, node);
    c.varStack.items[temp.id].lifetime = .initTemp();
    try c.place_subst.append(c.alloc, .{ .node = node, .id = temp.id });
}

const AssignOptions = struct {
    rhsOpAssignBinExpr: bool = false,
    /// A `multi_stmt` moved the local on the left in the right side of this pair, under `assign_revive`
    /// (`xs, n = xs.appended(v), n + 1`): the assignment gives it its value again.
    moved_by_right: bool = false,
};

/// Reports an assignment to a part of a constant, or to a captured local that the lambda cannot change. A const is
/// expanded at each use, so an element or field of it is a temporary copy. Writing to it would change nothing, so
/// `I[0] = 5` and `P.x = 1` on a const are errors, like `I = 5`.
fn checkConstPart(c: *cy.Chunk, left_n: *ast.Node) !void {
    var root = left_n;
    while (true) {
        switch (root.type()) {
            .index_expr => root = root.cast(.index_expr).left,
            .accessExpr => root = root.cast(.accessExpr).left,
            else => break,
        }
    }
    if (root.type() != .ident) return;
    const name = root.cast(.ident).name.slice();
    if (c.semaProcs.items.len > 0 and sema_local.isCopyCapture(c, name)) {
        const part = if (root == left_n) "" else "a part of ";
        return c.reportErrorFmt("Cannot assign to {}`{}` in the lambda. The lambda keeps a copy of it from when it was created. Declare it with `^T` to share it with the lambda.", &.{v(part), v(name)}, left_n);
    }
    if (root == left_n and c.semaProcs.items.len > 0) {
        // A part of a reference or of a borrow (`n.x = 1`) is the shared value, which the lambda can change.
        if (sema_local.sharedCaptureType(c, name)) |val_t| {
            return sema_local.reportSharedCaptureAssign(c, name, val_t, left_n);
        }
    }
    if (root == left_n) return;
    const res = try sema_local.lookupIdent(c, name, root);
    if (res == .static and res.static.type == .const_) {
        return c.reportErrorFmt("Cannot assign to a part of the constant `{}`, which is copied at each use. Declare it with `global` to change it.", &.{v(name)}, left_n);
    }
}

pub fn semaAssignStmt(c: *cy.Chunk, node: *ast.Node, left_n: *ast.Node, right: *ast.Node, opts: AssignOptions) !void {
    var var_start = c.varStack.items.len;
    const subst_start = c.place_subst.items.len;
    defer c.place_subst.items.len = subst_start;
    try checkConstPart(c, left_n);
    if (opts.rhsOpAssignBinExpr) {
        try stabilizeOpAssignLeft(c, left_n, true);
    }
    switch (left_n.type()) {
        .index_expr => {
            const left = left_n.cast(.index_expr);
            try sema_access.checkIndexArgs(c, left, left_n);
            var final_right = right;
            if (opts.rhsOpAssignBinExpr and try sema_call.semaOpAssignMethodOn(c, node, true)) {
                // An element with an `op=` method (`rows[i] += x`, a slice) is changed in place, with its container
                // and index read once above. Without it the element would be read, a new value made and written
                // back, which copies a slice for each append.
                try sema_local.popLocals(c, var_start, node);
                return;
            }
            if (opts.rhsOpAssignBinExpr) {
                // Push bin expr.
                const op_assign = right.cast(.op_assign_stmt);
                final_right = try c.parser.ast.newNodeErase(.binExpr, .{
                    .left = left_n,
                    .right = op_assign.right,
                    .op = op_assign.op,
                    .op_pos = op_assign.assign_pos,
                });
            }

            try semaAssignToIndexStmt(c, left, final_right, opts.rhsOpAssignBinExpr, node);
            try sema_local.popLocals(c, var_start, node);
            if (cy.Trace) {
                try sema_stmt.check_locals(c, var_start, node);
            }
            return;
        },
        .accessExpr => {
            const left = left_n.cast(.accessExpr);

            try checkElemCopyWriteNode(c, left.left, node);
            // A value that `semaMultiStmt` evaluated is read from its hidden local, not analyzed again from its node.
            if (!opts.rhsOpAssignBinExpr and !isPlaceSubst(c, right) and try sema_call.reuseMemberSliceBuffer(c, left_n, right, node)) {
                try sema_local.popLocals(c, var_start, node);
                return;
            }
            var rec = try c.semaExprSkipSym(left.left, .{});
            if (!rec.addressable) {
                rec = try sema_move.semaManage(c, rec, left.left);
            }
            const name = left.right.as_name();
            try semaAssignToAccessStmt(c, var_start, left.left, rec, left.right, name, right, opts, node);
            try sema_local.popLocals(c, var_start, node);
            if (cy.Trace) {
                try sema_stmt.check_locals(c, var_start, node);
            }
            return;
        }, 
        .callExpr => {
            const call = left_n.cast(.callExpr);
            const sym = try cte.evalSym(c, call.callee);
            const access_fn = try sema_call.requireFuncSym(c, sym, call.callee);
            if (access_fn.first == c.sema.access_fn) {
                if (call.args.len != 2) {
                    return c.reportError("Expected 2 arguments, the receiver and the member name.", left_n);
                }

                var rec = try c.semaExprSkipSym(call.args.ptr[0], .{});
                if (!rec.addressable) {
                    rec = try sema_move.semaManage(c, rec, call.args.ptr[0]);
                }
                const name = try cte.evalCheck(c, call.args.ptr[1], c.sema.str_t);
                defer c.heap.destructValue(name);

                try semaAssignToAccessStmt(c, var_start, call.args.ptr[0], rec, call.args.ptr[1], name.value.asString(), right, opts, node);
                try sema_local.popLocals(c, var_start, node);
                if (cy.Trace) {
                    try sema_stmt.check_locals(c, var_start, node);
                }
                return;
            }
        },
        .deref => {
            const ptr_n = left_n.cast(.deref).left;
            var ptr = try c.semaExpr(ptr_n, .{});
            ptr = try sema_move.semaManage(c, ptr, ptr_n);

            var child_t: *cy.Type = undefined;
            if (ptr.type.kind() == .pointer) {
                child_t = ptr.type.cast(.pointer).child_t;
            } else if (ptr.type.kind() == .borrow) {
                child_t = ptr.type.cast(.borrow).child_t;
            } else if (ptr.type.kind() == .ex_borrow) {
                child_t = ptr.type.cast(.ex_borrow).child_t;
            } else {
                return c.reportError("Expected a pointer type.", ptr_n);
            }
            try cy.sema_type.requireValueType(c, child_t, "assigned", left_n);
            const expr = sema.Cstr.initRequire(child_t);
            const store = try StorePlace.begin(c, ptr.ir, left_n);
            errdefer store.end(c);
            const right_val = try c.semaExprOrOpAssignBinExpr(right, expr, opts.rhsOpAssignBinExpr);
            // A borrow that is stored behind a pointer or a borrow (`pp.* = &z`) is stored in the value that it points
            // to, like a borrow that is stored in a field.
            try sema_borrow.checkFieldBorrowOutlives(c, ptr, right_val, right);
            try sema_borrow.addFieldBorrowLoan(c, ptr, right_val);
            // A local on the right is borrowed: own a copy, or the local and the target release one value twice.
            var right_res = try sema_move.semaOwn(c, right_val, right);

            if (child_t.isManaged()) {
                try sema_borrow.checkWriteAccess(c, ptr, node);
                const res = try sema_local.declareHiddenLocal(c, "_res", child_t, right_res, right);
                const res_local = try sema_expr.semaLocal(c, res.id, right);
                try sema_call.semaPlacePads(c, ptr.ir);
                // The check can hold the pointer in a hidden local (`sema_alias.holdPointer`): the write uses that one.
                const checked = try c.ir.newExpr(.deref, child_t, left_n, .{ .expr = ptr.ir });
                try cy.sema_alias.checkWrite(c, checked, left_n);
                var ptr_held = ptr;
                ptr_held.ir = checked.cast(.deref).expr;
                try replaceManaged(c, store, ptr_held, child_t, res.id, res_local.ir, left_n, left_n);
            } else {
                if (staticCaseCheck(child_t)) try sema_borrow.checkCaseWriteAccess(c, ptr, null, false, node);
                const place = try c.ir.newExpr(.deref, child_t, left_n, .{ .expr = ptr.ir });
                right_res.ir = try store.value(c, right_res.ir, right);
                try sema_call.semaPlacePads(c, ptr.ir);
                const right_ir = try checkUnmanagedWrite(c, place, child_t, right_res, right, left_n);
                _ = try c.ir.pushStmt(.set_deref, left_n, .{
                    .ptr = ptr.ir,
                    .right = right_ir,
                });
            }
            // Before the locals of the keys go: `seqPop` would put back a key whose local is gone.
            store.end(c);
            try sema_local.popLocals(c, var_start, node);
            if (cy.Trace) {
                try sema_stmt.check_locals(c, var_start, node);
            }
            return;
        },
        .ident => {
            var right_res: sema.ExprResult = undefined;
            if (!opts.rhsOpAssignBinExpr) {
                c.assign_left = left_n;
            }
            const leftRes = c.semaExprSkipSym(left_n, .{}) catch |err| {
                c.assign_left = null;
                return err;
            };
            c.assign_left = null;
            const leftT = leftRes.type;
            if (leftRes.resType == .value_local) {
                const id = leftRes.data.value_local;
                const svar = &c.varStack.items[id];
                // A value assigned as a whole is no copy of an element (`checkElemCopyWrite`).
                svar.elem_copy = false;
                cy.sema_alias.noteScopeParamWrite(c, id);
                if (svar.inner.local.isParam and svar.inner.local.lent) {
                    // `sema_local.lendParams` copies a param that the source replaces, so a lent one is not written.
                    return c.reportError("Internal error: a lent parameter is written.", node);
                }

                if (svar.type == .dead and id < c.block().varStart and !movedInBlock(c, id) and !opts.moved_by_right) {
                    // A loop body or a branch would leave the local alive on one path and moved on another.
                    return reportAssignMovedOuter(c, id, left_n);
                }

                var right_cstr = sema.Cstr.initRequire(svar.decl_t);
                right_cstr.assign_to_local = true;
                // The right side can move the local (`r = eat(r)`): the assignment gives it a value again.
                const revive = AssignRevive{ .id = id, .block = @intCast(c.semaBlocks.items.len - 1), .prev = c.assign_revive };
                const saved_revive = c.assign_revive;
                if (!opts.rhsOpAssignBinExpr and !svar.inner.local.hidden and !sema_move.isPersistedMainLocal(c, id)) {
                    c.assign_revive = &revive;
                }
                var borrow_init: sema.ExprResult = undefined;
                {
                    defer c.assign_revive = saved_revive;
                    right_res = try semaAssignRight(c, left_n, right, right_cstr, opts.rhsOpAssignBinExpr);
                    if (right_res.resType == .value and right_res.data.value.has_aux_local) {
                        // The vector of the literal ends with this block.
                        const lifetime = c.varStack.items[id].lifetime;
                        if (lifetime.kind == .block and lifetime.block_depth < c.proc().block_depth) {
                            const name = c.varStack.items[id].name();
                            return c.reportErrorFmt("Cannot assign a `[&]T` literal to `{}` in an inner block. Its elements end with the block, but `{}` outlives it. Assign it in the block of `{}`, or use a slice.", &.{v(name), v(name), v(name)}, right);
                        }
                        var_start += 1;
                    }
                    try sema_borrow.checkBorrowOutlives(c, id, right_res, right);
                    // `svar` can be stale here: the right side can add locals.
                    if (staticCaseCheck(c.varStack.items[id].decl_t) and c.varStack.items[id].type != .dead) {
                        // The old value is destructed, or another case takes away the payload that a borrow can
                        // point into (`staticCaseCheck`).
                        try sema_borrow.checkExclusiveBorrowOfField(c, id, sema.borrow_field_whole, true, node);
                    }
                    borrow_init = right_res;
                    right_res = try sema_move.semaOwn(c, right_res, right);
                    if (right_res.type.info.borrow_only) try cy.sema_alias.holdElemIndexes(c, right_res.ir, right);
                }
                // A local that was moved, before the statement or by its right side, has no value to destruct.
                const moved = c.varStack.items[id].type == .dead;
                if (moved and sema_move.isPersistedMainLocal(c, id)) {
                    // A failure of the right side at runtime would leave the moved local to the next input.
                    const name = c.varStack.items[id].name();
                    return c.reportErrorFmt("Cannot assign to the top level variable `{}` of the REPL after it was moved. Declare it again with `{} := ...`.", &.{v(name), v(name)}, left_n);
                }

                if (right_res.type.isManaged()) {
                    const tempv = try sema_local.declareHiddenLocal(c, "_temp", right_res.type, right_res, right);
                    right_res = try sema_expr.semaLocal(c, tempv.id, node);
                    if (!moved) {
                        try sema_local.semaDestructLocal(c, &c.varStack.items[leftRes.data.value_local], left_n);
                    }
                    c.varStack.items[tempv.id].type = .dead;
                }
                if (moved) try reviveLocal(c, id);

                const local = &c.varStack.items[leftRes.data.value_local];
                if (local.has_inactive_struct_fields) {
                    // Assigning to partially moved variable.
                    // Must be in the same scope level.
                    if (leftRes.data.value_local < c.block().varStart) {
                        return c.reportError("A partially moved variable can only be assigned in the block that declares it.", left_n);
                    }

                    // Clear inactive struct fields.
                    _ = c.proc().var_active_struct_fields.remove(leftRes.data.value_local);
                    local.has_inactive_struct_fields = false;
                }

                // The local now holds a different borrow. In a block inside the one that declared the local, the old
                // borrow is still held where the blocks join when this block does not run (`if c: r = &x`). So the
                // owners of the old borrow stay as loans until the local ends.
                const local_id = leftRes.data.value_local;
                var kept = try sema_borrow.heldOwners(c, local_id);
                defer kept.deinit(c.alloc);
                // A value out of the local's own borrow (`r = idi(r)`, `s = s[0..1]`) borrows what it did, so the
                // local keeps its owner and its loans (N-370).
                const self_src = sema_borrow.derivesFromLocal(c, borrow_init, local_id);
                const saved = local.*;
                if (local_id >= c.block().varStart and !self_src) kept.clearRetainingCapacity();
                const was_deep = local.borrow_deep;
                sema_borrow.unbindBorrowLocal(c, local);
                try sema_borrow.checkBindBorrow(c, local_id, borrow_init, right);
                try sema_borrow.bindBorrowLocal(c, local_id, borrow_init);
                if (self_src and saved.parent_local != cy.NullId) {
                    const l = &c.varStack.items[local_id];
                    l.parent_local = saved.parent_local;
                    l.ex_borrow = saved.ex_borrow;
                    l.borrow_via = saved.borrow_via;
                    l.borrow_alias = saved.borrow_alias;
                    l.borrow_field = saved.borrow_field;
                    l.borrow_inline = saved.borrow_inline;
                    l.borrow_places = saved.borrow_places;
                    l.borrow_deep = saved.borrow_deep;
                    const owner = &c.varStack.items[saved.parent_local];
                    if (saved.ex_borrow) owner.active_ex_borrows += 1 else owner.active_borrows += 1;
                }
                try sema_borrow.addLoans(c, local_id, kept.items);
                try sema_borrow.checkLoopOwners(c, local_id, local_id, kept.items, right);
                // Like the owners, a borrow behind another reference (`Local.borrow_deep`) is still held where the
                // blocks join (`if c: y = p`).
                if (was_deep and local_id < c.block().varStart) c.varStack.items[local_id].borrow_deep = true;
                try cy.sema_alias.checkLoopDeep(c, local_id, was_deep, right);
                // An `int` keeps none of the borrows that the arguments of its call took.
                if (borrow_init.type.info.borrow_only) {
                    try cy.sema_alias.keepLocalBorrow(c, local_id, c.varStack.items[local_id].parent_local, borrow_init.ir);
                }

                _ = try c.ir.pushStmt(.set_local, node, .{
                    .id = local.inner.local.id,
                    .right = right_res.ir,
                });
                try sema_local.popLocals(c, var_start, node);
                if (cy.Trace) {
                    try sema_stmt.check_locals(c, var_start, node);
                }
                return;
            } else if (leftRes.resType == .value_field) {
                const expr = sema.Cstr.initRequire(leftT);
                right_res = try c.semaExprOrOpAssignBinExpr(right, expr, opts.rhsOpAssignBinExpr);
                try sema_borrow.checkFieldBorrowOutlives(c, leftRes, right_res, right);
                if (right_res.type.info.borrow_only) try cy.sema_alias.holdElemIndexes(c, right_res.ir, right);
                try sema_borrow.addFieldBorrowLoan(c, leftRes, right_res);
                if (leftT.isManaged()) {
                    try sema_borrow.checkWriteAccess(c, leftRes, node);
                } else if (staticCaseCheck(leftT)) {
                    try sema_borrow.checkCaseWriteAccess(c, leftRes, null, try cy.sema_alias.inMarkedBuffer(c, leftRes.ir), node);
                }
                right_res = try sema_move.semaOwn(c, right_res, right);
                _ = try c.ir.pushStmt(.set_field, left_n, .{
                    .field = leftRes.ir,
                    .right = right_res.ir,
                });
                try sema_local.popLocals(c, var_start, node);
                if (cy.Trace) {
                    try sema_stmt.check_locals(c, var_start, node);
                }
                return;
            } else {
                const right_cstr = sema.Cstr.initRequire(leftT);
                right_res = try semaAssignRight(c, left_n, right, right_cstr, opts.rhsOpAssignBinExpr);
                right_res = try sema_move.semaOwn(c, right_res, right);
            }

            switch (leftRes.resType) {
                .const_ => {
                    return c.reportErrorFmt("Cannot assign to a constant.", &.{}, node);
                },
                .varSym         => {
                    try semaAssignToGlobal(c, leftRes, left_n, right_res, right, node);
                    try sema_local.popLocals(c, var_start, node);
                    if (cy.Trace) {
                        try sema_stmt.check_locals(c, var_start, node);
                    }
                    return;
                },
                .func => {
                    return c.reportErrorFmt("Cannot assign to a function.", &.{}, node);
                },
                .sym => {
                    if (leftRes.data.sym.type == .func) {
                        return c.reportErrorFmt("Cannot assign to a function.", &.{}, node);
                    }
                },
                .capturedLocal  => {
                    // `checkConstPart` reports the assignment of a name first; this is a fallback for another left side.
                    const info = c.proc().captures.items[leftRes.ir.cast(.captured).idx];
                    return sema_local.reportSharedCaptureAssign(c, c.varStack.items[info.parent_var_idx].name(), info.val_t, left_n);
                },
                else => {
                    log.tracev("leftRes {s} {*}", .{@tagName(leftRes.resType), leftRes.type});
                    return c.reportErrorFmt("Cannot assign to this kind of target: `{}`.", &.{v(left_n.type())}, node);
                }
            }
        },
        else => {},
    }
    return c.reportErrorFmt("Cannot assign to this kind of target: `{}`.", &.{v(left_n.type())}, node);
}

/// An assignment `x = right` to the local `id`, while its right side is checked. The right side can move the local
/// where it always runs (`r = eat(r)`, `xs = xs.appended(v)`). The local is alive again when the statement ends, so the
/// move is allowed from a loop body or any other block too. See `docs/decisions/project_last_use.md`.
pub const AssignRevive = struct {
    id: sema.LocalId,
    /// The block of the statement. A move from a deeper block is a part that is evaluated conditionally, or a lambda.
    block: u32,
    prev: ?*const AssignRevive,
};

/// Whether a move of the whole local `id` at this point is undone by the assignment to it that is being checked.
pub fn movesIntoAssign(c: *cy.Chunk, id: sema.LocalId) bool {
    const rev = c.assign_revive orelse return false;
    return rev.id == id and rev.block == c.semaBlocks.items.len - 1;
}

/// Whether the outer local `id` was moved in the current block, or by a statement of the block that joined its
/// branches. Every path to this point then moved it, so an assignment here gives it a value on every path, and the
/// block ends like one that did not move it.
fn movedInBlock(c: *cy.Chunk, id: sema.LocalId) bool {
    const b = c.block();
    if (b.move_branch != .branch and b.move_branch != .plain) return false;
    return std.mem.indexOfScalar(sema.LocalId, c.branch_moves.items[b.moves_start..], id) != null;
}

/// Makes the moved local `id` alive again, because the assignment gives it a value.
fn reviveLocal(c: *cy.Chunk, id: sema.LocalId) !void {
    // The move is no longer one that the block leaves to its `if` statement or loop.
    var i: usize = c.block().moves_start;
    while (i < c.branch_moves.items.len) {
        if (c.branch_moves.items[i] == id) {
            _ = c.branch_moves.orderedRemove(i);
        } else i += 1;
    }
    if (c.move_undo_depth > 0) {
        try c.move_undo.append(c.alloc, .{ .id = id, .revive = true, .site = c.moved_sites.get(id), .has_site = true, .undef_init = c.varStack.items[id].undef_init });
    }
    c.varStack.items[id].type = .local;
    c.varStack.items[id].undef_init = false;
    _ = c.moved_sites.remove(id);
}

fn reportAssignMovedOuter(c: *cy.Chunk, id: sema.LocalId, node: *ast.Node) anyerror {
    const local = c.varStack.items[id];
    const site = c.moved_sites.get(id).?;
    const ast_ = c.compiler.chunks.items[site.src()].ast;
    var line: u32 = undefined;
    var col: u32 = undefined;
    var line_start: u32 = undefined;
    ast_.computeLinePos(site.pos(), &line, &col, &line_start);
    if (local.undef_init) {
        return c.reportErrorFmt("Cannot assign to `{}` here. It has no value yet (`undef` at {}:{}) and is declared in an outer block, so a path could leave it without one. Assign it in the block that declares it.", &.{v(local.name()), v(line + 1), v(col + 1)}, node);
    }
    return c.reportErrorFmt("Cannot assign to `{}` here. It was moved at {}:{} and is declared in an outer block. Assign to it in the block that declares it, or declare a new variable.", &.{v(local.name()), v(line + 1), v(col + 1)}, node);
}

/// Reports a jump out of the block `block_idx` (`break`, `continue`, a failing `!` in a `try` block) from the right
/// side of an assignment that moved its local, when the local is declared outside that block. The local would be read
/// as alive where the jump goes.
pub fn checkAssignMoveJump(c: *cy.Chunk, block_idx: usize, node: *ast.Node) !void {
    var cur = c.assign_revive;
    while (cur) |rev| : (cur = rev.prev) {
        if (block_idx > rev.block) continue;
        const local = c.varStack.items[rev.id];
        if (local.type != .dead or rev.id >= c.semaBlocks.items[block_idx].varStart) continue;
        return c.reportErrorFmt("Cannot leave the assignment to `{}` here: its right side moved `{}`, which is declared outside the block that ends here. Move it to a new variable in a statement before this one.", &.{v(local.name()), v(local.name())}, node);
    }
}

/// Analyzes the right side of `left_n = right`. Meanwhile the chunk knows the variable that is assigned
/// (`Chunk.assign_target`).
fn semaAssignRight(c: *cy.Chunk, left_n: *ast.Node, right: *ast.Node, cstr: sema.Cstr, op_assign_bin_expr: bool) !sema.ExprResult {
    c.assign_target = left_n;
    c.assign_right = right;
    defer {
        c.assign_target = null;
        c.assign_right = null;
    }
    return c.semaExprOrOpAssignBinExpr(right, cstr, op_assign_bin_expr);
}
