//! The inlining policy of the bytecode: which functions can be inlined (`can_inline`), the limits on nesting and
//! code size, and the cold paths where calls are not worth inlining. `mir_lower.lowerInline` inlines by it, and so
//! does the tree generator (`bc_gen.gen_inline_call`) until it is removed. See `docs/decisions/project_bc_inline.md`.

const cy = @import("cyber.zig");
const ir = cy.ir;
const bt = cy.types.BuiltinTypes;

/// Whether a statement list ends with a call that does not return (`never`), like `panic`. Such a block is an
/// error path that runs at most once, so calls in it are not worth inlining. A loop in the list keeps it hot.
pub fn stmts_end_in_never(head: ?*ir.Stmt) bool {
    var cold = false;
    var stmt_opt = head;
    while (stmt_opt) |stmt| : (stmt_opt = stmt.next) {
        switch (stmt.code) {
            .discard => cold = stmt.cast(.discard).expr.type.id() == bt.Never,
            .pop_locals, .trap, .nop_label, .release => {},
            .loop_block, .forRangeStmt => return false,
            else => cold = false,
        }
    }
    return cold;
}

/// Node limit of a body (`check_inline`).
const inline_max_nodes = 40;
/// Node limit for a function marked `#[inline]`.
const inline_max_nodes_attr = 120;
/// Nested inlines stop at this depth.
pub const inline_max_depth = 3;
/// Limit on IR nodes inlined under one outermost call site, so nesting does not multiply code size.
pub const inline_max_total = 160;
/// A body up to this many nodes is inlined at any site. Bigger bodies only at hot sites (in a loop) or with `#[inline]`.
pub const inline_small_nodes = 16;
/// Parameter limit of an inlined function.
pub const inline_max_params = 8;
/// An inlined body adds its registers to the caller's frame. Inlining stops when the caller's frame reaches this
/// size, which keeps hot frames small. It is a choice, not the register width: `Reg` and the `chk_stk` frame size are u16.
pub const inline_max_reg_end = 160;

pub const InlineCount = struct {
    n: u32,
    limit: u32,
    /// Params assigned or address-taken in the body (`ir.FuncBlock.bc_param_pinned`).
    pinned: u32 = 0,

    pub fn pin_local(self: *InlineCount, id: u8) void {
        if (id < 32) self.pinned |= @as(u32, 1) << @intCast(id);
    }
};

/// `#[inline]` raises the node limit for a hot function that is too big for the default limit.
fn has_inline_attr(func: *cy.Func) bool {
    const decl = func.decl orelse return false;
    if (decl.type() != .funcDecl) return false;
    for (decl.cast(.funcDecl).attrs.slice()) |attr| {
        if (attr.type == .inline_) return true;
    }
    return false;
}

/// Whether `func` is a small function whose IR body only uses allowed statements and expressions.
/// Calls inside the body are generated as calls or nested inlines. Inline sites are expanded in stack traces.
pub fn can_inline(func: *cy.Func) bool {
    if (cy.NoInline) return false;
    switch (func.info.bc_inline) {
        1 => return true,
        2 => return false,
        else => {},
    }
    if (check_inline(func)) |count| {
        func.info.bc_inline = 1;
        const block = func.data.userFunc.loc.cast(.funcBlock);
        block.bc_inline_cost = count.n;
        block.bc_inline_attr = has_inline_attr(func);
        block.bc_param_pinned = count.pinned;
        return true;
    }
    func.info.bc_inline = 2;
    return false;
}

/// Returns the body's IR node count (and pinned params) when `func` can be inlined.
fn check_inline(func: *cy.Func) ?InlineCount {
    if (func.type != .userFunc) return null;
    if (func.info.generator or func.info.extern_) return null;
    // A function that does not return runs at most once per call site, so the call is not worth removing.
    if (func.sig.ret.id() == bt.Never) return null;
    if (func.sig.params_len > inline_max_params) return null;
    const loc = func.data.userFunc.loc;
    if (loc.code != .funcBlock) return null;
    const block = loc.cast(.funcBlock);
    if (block.skip) return null;
    // So is one whose body ends in such a call whatever it returns (`fn mk() -> M: panic(..)`). Its inlined body
    // would leave no block for the caller's code after the call.
    if (stmts_end_in_never(block.bodyHead)) return null;
    var count = InlineCount{
        .n = 0,
        .limit = if (has_inline_attr(func)) inline_max_nodes_attr else inline_max_nodes,
    };
    if (!check_inline_stmts(block.bodyHead, &count)) return null;
    return count;
}

fn check_inline_stmts(head: ?*ir.Stmt, count: *InlineCount) bool {
    var stmt_opt = head;
    while (stmt_opt) |stmt| {
        count.n += 1;
        if (count.n > count.limit) return false;
        switch (stmt.code) {
            .declare_local => {
                const data = stmt.cast(.declare_local);
                if (data.init) |init| {
                    if (!check_inline_expr(init, count)) return false;
                }
            },
            .set_local => {
                const data = stmt.cast(.set_local);
                count.pin_local(data.id);
                if (!check_inline_expr(data.right, count)) return false;
            },
            .set_ret => if (!check_inline_expr(stmt.cast(.set_ret).right, count)) return false,
            .set_global => if (!check_inline_expr(stmt.cast(.set_global).expr, count)) return false,
            .set_field => {
                const data = stmt.cast(.set_field);
                if (!check_inline_expr(data.field, count)) return false;
                if (!check_inline_expr(data.right, count)) return false;
            },
            .set_deref => {
                const data = stmt.cast(.set_deref);
                if (!check_inline_expr(data.ptr, count)) return false;
                if (!check_inline_expr(data.right, count)) return false;
            },
            .discard => if (!check_inline_expr(stmt.cast(.discard).expr, count)) return false,
            .if_block => {
                const data = stmt.cast(.if_block);
                if (!check_inline_expr(data.cond_expr, count)) return false;
                if (!check_inline_stmts(data.body_head, count)) return false;
            },
            .block => if (!check_inline_stmts(stmt.cast(.block).bodyHead, count)) return false,
            // Loops use the caller's absolute block depth, and `break_` · `continue_` add `InlineCtx.block_base`.
            // A backward jump checkpoint inside the body is expanded through the inline site like any other pc.
            .loop_block => if (!check_inline_stmts(stmt.cast(.loop_block).body_head, count)) return false,
            .forRangeStmt => {
                const data = stmt.cast(.forRangeStmt);
                if (!check_inline_expr(data.start, count)) return false;
                if (!check_inline_expr(data.end, count)) return false;
                if (data.step) |step| if (!check_inline_expr(step, count)) return false;
                if (!check_inline_stmts(data.declHead, count)) return false;
                if (!check_inline_stmts(data.bodyHead, count)) return false;
            },
            .break_,
            .continue_,
            .ret,
            .trap,
            .nop_label,
            .pop_locals,
            .release => {},
            else => return false,
        }
        stmt_opt = stmt.next;
    }
    return true;
}

fn check_inline_expr(expr: *ir.Expr, count: *InlineCount) bool {
    count.n += 1;
    if (count.n > count.limit) return false;
    switch (expr.code) {
        .local,
        .const8,
        .const16,
        .const32,
        .const64,
        .truev,
        .falsev,
        .voidv,
        .undef,
        .string,
        .global,
        .init_zero => return true,
        .and_op, .or_op, .xor, .lsl, .asr, .lsr, .add, .sub, .imul, .mul, .div, .idiv, .mod, .imod,
        .fadd, .fsub, .fmod, .fmul, .fdiv => {
            // All of these are `BinOp2`. `cast` would check the exact code in Trace builds.
            const data: *ir.BinOp2 = @ptrCast(@alignCast(expr));
            return check_inline_expr(data.left, count) and check_inline_expr(data.right, count);
        },
        .cmp => {
            const data = expr.cast(.cmp);
            return check_inline_expr(data.left, count) and check_inline_expr(data.right, count);
        },
        .binary_op => {
            const data = expr.cast(.binary_op);
            return check_inline_expr(data.left, count) and check_inline_expr(data.right, count);
        },
        .unary_op => return check_inline_expr(expr.cast(.unary_op).expr, count),
        .neg, .not, .fneg, .fabs, .f2i, .i2f => {
            const data: *ir.UnOp2 = @ptrCast(@alignCast(expr));
            return check_inline_expr(data.expr, count);
        },
        .sext, .zext => {
            const data: *ir.Widen = @ptrCast(@alignCast(expr));
            return check_inline_expr(data.expr, count);
        },
        .is_zero => return check_inline_expr(expr.cast(.is_zero).child, count),
        .field => return check_inline_expr(expr.cast(.field).rec, count),
        .cast => {
            return check_inline_expr(expr.cast(.cast).expr, count);
        },
        .bitcast => return check_inline_expr(expr.cast(.bitcast).expr, count),
        .address_of => {
            const inner = expr.cast(.address_of).expr;
            if (inner.code == .local) count.pin_local(inner.cast(.local).id);
            return check_inline_expr(inner, count);
        },
        .deref => return check_inline_expr(expr.cast(.deref).expr, count),
        .trunc => return check_inline_expr(expr.cast(.trunc).expr, count),
        .retain => return check_inline_expr(expr.cast(.retain).expr, count),
        .init => {
            const data = expr.cast(.init);
            for (data.args[0..data.nargs]) |arg| {
                if (!check_inline_expr(arg, count)) return false;
            }
            return true;
        },
        .call => {
            // A call in an inlined body is generated as a call or a nested inline (`inline_cost_fits` decides).
            const data = expr.cast(.call);
            for (data.args[0..data.numArgs]) |arg| {
                if (!check_inline_expr(arg, count)) return false;
            }
            return true;
        },
        else => return false,
    }
}
