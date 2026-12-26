//! Tree IR → MIR (`mir.zig`): lowers one function block of the tree IR into a body of basic blocks. Step 1 of
//! `docs/specs/2026-12-14-mid-ir-plan.md`.
//!
//! The lowering takes every form of the tree IR that sema lets through. Any other form gives `error.MirUnsupported`: an
//! internal error, reported as a compile error at the node (`reportUnsupported`).
//!
//! A body is a function, a generator, a lambda or the main block. The type of a local, a parameter or the return value
//! is a value (`isValue`), has no size (`isVoid`) or is `never`. A value can own a resource: the tree IR has its
//! cleanup as explicit statements and calls.
//!
//! A call is inlined (`lowerInline`, step 2 of the plan) when `inline_policy.can_inline` accepts the function and
//! `inlineCost` accepts the site: the callee's tree IR body is lowered in place of the call.
//!
//! How the tree IR maps:
//! - A tree IR local id is a slot that `pop_locals` and the end of a block free for reuse, so the ids are mapped to MIR
//!   locals through a stack (`ir_locals`). Each `declare_local` makes a new MIR local.
//! - The end of a scope, `pop_locals`, `break` and `continue` end the storage of the locals they leave
//!   (`storage_dead`). A temporary lives until the end of its statement.
//! - `break` and `continue` name a block by its depth from the function's block (`ir.Break.block_offset`), counting
//!   the function, `if` and `switch` bodies, loops and `block`.
//! - Statements after a `return`, `break`, `continue` or `trap` in the same list cannot run and are not lowered.

const std = @import("std");
const cy = @import("cyber.zig");
const ir = cy.ir;
const ast = cy.ast;
const mir = cy.mir;
const bt = cy.types.BuiltinTypes;
const log = cy.log.scoped(.mir_lower);
const inline_policy = @import("inline_policy.zig");
const bc_emit = @import("bc_emit.zig");

const Chunk = cy.chunk.Chunk;
const LocalId = mir.LocalId;
const BlockId = mir.BlockId;
const Operand = mir.Operand;
const Place = mir.Place;
const Rvalue = mir.Rvalue;

pub const Error = error{
    /// The tree IR has a form that the lowering does not take (`reportUnsupported`).
    MirUnsupported,
} || std.mem.Allocator.Error;

/// Lowers a function block into `body`, which it resets first. A function that the lowering does not cover is an
/// internal error of the compiler, reported as a compile error (`reportUnsupported`).
pub fn lowerFuncBlock(c: *Chunk, stmt: *ir.FuncBlock, body: *mir.Body, lists: *Lists) !void {
    const func = stmt.func;
    const kind: mir.BodyKind = switch (func.type) {
        .userFunc => if (func.info.generator) .generator else .func,
        // A `#[extern]` function with a body: an ordinary body, which C calls through a trampoline.
        .extern_ => .func,
        .userLambda => .lambda,
        else => return c.reportErrorFmt("Internal error: no bytecode for the function `{}`.", &.{cy.fmt.v(func.name())}, stmt.base.node),
    };

    try body.reset(kind, func, stmt.base.node);
    return run(c, body, lists, func.name(), stmt);
}

/// Lowers the main block of a chunk into `body`, like `lowerFuncBlock`.
pub fn lowerMainBlock(c: *Chunk, stmt: *ir.MainBlock, body: *mir.Body, lists: *Lists) !void {
    try body.reset(.main, null, stmt.base.node);
    return run(c, body, lists, "main", stmt);
}

fn run(c: *Chunk, body: *mir.Body, lists: *Lists, name: []const u8, stmt: anytype) !void {
    var l = Lowerer{
        .c = c,
        .body = body,
        .ir_locals = lists.ir_locals,
        .scopes = lists.scopes,
        .temps = lists.temps,
        .pads = lists.pads,
    };
    defer {
        l.ir_locals.items.len = 0;
        l.scopes.items.len = 0;
        l.temps.items.len = 0;
        l.pads.items.len = 0;
        lists.* = .{ .ir_locals = l.ir_locals, .scopes = l.scopes, .temps = l.temps, .pads = l.pads };
    }
    const res = if (@TypeOf(stmt) == *ir.MainBlock) l.lowerMain(stmt) else l.lowerFunc(stmt);
    res catch |err| switch (err) {
        error.MirUnsupported => return reportUnsupported(c, &l, name, stmt.base.node),
        else => |e| return e,
    };
}

/// Reports a tree IR form that the lowering does not take, at the innermost node that failed and with what failed. Sema
/// rejects the programs that would make such a form (the audit of `docs/specs/2026-12-14-mid-ir-plan.md` 8절, "M4b 감사").
/// So reaching this is a bug of the compiler, and an error is better than wrong code.
fn reportUnsupported(c: *Chunk, l: *const Lowerer, name: []const u8, func_node: *ast.Node) anyerror {
    const what = l.fail orelse "?";
    const node = l.fail_node orelse func_node;
    if (l.fail_type) |t| {
        return c.reportErrorFmt("Internal error: the code generator does not cover `{}` of `{}` in `{}`.", &.{
            cy.fmt.v(what), cy.fmt.v(t.name()), cy.fmt.v(name),
        }, node);
    }
    return c.reportErrorFmt("Internal error: the code generator does not cover `{}` in `{}`.", &.{
        cy.fmt.v(what), cy.fmt.v(name),
    }, node);
}

/// The working lists of the lowering, kept from one function to the next (`mir_bc.Cache`). They use the body's
/// `gpa`.
pub const Lists = struct {
    ir_locals: std.ArrayList(LocalId) = .empty,
    scopes: std.ArrayList(Scope) = .empty,
    temps: std.ArrayList(LocalId) = .empty,
    pads: std.ArrayList(Pad) = .empty,

    pub fn deinit(self: *Lists, alloc: std.mem.Allocator) void {
        self.ir_locals.deinit(alloc);
        self.scopes.deinit(alloc);
        self.temps.deinit(alloc);
        self.pads.deinit(alloc);
    }
};

const Scope = struct {
    /// The length of `ir_locals` when the scope started: the locals it declares come after.
    local_start: usize,
    /// Where a `break` to the scope goes. Made at the first `break` (or the end of a body that falls through), so
    /// a loop that no `break` leaves has no exit block.
    brk: ?BlockId = null,
    /// Where a `continue` to the scope goes. `null` for a scope that is not a loop.
    cont: ?BlockId = null,
    /// A range `for`: its continue block is made at the first use.
    lazy_cont: bool = false,
};

const Pad = struct {
    head: *ir.Stmt,
    locals: []const LocalId,
    block: BlockId,
    /// For a pad inside an inlined body, the pad of the inlined call: this pad goes on to it instead of ending the
    /// frame.
    next: ?BlockId,
};

/// A call whose callee body is being lowered in place of the call (`lowerInline`).
const InlineCtx = struct {
    parent: ?*InlineCtx,
    func: *cy.Func,
    /// 1 for a call in the body's own code, 2 for a call in an inlined body, and so on.
    depth: u8,
    /// The number of IR nodes inlined under the outermost inlined call, nested calls included. Kept in the outermost
    /// context only.
    total_cost: u32,
    /// Index in `Body.inline_sites`.
    site: u32,
    /// The temporary that the callee's `set_ret` writes, or `null` for a body that returns no value.
    ret: ?LocalId,
    /// Where the callee's `ret` goes. Made at the first `ret`.
    end: ?BlockId = null,
    /// The length of `ir_locals` before the parameters: a `ret` ends the storage of the locals from there on.
    local_start: usize,
    /// The cancel of the call: what a cancel inside the body goes on to after the body's own pad. `callCancel` lowers
    /// it with the locals of the call, at the first site that needs it. Lowered earlier, a pad that no site needs would
    /// be a block that the entry does not reach.
    call_cancel: ?mir.Cancel = null,
    /// The tree IR node of the call (the key of its pad), and the caller's locals and `ir_base` at the call.
    call_key: usize,
    call_locals: []const LocalId,
    outer_base: usize,
};

const Lowerer = struct {
    c: *Chunk,
    body: *mir.Body,
    /// The block that statements go to, or `null` after a terminator: the statements that follow cannot run.
    cur: ?BlockId = null,
    /// Tree IR local id → MIR local.
    ir_locals: std.ArrayList(LocalId) = .empty,
    scopes: std.ArrayList(Scope) = .empty,
    /// The temporaries of the statements being lowered. Their storage ends with the statement.
    temps: std.ArrayList(LocalId) = .empty,
    /// The cancel pads lowered so far, each with its statements and the locals of its sites.
    pads: std.ArrayList(Pad) = .empty,
    /// Whether the statements of a cancel pad are being lowered: there `ret` ends the frame of a cancelled fiber.
    in_pad: bool = false,
    /// What the lowering did not cover, for the error message (`reportUnsupported`): the tag of the innermost tree IR
    /// node, or a short description.
    fail: ?[]const u8 = null,
    /// The type that made the lowering fail, when a type did.
    fail_type: ?*cy.Type = null,
    /// The innermost node whose lowering failed, where the internal error is reported.
    fail_node: ?*ast.Node = null,
    /// The closure of a lambda body that captures locals: its captured values are `closure.capN`.
    closure: ?LocalId = null,
    /// The call whose callee body is being lowered, or `null` in the body's own code.
    inline_ctx: ?*InlineCtx = null,
    /// The inline site of the statements being lowered (`InlineCtx.site`), or `mir.no_inline`.
    site: u32 = mir.no_inline,
    /// Where the tree IR local ids of the body being lowered start in `ir_locals`. An inlined callee counts its ids
    /// from 0.
    ir_base: usize = 0,
    /// Where the block offsets of `break` and `continue` start in `scopes`. An inlined callee counts them from its own
    /// body.
    scope_base: usize = 0,
    /// The number of loops around the statements being lowered, loops of inlined bodies included (`Proc.loop_depth`).
    loop_depth: u32 = 0,
    /// The number of enclosing statement lists that end with a call that does not return
    /// (`inline_policy.stmts_end_in_never`). Such a list is an error path, and its calls are not inlined.
    cold_depth: u32 = 0,
    /// While a pad of an inlined body is lowered, the pad of the inlined call: the `ret` of the pad goes on to it.
    pad_next: ?BlockId = null,
    /// The left operand of a long chain that `lowerChainLeft` has already lowered: `lowerOperand` of `expr` gives `op`.
    pre_left: ?PreLeft = null,

    const PreLeft = struct { expr: *ir.Expr, op: Operand };

    fn alloc(self: *Lowerer) std.mem.Allocator {
        return self.body.allocator();
    }

    fn lowerFunc(self: *Lowerer, stmt: *ir.FuncBlock) Error!void {
        const func = stmt.func;
        const body = self.body;
        // A generator's return slot first holds the generator itself, which the VM writes at the start (`ret_gen`), and
        // then the `?T` of each `yield` (`set_ret`). The `?T` is never smaller than the pointer to the generator
        // (`emit.pushFuncBlockCommon`).
        const ret_t = if (func.info.generator) try generatorNextType(self.c, func.sig.ret) else func.sig.ret;
        // A `-> never` function ends with a `trap` or a call that does not return.
        if (ret_t.kind() != .never and !isVoid(ret_t) and !isValue(ret_t)) {
            self.fail = "return type";
            self.fail_type = ret_t;
            return error.MirUnsupported;
        }
        _ = try body.addLocal(.{ .type = ret_t, .kind = .ret, .node = stmt.base.node });

        const params = stmt.params[0..func.sig.params_len];
        for (params) |param| {
            // A `never` parameter has no size, and the function is never called: its argument does not return.
            if (!isValue(param.declType) and !isVoid(param.declType) and param.declType.kind() != .never) {
                self.fail = "parameter type";
                self.fail_type = param.declType;
                return error.MirUnsupported;
            }
            const id = try body.addLocal(.{ .type = param.declType, .kind = .param, .name = param.name() });
            try self.ir_locals.append(self.body.gpa, id);
        }
        // The callee slot of the frame holds the closure. Only its captured values are read, so it is typed as the
        // bits of the closure pointer.
        if (func.type == .userLambda and func.data.userLambda.is_closure) {
            self.closure = try body.addLocal(.{ .type = self.c.sema.r64_t, .kind = .closure, .node = stmt.base.node });
        }

        self.cur = try body.addBlock();
        try self.scopes.append(self.body.gpa, .{ .local_start = self.ir_locals.items.len });
        try self.lowerStmts(stmt.bodyHead);
        // Sema ends a body with a `ret` where its end is reached. Where sema found that the end is not reached (a
        // `switch` over every case of an enum, each with a `return`), it adds a `trap` in a build with trace and
        // nothing in a build without. The lowering ends the body with the same `trap`, which keeps the code from
        // running into the next function.
        self.terminate(.unreachable_, stmt.base.node);
    }

    /// Lowers the main block, which has no return value or parameters. Its end, like a `return` in it, ends the program
    /// (`end`). The top level locals that a REPL eval keeps (`persist_main`) are read through their addresses after the
    /// `end`. So their storage ends only at the end of the block, and no other local takes their registers before that.
    fn lowerMain(self: *Lowerer, stmt: *ir.MainBlock) Error!void {
        const body = self.body;
        _ = try body.addLocal(.{ .type = self.c.sema.void_t, .kind = .ret, .node = stmt.base.node });
        self.cur = try body.addBlock();
        try self.scopes.append(self.body.gpa, .{ .local_start = self.ir_locals.items.len });
        try self.lowerStmts(stmt.bodyHead);
        if (self.cur != null) self.terminate(.return_, stmt.base.node);
    }

    // ---------------------------------------------------------------------------------------------- statements

    fn lowerStmts(self: *Lowerer, head: ?*ir.Stmt) Error!void {
        const cold = inline_policy.stmts_end_in_never(head);
        if (cold) self.cold_depth += 1;
        defer if (cold) {
            self.cold_depth -= 1;
        };
        var opt = head;
        while (opt) |stmt| : (opt = stmt.next) {
            if (self.cur == null) return;
            try self.lowerStmt(stmt);
        }
    }

    fn lowerStmt(self: *Lowerer, stmt: *ir.Stmt) Error!void {
        errdefer if (self.fail_node == null) { self.fail_node = stmt.node; };
        errdefer if (self.fail == null) {
            self.fail = @tagName(stmt.code);
        };
        const node = stmt.node;
        const temps_start = self.temps.items.len;
        switch (stmt.code) {
            // `@breakpoint()` stops in a debugger (`trap_debug`).
            .breakpoint => try self.push(.breakpoint, node),
            .declare_local => {
                const data = stmt.cast(.declare_local);
                // A `void` local has no registers. A value given to it is only evaluated (`lowerInto`). A `never`
                // local (`x := panic(..)`) is never written: its value does not return.
                if (!isValue(data.decl_t) and !isVoid(data.decl_t) and data.decl_t.kind() != .never) {
                    self.fail_type = data.decl_t;
                    return error.MirUnsupported;
                }
                if (self.ir_base + data.id != self.ir_locals.items.len) return error.MirUnsupported;
                const id = try self.body.addLocal(.{
                    .type = data.decl_t,
                    .kind = .user,
                    .flags = .{ .seq = data.seq },
                    .elem_mark = if (data.elem_mark == cy.NullU8) mir.no_local else try self.irLocal(data.elem_mark),
                    .name = data.name(),
                    .node = node,
                });
                try self.ir_locals.append(self.body.gpa, id);
                try self.mark(id, true);
                if (data.init) |init| {
                    if (isLargeStructInit(init)) {
                        try self.lowerFieldsInto(Place.of(id), init);
                    } else {
                        try self.lowerInto(Place.of(id), init);
                    }
                }
            },
            .set_local => {
                const data = stmt.cast(.set_local);
                try self.lowerInto(Place.of(try self.irLocal(data.id)), data.right);
            },
            .set_deref => {
                const data = stmt.cast(.set_deref);
                // The pointer first, then the value. A call that does not return writes nothing (`lowerInto`).
                if (!isNever(data.right)) {
                    if (!isValue(data.right.type) and !isVoid(data.right.type)) return error.MirUnsupported;
                    if (data.ptr.type.getRefLikeChild() != data.right.type) return error.MirUnsupported;
                }
                try self.lowerInto(try self.lowerDerefOf(data.ptr), data.right);
            },
            .set_field => {
                // The receiver first, then the value. A call that does not return writes nothing (`lowerInto`).
                const data = stmt.cast(.set_field);
                if (data.field.code != .field) return error.MirUnsupported;
                if (!isNever(data.right) and !isValue(data.right.type) and !isVoid(data.right.type)) return error.MirUnsupported;
                try self.lowerInto(try self.lowerPlace(data.field), data.right);
            },
            .set_global => {
                // The address first, then the value.
                const data = stmt.cast(.set_global);
                // `global foo int = panic('boom')`: the call does not return, nothing is written.
                if (isNever(data.expr)) {
                    try self.lowerNever(data.expr);
                } else if (isVoid(data.expr.type)) {
                    // A global with no size takes no value: the value runs for its effects. Its address reads
                    // nothing either.
                    try self.lowerVoid(data.expr);
                } else {
                    if (!isValue(data.expr.type)) return error.MirUnsupported;
                    try self.lowerInto(try self.globalPlace(data.sym, data.expr.type, node), data.expr);
                }
            },
            .set_ret => {
                const data = stmt.cast(.set_ret);
                // An inlined body returns its value to the call's temporary.
                if (self.inline_ctx) |ctx| {
                    if (ctx.ret) |ret| {
                        try self.lowerInto(Place.of(ret), data.right);
                    } else if (isNever(data.right)) {
                        try self.lowerNever(data.right);
                    } else {
                        try self.lowerVoid(data.right);
                    }
                } else {
                    try self.lowerInto(Place.of(0), data.right);
                }
            },
            .ret => {
                if (self.in_pad) {
                    // The pad of a site in an inlined body goes on to the pad of the inlined call.
                    if (self.pad_next) |b| {
                        self.terminate(.{ .goto = b }, node);
                    } else {
                        self.terminate(.cancel_return, node);
                    }
                } else if (self.inline_ctx) |ctx| {
                    // The end of an inlined body: its locals end, and the caller goes on after the call.
                    try self.killLocalsFrom(ctx.local_start);
                    if (ctx.end == null) ctx.end = try self.body.addBlock();
                    self.terminate(.{ .goto = ctx.end.? }, node);
                } else {
                    self.terminate(.return_, node);
                }
            },
            .ret_gen => {
                // The start of a generator ends here: the frame is copied to the heap and the generator returned.
                // The first `next` goes on with the statements after it.
                const data = stmt.cast(.ret_gen);
                const deinit = try self.lowerSideCode(data.deinit_head);
                const resume_ = try self.body.addBlock();
                self.terminate(.{ .return_gen = .{
                    .gen_t = data.gen_t,
                    .next_t = data.next_t,
                    .resume_ = resume_,
                    .deinit = deinit,
                } }, node);
                self.cur = resume_;
            },
            .yield => {
                // `yield`: the value is in the return slot (`set_ret`).
                const data = stmt.cast(.yield);
                if (data.end) {
                    self.terminate(.{ .yield_end = data.ret_opt_t }, node);
                } else {
                    const deinit = try self.lowerSideCode(data.deinit_head);
                    const resume_ = try self.body.addBlock();
                    self.terminate(.{ .suspend_ = .{
                        .kind = .yield,
                        .resume_ = resume_,
                        .ret_opt_t = data.ret_opt_t,
                        .deinit = deinit,
                    } }, node);
                    self.cur = resume_;
                }
            },
            .await_ => {
                // `await`: a fiber whose future is not done gives control back, and a resume runs the `await` again,
                // which reads the future's register again. So the future's temporary lives until the end of the
                // statement, in the resume block.
                const op = try self.lowerOperand(stmt.cast(.await_).expr);
                const cancel = try self.lowerCancel(@intFromPtr(stmt));
                const resume_ = try self.body.addBlock();
                self.terminate(.{ .suspend_ = .{ .kind = .await_, .value = op, .resume_ = resume_, .cancel = cancel } }, node);
                self.cur = resume_;
            },
            .suspend_ => {
                // Gives control back to the fiber's resumer, which goes on with the next instruction.
                const cancel = try self.lowerCancel(@intFromPtr(stmt));
                const resume_ = try self.body.addBlock();
                self.terminate(.{ .suspend_ = .{ .kind = .suspend_, .resume_ = resume_, .cancel = cancel } }, node);
                self.cur = resume_;
            },
            .discard => {
                try self.lowerDiscard(stmt.cast(.discard).expr);
            },
            .if_block => try self.lowerIf(stmt.cast(.if_block), temps_start, node),
            .loop_block => try self.lowerLoop(stmt.cast(.loop_block), node),
            .switch_stmt => try self.lowerSwitch(stmt.cast(.switch_stmt), node),
            .forRangeStmt => try self.lowerForRange(stmt.cast(.forRangeStmt), node),
            .block => {
                const data = stmt.cast(.block);
                try self.pushScope(.{ .local_start = self.ir_locals.items.len });
                try self.lowerStmts(data.bodyHead);
                if (self.cur != null) {
                    try self.killLocalsFrom(self.topScope().local_start);
                    const after = try self.breakTarget(self.scopes.items.len - 1);
                    self.terminate(.{ .goto = after }, node);
                }
                const scope = self.popScope();
                self.cur = scope.brk;
            },
            .break_ => {
                const offset = self.scope_base + stmt.cast(.break_).block_offset;
                if (offset >= self.scopes.items.len) return error.MirUnsupported;
                try self.killLocalsFrom(self.scopes.items[offset].local_start);
                const target = try self.breakTarget(offset);
                self.terminate(.{ .goto = target }, node);
            },
            .continue_ => {
                const offset = self.scope_base + stmt.cast(.continue_).block_offset;
                if (offset >= self.scopes.items.len) return error.MirUnsupported;
                try self.killLocalsFrom(self.scopes.items[offset].local_start);
                const target = try self.contTarget(offset);
                self.terminate(.{ .goto = target }, node);
            },
            .pop_locals => {
                const end = self.ir_base + stmt.cast(.pop_locals).local_end;
                if (end > self.ir_locals.items.len) return error.MirUnsupported;
                try self.killLocalsFrom(end);
                self.ir_locals.items.len = end;
            },
            .trap => {
                self.terminate(.unreachable_, node);
            },
            .release => {
                // The last release runs the destructor in this frame.
                const data = stmt.cast(.release);
                const local = try self.irLocal(data.reg);
                const t = self.body.locals.items[local].type;
                // `?^T` is released by `release_opt`, which skips none.
                const dyn = t.kind() == .ref_trait and !data.optional;
                const ok = if (data.optional) isZeroUnion(t) and isCounted(t.cast(.option).child_t) else isCounted(t) or dyn;
                if (!ok) return error.MirUnsupported;
                const cancel = try self.lowerCancel(@intFromPtr(stmt));
                const next = try self.body.addBlock();
                self.terminate(.{ .drop = .{
                    .place = if (dyn) try self.dynObject(Place.of(local)) else Place.of(local),
                    .optional = data.optional,
                    .deinit = data.deinit_obj,
                    .next = next,
                    .cancel = cancel,
                } }, node);
                self.cur = next;
            },
            .nop_label => {
                // The labels are for the dumps of a trace build.
                if (!cy.Trace) return;
                // The label of a pad or of an inlined body belongs to the chunk that analyzed it.
                if (self.in_pad or self.inline_ctx != null) return;
                const data = stmt.cast(.nop_label);
                const label = self.c.ir.buf.items[data.label_idx..data.label_idx + data.label_len];
                try self.push(.{ .nop = label }, node);
            },
            else => return error.MirUnsupported,
        }
        try self.endTemps(temps_start);
    }

    fn lowerIf(self: *Lowerer, stmt: *ir.IfBlock, temps_start: usize, node: *ast.Node) Error!void {
        // `if !x` tests `x` for false: one conditional jump, no `lnot`.
        var cond = stmt.cond_expr;
        var then_value: u64 = 1;
        if (cond.code == .unary_op and cond.cast(.unary_op).op == .lnot) {
            cond = cond.cast(.unary_op).expr;
            then_value = 0;
        }
        const discr = if (isNever(cond)) try self.lowerNeverAs(cond, self.c.sema.bool_t) else try self.lowerOperand(cond);
        // An inlined call that does not return left no block: the `if` is not reached.
        if (self.cur == null) return;
        const then_b = try self.body.addBlock();
        const after = try self.body.addBlock();
        const cases = try self.body.dupe(mir.SwitchCase, &.{.{ .value = then_value, .target = then_b }});
        self.terminate(.{ .switch_ = .{ .discr = discr, .cases = cases, .otherwise = after } }, node);

        // The condition is read: its temporaries end in both successors.
        self.cur = then_b;
        try self.killTemps(temps_start);
        try self.pushScope(.{ .local_start = self.ir_locals.items.len });
        try self.lowerStmts(stmt.body_head);
        if (self.cur != null) {
            try self.killLocalsFrom(self.topScope().local_start);
            self.terminate(.{ .goto = after }, node);
        }
        const scope = self.popScope();
        // A `break` names a loop or a `block`, never the body of an `if`. If one named the body of an `if`, its target
        // would have no terminator.
        if (scope.brk != null) return error.MirUnsupported;
        self.cur = after;
    }

    /// Lowers a `switch`: the conditions of the cases are tested in order. A condition runs its statements, then tests
    /// its value: a match goes to the case's body, a miss to the next condition. The matches of a case with
    /// `fallthrough` go to the body of the next case. A body ends at the block after the `switch`.
    ///
    ///   cond:   stmts; t = <expr>; switch t [1 => match] else next_cond
    ///   match:  (end of t) goto body
    ///   body:   ...; goto after
    fn lowerSwitch(self: *Lowerer, stmt: *ir.SwitchStmt, node: *ast.Node) Error!void {
        const cases = stmt.cases[0..stmt.numCases];
        // Made when a body or a miss reaches the end, like the exit of a loop.
        var after: ?BlockId = null;
        // The match blocks of the cases since the last body: a `fallthrough` case sends them to the next body.
        var matches: std.ArrayList(BlockId) = .empty;
        for (cases) |case_e| {
            // The cases after an `else` cannot run.
            if (self.cur == null) break;
            const case_n = case_e.node;
            const case = case_e.cast(.switch_case);
            const is_else = case.numConds == 0;
            if (!is_else) {
                for (case.conds[0..case.numConds]) |cond_e| {
                    const cond = cond_e.cast(.case_cond);
                    const temps_start = self.temps.items.len;
                    try self.lowerStmts(cond.body_head);
                    if (self.cur == null) return error.MirUnsupported;
                    const discr = try self.lowerOperand(cond.expr);
                    const match = try self.body.addBlock();
                    const miss = try self.body.addBlock();
                    try self.switchBool(discr, match, miss, cond_e.node);
                    self.cur = match;
                    try self.killTemps(temps_start);
                    try matches.append(self.alloc(), match);
                    self.cur = miss;
                    try self.endTemps(temps_start);
                }
                if (case.fallthrough) continue;
            }
            const body_b = try self.body.addBlock();
            if (is_else) {
                if (matches.items.len > 0) return error.MirUnsupported;
                self.terminate(.{ .goto = body_b }, case_n);
            }
            for (matches.items) |m| {
                self.body.terminate(m, .{ .goto = body_b }, case_n);
            }
            matches.clearRetainingCapacity();
            const miss_cur = if (is_else) null else self.cur;

            self.cur = body_b;
            try self.pushScope(.{ .local_start = self.ir_locals.items.len });
            try self.lowerStmts(case.body_head);
            if (self.cur != null) {
                try self.killLocalsFrom(self.topScope().local_start);
                if (after == null) after = try self.body.addBlock();
                self.terminate(.{ .goto = after.? }, node);
            }
            const scope = self.popScope();
            if (scope.brk != null) return error.MirUnsupported;
            self.cur = miss_cur;
        }
        // A `fallthrough` from the last case has no body to go to.
        if (matches.items.len > 0) return error.MirUnsupported;
        if (self.cur != null) {
            if (after == null) after = try self.body.addBlock();
            self.terminate(.{ .goto = after.? }, node);
        }
        self.cur = after;
    }

    fn lowerLoop(self: *Lowerer, stmt: *ir.LoopBlock, node: *ast.Node) Error!void {
        const head = try self.body.addBlock();
        self.body.blocks.items[head].loop_head = true;
        self.terminate(.{ .goto = head }, node);
        self.cur = head;
        try self.pushScope(.{ .local_start = self.ir_locals.items.len, .cont = head });
        self.loop_depth += 1;
        try self.lowerStmts(stmt.body_head);
        self.loop_depth -= 1;
        if (self.cur != null) {
            // In the tree IR a loop repeats by a `continue` at the end of its body. A body without one falls out of the
            // loop.
            try self.killLocalsFrom(self.topScope().local_start);
            const exit = try self.breakTarget(self.scopes.items.len - 1);
            self.terminate(.{ .goto = exit }, node);
        }
        const scope = self.popScope();
        self.cur = scope.brk;
    }

    /// Lowers `for a..b |i|` and `for (a..b).step_by(k) |i|`:
    ///
    ///     counter = a; end = b; step = k
    ///   head:
    ///     cond = counter < end           (<=, >, >= by the direction and the end)
    ///     switch cond [1 => body] else exit
    ///   body:
    ///     i = counter; ...; goto cont
    ///   cont:
    ///     counter = wadd counter, 1; goto head
    ///   cont (with a step: the counter stays in the range, so the loop goes back past the comparison):
    ///     rest = wsub end, counter; fits = step ult rest (ule for an inclusive end)
    ///     switch fits [1 => bump] else exit
    ///   bump:
    ///     counter = wadd counter, step; goto body
    fn lowerForRange(self: *Lowerer, stmt: *ir.ForRangeStmt, node: *ast.Node) Error!void {
        const i64_t = self.c.sema.i64_t;
        // A bound that is a call that does not return writes nothing (`lowerInto`): the loop is never reached.
        if (!isI64OrNever(stmt.start, i64_t) or !isI64OrNever(stmt.end, i64_t)) return error.MirUnsupported;
        if (stmt.step) |step| if (!isI64OrNever(step, i64_t)) return error.MirUnsupported;

        const counter = try self.newTemp(i64_t, node);
        const end = try self.newTemp(i64_t, node);
        self.body.locals.items[counter].flags.counter = stmt.increment and !stmt.end_inclusive and stmt.step == null;
        try self.lowerInto(Place.of(counter), stmt.start);
        try self.lowerInto(Place.of(end), stmt.end);
        var step: LocalId = undefined;
        if (stmt.step) |step_expr| {
            step = try self.newTemp(i64_t, node);
            try self.lowerInto(Place.of(step), step_expr);
        }
        // An inlined call that does not return left no block: the loop is not reached.
        if (self.cur == null) return;
        const cond = try self.newTemp(self.c.sema.bool_t, node);

        const head = try self.body.addBlock();
        const body_b = try self.body.addBlock();
        const exit = try self.body.addBlock();
        // With a step the loop goes back to the body, and else to the comparison.
        self.body.blocks.items[if (stmt.step != null) body_b else head].loop_head = true;
        self.terminate(.{ .goto = head }, node);

        self.cur = head;
        const cmp: ir.Condition = if (stmt.increment)
            (if (stmt.end_inclusive) .le else .lt)
        else
            (if (stmt.end_inclusive) .ge else .gt);
        try self.assign(Place.of(cond), .{ .compare = .{ .cond = cmp, .left = copyOf(counter), .right = copyOf(end) } }, node);
        try self.switchBool(.{ .move = Place.of(cond) }, body_b, exit, node);

        self.cur = body_b;
        try self.pushScope(.{ .local_start = self.ir_locals.items.len, .brk = exit, .lazy_cont = true });
        try self.lowerStmts(stmt.declHead);
        if (stmt.has_each_local) {
            const each = try self.irLocal(stmt.eachLocal);
            try self.assign(Place.of(each), .{ .use = copyOf(counter) }, node);
        }
        self.loop_depth += 1;
        try self.lowerStmts(stmt.bodyHead);
        self.loop_depth -= 1;
        if (self.cur != null) {
            try self.killLocalsFrom(self.topScope().local_start);
            const cont = try self.contTarget(self.scopes.items.len - 1);
            self.terminate(.{ .goto = cont }, node);
        }
        const scope = self.popScope();

        if (scope.cont) |cont| {
            self.cur = cont;
            if (stmt.step != null) {
                const rest = try self.newTemp(i64_t, node);
                const left, const right = if (stmt.increment) .{ end, counter } else .{ counter, end };
                try self.assign(Place.of(rest), .{ .binop = .{ .op = .wsub, .left = copyOf(left), .right = copyOf(right) } }, node);
                const fits: ir.Condition = if (stmt.end_inclusive) .ule else .ult;
                try self.assign(Place.of(cond), .{ .compare = .{ .cond = fits, .left = copyOf(step), .right = copyOf(rest) } }, node);
                const bump = try self.body.addBlock();
                try self.switchBool(.{ .move = Place.of(cond) }, bump, exit, node);
                self.cur = bump;
                const op: mir.BinOp = if (stmt.increment) .wadd else .wsub;
                try self.assign(Place.of(counter), .{ .binop = .{ .op = op, .left = copyOf(counter), .right = copyOf(step) } }, node);
                self.terminate(.{ .goto = body_b }, node);
            } else {
                const one: u64 = if (stmt.increment) 1 else @bitCast(@as(i64, -1));
                try self.assign(Place.of(counter), .{ .binop = .{
                    .op = .wadd,
                    .left = copyOf(counter),
                    .right = .{ .constant = .{ .type = i64_t, .bits = one } },
                } }, node);
                self.terminate(.{ .goto = head }, node);
            }
        }
        // The temporaries of the loop end with the statement (`lowerStmt`).
        self.cur = exit;
    }

    /// `switch discr [1 => then] else otherwise`: `then` is the first successor, laid out right after.
    fn switchBool(self: *Lowerer, discr: Operand, then: BlockId, otherwise: BlockId, node: *ast.Node) Error!void {
        const cases = try self.body.dupe(mir.SwitchCase, &.{.{ .value = 1, .target = then }});
        self.terminate(.{ .switch_ = .{ .discr = discr, .cases = cases, .otherwise = otherwise } }, node);
    }

    // ---------------------------------------------------------------------------------------------- expressions

    /// Evaluates `expr` into `place`.
    fn lowerInto(self: *Lowerer, place: Place, expr: *ir.Expr) Error!void {
        const place_t = self.body.placeType(place).?;
        // A call that does not return (`x = r !else panic(..)`): no value reaches the place. The place can be `void`
        // too (`r !else panic(..)` of a `!void`). Any other expression given to a `void` place runs for its effects.
        if (isNever(expr)) return self.lowerNever(expr);
        if (isVoid(place_t) and place_t == expr.type) return self.lowerVoid(expr);
        if (place_t != expr.type) {
            // The tree IR can give a value to a place of another type with the same bits: `n := @copy(&opt)` of a
            // `?^T` into a `^T`.
            if (!isValue(expr.type) or place_t.reg_size() != expr.type.reg_size()) return error.MirUnsupported;
            const op = try self.lowerOperand(expr);
            return self.assign(place, .{ .cast = .{ .op = .bitcast, .operand = op, .to = place_t } }, expr.node);
        }
        if (expr.code == .retain) {
            // The value, then +1 on its count.
            const child = expr.cast(.retain).expr;
            if (!isCounted(child.type)) return error.MirUnsupported;
            try self.lowerInto(place, child);
            return self.push(.{ .retain = place }, expr.node);
        }
        if (isCall(expr)) {
            // A call writes its result to a local: `p.* = f()` goes through a temporary.
            if (place.proj.len == 0) return self.lowerAnyCall(expr, place);
            const temp = try self.newTemp(expr.type, expr.node);
            try self.lowerAnyCall(expr, Place.of(temp));
            try self.assign(place, .{ .use = .{ .move = Place.of(temp) } }, expr.node);
            return self.endTemp(temp);
        }
        const rv = try self.lowerRvalue(expr);
        try self.assign(place, rv, expr.node);
    }

    /// Evaluates the fields of a large struct literal into the fields of `place`, in order. Each value is made in its
    /// field, so no temporary holds it: a place that must be read before a later field runs code is copied straight
    /// into its field, and a nested large literal is made in place too.
    ///
    /// Only for a local that is being declared or a new temporary. Nothing reads or destructs such a place before the
    /// literal ends, so a field written before a cancel or an error is not seen. When a later field has a call that a
    /// cancel can end (not in the main block), sema keeps the finished fields that own a resource in locals, which the
    /// cancel pad of the call destructs (`sema_call.semaCancelHoist`).
    fn lowerFieldsInto(self: *Lowerer, place: Place, expr: *ir.Expr) Error!void {
        const data = expr.cast(.init);
        const fields = expr.type.cast(.struct_t).fields();
        // A write of the whole place that makes no code. It tells the liveness that the old value is dead before this
        // point, also along a loop's edge back. A write of a field alone does not end the old value.
        if (place.proj.len == 0) try self.assign(place, .{ .undef = expr.type }, expr.node);
        for (fields, data.args[0..data.nargs]) |field, arg| {
            const proj = try self.alloc().alloc(mir.Proj, place.proj.len + 1);
            @memcpy(proj[0..place.proj.len], place.proj);
            proj[place.proj.len] = .{ .field = .{ .offset = @intCast(field.offset), .type = field.type } };
            const fp: Place = .{ .local = place.local, .proj = proj };
            if (isLargeStructInit(arg)) {
                try self.lowerFieldsInto(fp, arg);
            } else {
                try self.lowerInto(fp, arg);
            }
        }
    }

    /// Lowers a call that does not return (`isNever`) where a value of `t` goes. The code after it is never
    /// reached: it gets a stand-in value of the type, a zero.
    fn lowerNeverAs(self: *Lowerer, expr: *ir.Expr, t: *cy.Type) Error!Operand {
        try self.lowerNever(expr);
        if (isScalar(t) or isZeroUnion(t)) return .{ .constant = .{ .type = t, .bits = 0 } };
        if (!isValue(t)) return error.MirUnsupported;
        const temp = try self.newTemp(t, expr.node);
        try self.assign(Place.of(temp), .{ .aggregate = .{ .kind = .init_zero, .type = t } }, expr.node);
        return .{ .move = Place.of(temp) };
    }

    /// Lowers an expression of type `never`. It is a call that does not return (`panic(..)`), or a read of a value that
    /// cannot exist (a `never` parameter or field, `p.*` of a `Ptr[never]`). `never` has no size, so such a read is
    /// lowered like the read of any value with no size (`lowerVoid`): its pointer still runs with its checks (`c.!a` of
    /// another case panics). The code after the expression does not run, but it stays in the block like the code after
    /// any call, so the blocks it makes are reached from the entry.
    fn lowerNever(self: *Lowerer, expr: *ir.Expr) Error!void {
        switch (expr.code) {
            .call, .call_ptr, .call_union, .call_trait, .gen_next, .gen_end, .fiber_resume => try self.lowerAnyCall(expr, null),
            .local, .captured, .global => {},
            .field, .case, .deref => try self.lowerVoid(expr),
            else => try self.lowerDiscard(expr),
        }
    }

    /// Evaluates `exprs` in order, for their effects, up to and including the first call that does not return
    /// (`isNever`). The code that would use their values is never reached.
    fn lowerUntilNever(self: *Lowerer, exprs: []const *ir.Expr) Error!void {
        for (exprs) |e| {
            if (isNever(e)) return self.lowerNever(e);
            try self.lowerDiscard(e);
        }
        unreachable;
    }

    /// Evaluates `expr` for its effects.
    fn lowerDiscard(self: *Lowerer, expr: *ir.Expr) Error!void {
        errdefer if (self.fail_node == null) { self.fail_node = expr.node; };
        errdefer if (self.fail == null) {
            self.fail = @tagName(expr.code);
            self.fail_type = expr.type;
        };
        switch (expr.code) {
            .call, .call_ptr, .call_union, .call_trait, .gen_next, .gen_end, .fiber_resume => return self.lowerAnyCall(expr, null),
            .voidv => return,
            .field, .case => if (expr.type.size() == 0 and !isVoid(expr.type)) {
                // Nothing is read: only the record's root runs. An example is a `!void` that is unwrapped and dropped.
                var rec = expr;
                while (!rec.type.isRefLike()) {
                    rec = switch (rec.code) {
                        .field => rec.cast(.field).rec,
                        .case => rec.cast(.case).child,
                        .deref => rec.cast(.deref).expr,
                        else => break,
                    };
                }
                if (rec == expr) return error.MirUnsupported;
                return self.lowerDiscard(rec);
            } else {
                _ = try self.lowerOperand(expr);
            },
            else => _ = try self.lowerOperand(expr),
        }
    }

    /// Evaluates a `void` expression. No value is kept: a read of a `void` local or through a `Ptr[void]` reads
    /// nothing, and so does a field or a `p.*` of a type with no size.
    fn lowerVoid(self: *Lowerer, expr: *ir.Expr) Error!void {
        errdefer if (self.fail_node == null) { self.fail_node = expr.node; };
        errdefer if (self.fail == null) {
            self.fail = @tagName(expr.code);
            self.fail_type = expr.type;
        };
        switch (expr.code) {
            // A global with no size: its address reads nothing (`set_global`).
            .voidv, .local, .undef, .global, .init_zero => {},
            .call, .call_ptr, .call_union, .call_trait, .gen_next, .gen_end, .fiber_resume => try self.lowerAnyCall(expr, null),
            // A struct or vector with no size: the fields or elements in order, each with no size either.
            .init => {
                if (!isVoid(expr.type) or expr.type.kind() == .void) return error.MirUnsupported;
                const data = expr.cast(.init);
                for (data.args[0..data.nargs]) |arg| {
                    if (arg.type.size() != 0) return error.MirUnsupported;
                    try self.lowerVoid(arg);
                }
            },
            // The case of a C union with no size.
            .init_case => try self.lowerVoid(expr.cast(.init_case).child),
            // The pointer is evaluated, nothing is read.
            .deref => try self.lowerDiscard(expr.cast(.deref).expr),
            .field, .case => {
                var rec = expr;
                while (!rec.type.isRefLike()) {
                    rec = switch (rec.code) {
                        .field => rec.cast(.field).rec,
                        .case => rec.cast(.case).child,
                        .deref => rec.cast(.deref).expr,
                        else => break,
                    };
                }
                if (rec == expr) return error.MirUnsupported;
                try self.lowerDiscard(rec);
            },
            else => return error.MirUnsupported,
        }
    }

    /// An operand that reads the value of `expr`. A value that is not a local or a constant is computed into a
    /// temporary first.
    fn lowerOperand(self: *Lowerer, expr: *ir.Expr) Error!Operand {
        if (self.pre_left) |pre| {
            if (pre.expr == expr) {
                self.pre_left = null;
                return pre.op;
            }
        }
        // A `void` argument: the expression runs, and the operand is a constant with no bits that takes no
        // register (`mir_bc.genCall`).
        if (isVoid(expr.type)) {
            try self.lowerVoid(expr);
            return .{ .constant = .{ .type = expr.type, .bits = 0 } };
        }
        switch (expr.code) {
            .local => {
                const data = expr.cast(.local);
                const place = Place.of(try self.irLocal(data.id));
                return if (data.moved) .{ .move = place } else .{ .copy = place };
            },
            .const8 => return self.constant(expr.type, expr.cast(.const8).val),
            .const16 => return self.constant(expr.type, expr.cast(.const16).val),
            .const32 => return self.constant(expr.type, expr.cast(.const32).val),
            .const64 => return self.constant(expr.type, expr.cast(.const64).val),
            .truev => return self.constant(expr.type, 1),
            .falsev => return self.constant(expr.type, 0),
            // A field of a place is read where it is used, like a local. Where later code can change the operand and
            // that matters, the caller reads it first (`lowerArgs`, `lowerLeft`).
            .field, .case, .captured => {
                if (!isValue(expr.type)) return error.MirUnsupported;
                const temps_start = self.temps.items.len;
                const place = try self.lowerPlace(expr);
                // A scalar field of a value that was computed into a temporary (`mk(0).x`): the field is copied out and
                // the temporary ends now. If the temporary lived to the end of the statement, a large value would take
                // its registers once per read (`mk(0).x + mk(1).x + ...` overflowed the frame).
                if (self.cur != null and expr.code == .field and isScalar(expr.type) and place.proj.len > 0 and
                    self.temps.items.len == temps_start + 1 and place.local == self.temps.items[temps_start])
                {
                    const temp_t = self.body.locals.items[place.local].type;
                    if (!temp_t.isManaged() and bc_emit.type_reg_size(temp_t) > 1) {
                        const field = try self.newTemp(expr.type, expr.node);
                        try self.assign(Place.of(field), .{ .use = .{ .copy = place } }, expr.node);
                        try self.endTemp(place.local);
                        return .{ .move = Place.of(field) };
                    }
                }
                return .{ .copy = place };
            },
            else => {
                if (!isValue(expr.type)) return error.MirUnsupported;
                const temp = try self.newTemp(expr.type, expr.node);
                if (isLargeStructInit(expr)) {
                    try self.lowerFieldsInto(Place.of(temp), expr);
                } else {
                    try self.lowerInto(Place.of(temp), expr);
                }
                return .{ .move = Place.of(temp) };
            },
        }
    }

    fn constant(self: *Lowerer, t: *cy.Type, bits: u64) Error!Operand {
        _ = self;
        // `none` of a `?^T` is a zero (`sema_expr.semaNone`). A function pointer field that a C struct literal leaves out
        // is a zero too: a function pointer is one word with no count.
        if (!isScalar(t) and !isZeroUnion(t) and !(t.kind() == .func_ptr and isWord(t))) return error.MirUnsupported;
        return .{ .constant = .{ .type = t, .bits = bits } };
    }

    fn lowerRvalue(self: *Lowerer, expr: *ir.Expr) Error!Rvalue {
        errdefer if (self.fail_node == null) { self.fail_node = expr.node; };
        errdefer if (self.fail == null) {
            self.fail = if (isValue(expr.type)) @tagName(expr.code) else expr.type.name();
            if (expr.code == .deref) self.fail_type = expr.cast(.deref).expr.type;
        };
        if (!isValue(expr.type)) return error.MirUnsupported;
        // A struct is read from a place or made by `init`. The operators below make scalars only.
        switch (expr.code) {
            .local, .const8, .const16, .const32, .const64, .truev, .falsev, .field, .case, .captured => {
                return .{ .use = try self.lowerOperand(expr) };
            },
            // Read through its address.
            .global => return .{ .use = .{ .copy = try self.lowerPlace(expr) } },
            .deref => {
                // `(&x).*` of a value local is `x`.
                const inner = expr.cast(.deref).expr;
                if (inner.code == .address_of) {
                    const x = inner.cast(.address_of).expr;
                    if (x.code == .local and !x.type.isRefLike() and x.type == expr.type) {
                        return .{ .use = try self.lowerOperand(x) };
                    }
                }
                return .{ .use = .{ .copy = try self.lowerPlace(expr) } };
            },
            .init => {
                const data = expr.cast(.init);
                const args = data.args[0..data.nargs];
                // `P{x: 1, y: panic()}`: the fields before the call run, and nothing is made.
                for (args) |arg| {
                    if (!isNever(arg)) continue;
                    try self.lowerUntilNever(args);
                    return .{ .aggregate = .{ .kind = .init_zero, .type = expr.type } };
                }
                switch (expr.type.kind()) {
                    .option, .result, .choice => return self.lowerInitCase(expr.type, args),
                    // A C union: one case at offset 0, no tag.
                    .c_union => {
                        if (args.len != 1 or args[0].code != .init_case) return error.MirUnsupported;
                        const case = args[0].cast(.init_case);
                        // A case with no size (`U.e([0]int{})`): its value only runs, and the union is zeroed.
                        if (isVoid(case.child.type) or isNever(case.child)) {
                            if (isNever(case.child)) try self.lowerNever(case.child) else try self.lowerVoid(case.child);
                            return .{ .aggregate = .{ .kind = .init_zero, .type = expr.type } };
                        }
                        if (!isValue(case.child.type)) return error.MirUnsupported;
                        const ops = try self.lowerArgs(&.{case.child});
                        return .{ .aggregate = .{ .kind = .init_case, .type = expr.type, .case = case.case, .operands = ops } };
                    },
                    .vector => {
                        const vec = expr.type.cast(.vector);
                        // The offsets of `store` are 16 bits.
                        if (args.len > vec.n or expr.type.size() > std.math.maxInt(u16)) return error.MirUnsupported;
                        for (args) |arg| {
                            if (arg.type != vec.elem_t) return error.MirUnsupported;
                        }
                        const ops = try self.lowerArgs(args);
                        return .{ .aggregate = .{ .kind = .init, .type = expr.type, .operands = ops } };
                    },
                    // `[..N]T`: the length, then the elements (`sema_init.semaInitPartialVector`). The rest is zeroed.
                    .partial_vector => {
                        const vec = expr.type.cast(.partial_vector);
                        if (args.len == 0 or args.len - 1 > vec.n or expr.type.size() > std.math.maxInt(u16)) return error.MirUnsupported;
                        if (args[0].type.id() != bt.I64) return error.MirUnsupported;
                        for (args[1..]) |arg| {
                            if (arg.type != vec.elem_t) return error.MirUnsupported;
                        }
                        const ops = try self.lowerArgs(args);
                        return .{ .aggregate = .{ .kind = .init, .type = expr.type, .operands = ops } };
                    },
                    .struct_t => {},
                    else => return error.MirUnsupported,
                }
                const fields = expr.type.cast(.struct_t).fields();
                if (fields.len != args.len) return error.MirUnsupported;
                for (fields, args) |field, arg| {
                    if (field.type != arg.type) return error.MirUnsupported;
                }
                const ops = try self.lowerArgs(args);
                return .{ .aggregate = .{ .kind = .init, .type = expr.type, .operands = ops } };
            },
            .init_zero => {
                if (expr.cast(.init_zero).size != expr.type.size()) return error.MirUnsupported;
                return .{ .aggregate = .{ .kind = .init_zero, .type = expr.type } };
            },
            .string => {
                // A `str` literal, or the address of a zero-terminated one.
                if (expr.type.id() != bt.Str and !expr.type.isPointer()) return error.MirUnsupported;
                return .{ .string = .{ .str = expr.cast(.string).raw(), .type = expr.type } };
            },
            .unwrap_nz => {
                // The payload of a `?^T`, with a panic for none.
                const opt = expr.cast(.unwrap_nz).option;
                if (!isZeroUnion(opt.type) or !isWord(expr.type)) return error.MirUnsupported;
                return .{ .cast = .{ .op = .unwrap_nz, .operand = try self.lowerOperand(opt), .to = expr.type } };
            },
            .unwrap_addr => {
                // The address of the payload of a choice behind a pointer, with a panic for another case.
                const data = expr.cast(.unwrap_addr);
                // The choice is behind a pointer: a borrow, or a `^T` (`res.root.?.!root`), which is only read.
                if (!isScalar(data.choice.type) and !data.choice.type.isRefPointer()) return error.MirUnsupported;
                return .{ .unwrap_addr = .{ .operand = try self.lowerOperand(data.choice), .tag = data.tag, .type = expr.type } };
            },
            // A value with no content: no code.
            .undef => return .{ .undef = expr.type },
            .func_ptr => {
                // `bc_emit.gen_funcptr2`
                const func = expr.cast(.func_ptr).func;
                switch (func.type) {
                    .userFunc, .hostFunc, .userLambda, .extern_ => {},
                    else => return error.MirUnsupported,
                }
                return .{ .func_ptr = .{ .func = func, .type = expr.type } };
            },
            .lambda => {
                // A lambda: a function pointer, or a closure of the captured locals.
                const data = expr.cast(.lambda);
                if (data.numCaptures == 0) {
                    if (expr.type.kind() != .func_ptr) return error.MirUnsupported;
                    return .{ .func_ptr = .{ .func = data.func, .type = expr.type } };
                }
                const n = data.numCaptures;
                const ops = try self.alloc().alloc(Operand, n);
                // The new `^T` copies first, then the closure reads the other locals as they are then.
                for (0..n) |i| {
                    if (data.copies[i]) |copy| {
                        if (!isCounted(copy.type)) return error.MirUnsupported;
                        const temp = try self.newTemp(copy.type, copy.node);
                        try self.lowerInto(Place.of(temp), copy);
                        ops[i] = .{ .move = Place.of(temp) };
                    }
                }
                for (0..n) |i| {
                    if (data.copies[i] != null) continue;
                    const local = try self.irLocal(data.captures[i]);
                    // One register: a `^T` or a borrow (`sema_local.captureParentLocal`).
                    if (!isWord(self.body.locals.items[local].type)) return error.MirUnsupported;
                    ops[i] = .{ .copy = Place.of(local) };
                }
                return .{ .closure = .{ .func = data.func, .captures = ops, .type = expr.type, .pinned = data.pinned_closure } };
            },
            .trait => {
                // A trait object: the vtable of the implementation, then the receiver.
                const data = expr.cast(.trait);
                if (!isWord(data.ref.type) or !isValue(data.ref.type)) return error.MirUnsupported;
                return .{ .trait_obj = .{
                    .operand = try self.lowerOperand(data.ref),
                    .impl_t = data.impl_t,
                    .generic_t = data.generic_t,
                    .type = expr.type,
                } };
            },
            .func => {
                // A function pointer boxed as a function union.
                const child = expr.cast(.func).expr;
                if (child.type.kind() != .func_ptr) return error.MirUnsupported;
                return .{ .func_union = .{ .operand = try self.lowerOperand(child), .type = expr.type } };
            },
            .bitcast => {
                // The same bits as another type.
                const child = expr.cast(.bitcast).expr;
                if (!isValue(child.type)) return error.MirUnsupported;
                // Scalars are in one register each. A struct is moved by its registers.
                const scalars = isScalar(child.type) and isScalar(expr.type);
                if (!scalars and child.type.size() != expr.type.size()) return error.MirUnsupported;
                if (child.type == expr.type) return .{ .use = try self.lowerOperand(child) };
                return .{ .cast = .{ .op = .bitcast, .operand = try self.lowerOperand(child), .to = expr.type } };
            },
            .lift => {
                // A new heap box with the value moved in.
                const child = expr.cast(.lift).child;
                // `^panic()`, `^P{x: 1, y: panic()}`: no box is made.
                if (isNever(child)) return .{ .use = try self.lowerNeverAs(child, expr.type) };
                if (child.code == .init) {
                    const args = child.cast(.init).args[0..child.cast(.init).nargs];
                    for (args) |arg| {
                        if (!isNever(arg)) continue;
                        try self.lowerUntilNever(args);
                        return .{ .use = .{ .constant = .{ .type = expr.type, .bits = 0 } } };
                    }
                }
                if (expr.type.getRefLikeChild() != child.type) return error.MirUnsupported;
                if (isVoid(child.type)) {
                    // A value with no size (`^Add{}`, `^e`, `^[0]int{}`, `^f()` of a `void` call): its fields only
                    // run, and the box has nothing to write.
                    try self.lowerVoid(child);
                    return .{ .aggregate = .{ .kind = .init, .type = child.type, .box = expr.type } };
                }
                if (!isValue(child.type)) return error.MirUnsupported;
                if (child.code == .init) {
                    // The fields go straight into the box: a large struct needs no registers of its own.
                    var rv = try self.lowerRvalue(child);
                    rv.aggregate.box = expr.type;
                    return rv;
                }
                return .{ .lift = .{ .operand = try self.lowerOperand(child), .type = expr.type } };
            },
            else => {},
        }
        if (!isScalar(expr.type)) return error.MirUnsupported;
        switch (expr.code) {
            .add => {
                // `a + i * k` with a small constant `k` is the address of an element: no overflow check on the
                // `+`.
                const data: *ir.BinOp2 = @ptrCast(@alignCast(expr));
                const r = data.right;
                if (r.code == .mul or (r.code == .imul and bc_emit.ovfBits(expr.type) == null)) {
                    const mul: *ir.BinOp2 = @ptrCast(@alignCast(r));
                    if (mul.right.code == .const64) {
                        const k = mul.right.cast(.const64).val;
                        if (k > 0 and k <= std.math.maxInt(u16) and !data.left.type.isRefLike() and !mul.left.type.isRefLike()) {
                            // `add_mul_i16` adds the registers' bits: a reinterpretation of the base or the index
                            // (`as[Ptr[T]] self.ptr`) needs no temporary.
                            const base = try self.lowerOperand(stripBitcast(data.left));
                            const index = try self.lowerOperand(stripBitcast(mul.left));
                            return .{ .offset = .{ .base = base, .index = index, .scale = @intCast(k), .type = expr.type } };
                        }
                    }
                }
                return self.binop(.add, expr);
            },
            .sub => return self.binop(.sub, expr),
            .mul => return self.binop(.mul, expr),
            .imul => return self.binop(.imul, expr),
            .div => return self.binop(.div, expr),
            .idiv => return self.binop(.idiv, expr),
            .mod => return self.binop(.mod, expr),
            .imod => return self.binop(.imod, expr),
            .and_op => return self.binop(.and_, expr),
            .or_op => return self.binop(.or_, expr),
            .xor => return self.binop(.xor, expr),
            .lsl => return self.binop(.lsl, expr),
            .lsr => return self.binop(.lsr, expr),
            .asr => return self.binop(.asr, expr),
            .fadd => return self.binop(.fadd, expr),
            .fsub => return self.binop(.fsub, expr),
            .fmul => return self.binop(.fmul, expr),
            .fdiv => return self.binop(.fdiv, expr),
            .fmod => return self.binop(.fmod, expr),
            .binary_op => {
                const data = expr.cast(.binary_op);
                errdefer if (self.fail_node == null) { self.fail_node = expr.node; };
                errdefer if (self.fail == null) {
                    self.fail = @tagName(data.op);
                    self.fail_type = data.leftT;
                };
                if (data.left.type != data.leftT or data.right.type != data.rightT) return error.MirUnsupported;
                switch (data.op) {
                    .pow => {
                        // There is no float `**` opcode.
                        if (data.leftT != self.c.sema.i64_t) return error.MirUnsupported;
                        return self.binop2(.pow, data.left, data.right);
                    },
                    .bitwiseXor => {
                        if (data.leftT != self.c.sema.i64_t) return error.MirUnsupported;
                        return self.binop2(.xor, data.left, data.right);
                    },
                    .equal_equal, .bang_equal => {
                        // `void` values are always equal: both sides run, nothing is compared (`emit.pushCmp`).
                        if (data.leftT.kind() == .void) {
                            try self.lowerVoid(data.left);
                            try self.lowerVoid(data.right);
                            return .{ .use = .{ .constant = .{ .type = expr.type, .bits = @intFromBool(data.op == .equal_equal) } } };
                        }
                        // `panic() == x`: the left does not return, the right is not reached.
                        if (isNever(data.left)) {
                            try self.lowerNever(data.left);
                            return .{ .use = .{ .constant = .{ .type = expr.type, .bits = 0 } } };
                        }
                        if (!isEqComparable(data.leftT)) return error.MirUnsupported;
                        const cond: ir.Condition = if (data.op == .equal_equal) .eq else .ne;
                        const left = try self.lowerLeft(data.left, data.right);
                        // `a == panic()`: the call does not return, nothing is compared (`lowerNeverAs`).
                        const right = if (isNever(data.right))
                            try self.lowerNeverAs(data.right, data.leftT)
                        else
                            try self.lowerOperand(data.right);
                        return .{ .compare = .{ .cond = cond, .left = left, .right = right } };
                    },
                    else => {
                        self.fail = @tagName(data.op);
                        self.fail_type = data.leftT;
                        return error.MirUnsupported;
                    },
                }
            },
            .cmp => {
                const data = expr.cast(.cmp);
                if (data.left.type.isRefLike()) return error.MirUnsupported;
                switch (data.cond) {
                    .eq, .ne => return error.MirUnsupported,
                    else => {},
                }
                const left = try self.lowerLeft(data.left, data.right);
                // `a < panic()`: the call does not return, nothing is compared (`lowerNeverAs`).
                if (isNever(data.right)) {
                    const right = try self.lowerNeverAs(data.right, data.left.type);
                    return .{ .compare = .{ .cond = data.cond, .left = left, .right = right } };
                }
                var right = try self.lowerOperand(data.right);
                if (data.left.type != data.right.type) {
                    // A range case compares a narrow control with an `int` constant. Both registers are
                    // extended by the width of the left: the constant is given that type.
                    if (right != .constant or intBits(data.left.type) == 0 or intBits(data.right.type) == 0) return error.MirUnsupported;
                    right.constant.type = data.left.type;
                }
                return .{ .compare = .{ .cond = data.cond, .left = left, .right = right } };
            },
            .neg => return self.unop(.neg, expr.cast(.neg).expr),
            .not => return self.unop(.not, expr.cast(.not).expr),
            .fneg => return self.unop(.fneg, expr.cast(.fneg).expr),
            .fabs => return self.unop(.fabs, expr.cast(.fabs).expr),
            .is_zero => return self.unop(.is_zero, expr.cast(.is_zero).child),
            .unary_op => {
                const data = expr.cast(.unary_op);
                if (data.expr.type != data.childT) return error.MirUnsupported;
                switch (data.op) {
                    .lnot => return self.unop(.lnot, data.expr),
                    .minus => {
                        if (data.childT == self.c.sema.i64_t) return self.unop(.neg, data.expr);
                        if (data.childT == self.c.sema.f64_t) return self.unop(.fneg, data.expr);
                        return error.MirUnsupported;
                    },
                    .bitwiseNot => {
                        if (data.childT == self.c.sema.i64_t) return self.unop(.not, data.expr);
                        return error.MirUnsupported;
                    },
                    else => return error.MirUnsupported,
                }
            },
            .address_of => {
                // `&(as[T] x)` is the address of `x`.
                var inner = expr.cast(.address_of).expr;
                while (inner.code == .bitcast) inner = inner.cast(.bitcast).expr;
                switch (inner.code) {
                    // `&G`.
                    .global => return .{ .global_addr = .{ .sym = inner.cast(.global).sym, .type = expr.type } },
                    // `&x` of a local: its registers.
                    .local => {
                        const local = try self.irLocal(inner.cast(.local).id);
                        if (self.body.locals.items[local].type != inner.type) return error.MirUnsupported;
                        self.body.local_addrs = true;
                        return .{ .borrow = .{ .kind = borrowKind(expr.type), .place = Place.of(local), .type = expr.type } };
                    },
                    // `&p.*` is `p`, as the type of the borrow (`&&T`, `Ptr[T]` to `&T`).
                    .deref => {
                        const ptr = inner.cast(.deref).expr;
                        const op = try self.lowerOperand(ptr);
                        if (ptr.type == expr.type) return .{ .use = op };
                        return .{ .cast = .{ .op = .bitcast, .operand = op, .to = expr.type } };
                    },
                    // `&n.next.?` of a `?^T`: the payload is the option itself, after the check that it is not
                    // `none` (N-13).
                    .unwrap_nz => {
                        const opt = inner.cast(.unwrap_nz).option;
                        if (!isZeroUnion(opt.type) or !isWord(inner.type)) return error.MirUnsupported;
                        const place = try self.lowerPlace(opt);
                        const check = try self.newTemp(inner.type, expr.node);
                        try self.assign(Place.of(check), .{ .cast = .{ .op = .unwrap_nz, .operand = .{ .copy = place }, .to = inner.type } }, expr.node);
                        if (place.proj.len == 0) self.body.local_addrs = true;
                        return .{ .borrow = .{ .kind = borrowKind(expr.type), .place = place, .type = expr.type } };
                    },
                    // `&x.f`, `&p.f`: the address of a field.
                    .field, .case => {
                        const place = try self.lowerPlace(inner);
                        if (place.proj.len == 0) return error.MirUnsupported;
                        return .{ .borrow = .{ .kind = borrowKind(expr.type), .place = place, .type = expr.type } };
                    },
                    else => {
                        self.fail = @tagName(inner.code);
                        return error.MirUnsupported;
                    },
                }
            },
            .f2i => return self.cast(.f2i, expr.cast(.f2i).expr, expr.type),
            .i2f => return self.cast(.i2f, expr.cast(.i2f).expr, expr.type),
            .sext, .zext => {
                const data: *ir.Widen = if (expr.code == .sext) expr.cast(.sext) else expr.cast(.zext);
                if (widenBits(data.expr.type) != data.src_bits) return error.MirUnsupported;
                return self.cast(if (expr.code == .sext) .sext else .zext, data.expr, expr.type);
            },
            .trunc => return self.cast(.trunc, expr.cast(.trunc).expr, expr.type),
            .cast => {
                const data = expr.cast(.cast);
                if (data.isRtCast) return error.MirUnsupported;
                return self.cast(.bitcast, data.expr, expr.type);
            },
            else => return error.MirUnsupported,
        }
    }

    /// Lowers the left operand of a binary operator. A value behind a pointer (or a global, behind its address) is read
    /// into a temporary before the right operand runs code. Sema orders such reads around a call only when the call
    /// takes the pointer (`_seq`), but in `p.x + chg()` or `H.x + bump()` the call can change the value through an
    /// alias or the global. A local and a field of a local are read where they are used, in their registers.
    fn lowerLeft(self: *Lowerer, left_e: *ir.Expr, right_e: *ir.Expr) Error!Operand {
        const op = try self.lowerChainLeft(left_e);
        if (isPlainOperand(right_e)) return op;
        const place = switch (op) {
            .copy, .move => |p| p,
            .constant => return op,
        };
        if (!throughPointer(place)) return op;
        const temp = try self.newTemp(left_e.type, left_e.node);
        try self.assign(Place.of(temp), .{ .use = op }, left_e.node);
        return .{ .move = Place.of(temp) };
    }

    /// `lowerOperand` of a left operand, without deep recursion for a long chain. `a + b + c ...` nests to the left one
    /// level for each operator, and `lowerOperand` recurses once for each level. The chain can be as long as the parser
    /// allows, because sema analyzes a chain of arithmetic operators in a loop (`sema_expr.semaArithLeft`).
    ///
    /// A chain longer than `chain_loop_min` is lowered from the innermost operator out instead. Each level goes into
    /// its temporary as `lowerOperand` would do it, and the level below is handed over in `pre_left`. A shorter chain
    /// keeps the recursion and its order of temporaries.
    fn lowerChainLeft(self: *Lowerer, left_e: *ir.Expr) Error!Operand {
        if (self.pre_left) |pre| {
            if (pre.expr == left_e) return self.lowerOperand(left_e);
        }
        var depth: u32 = 0;
        var e = left_e;
        while (isChainLevel(e) and depth <= chain_loop_min) : (depth += 1) {
            e = chainLeft(e);
        }
        if (depth <= chain_loop_min) return self.lowerOperand(left_e);

        var levels: std.ArrayList(*ir.Expr) = .empty;
        defer levels.deinit(self.c.alloc);
        e = left_e;
        while (isChainLevel(e)) {
            try levels.append(self.c.alloc, e);
            e = chainLeft(e);
        }
        var op = try self.lowerOperand(e);
        var i = levels.items.len;
        while (i > 0) {
            i -= 1;
            const level = levels.items[i];
            self.pre_left = .{ .expr = chainLeft(level), .op = op };
            op = try self.lowerOperand(level);
            // Every level reads its left operand with `lowerOperand`, so nothing is lowered twice.
            std.debug.assert(self.pre_left == null);
        }
        return op;
    }

    fn binop(self: *Lowerer, op: mir.BinOp, expr: *ir.Expr) Error!Rvalue {
        const data: *ir.BinOp2 = @ptrCast(@alignCast(expr));
        return self.binop2(op, data.left, data.right);
    }

    fn binop2(self: *Lowerer, op: mir.BinOp, left_e: *ir.Expr, right_e: *ir.Expr) Error!Rvalue {
        // Pointer arithmetic has a result type unlike its operands.
        if (left_e.type.isRefLike() or right_e.type.isRefLike()) return error.MirUnsupported;
        const left = try self.lowerLeft(left_e, right_e);
        const right = try self.lowerOperand(right_e);
        return .{ .binop = .{ .op = op, .left = left, .right = right } };
    }

    fn unop(self: *Lowerer, op: mir.UnOp, child: *ir.Expr) Error!Rvalue {
        if (child.type.isRefLike()) return error.MirUnsupported;
        return .{ .unop = .{ .op = op, .operand = try self.lowerOperand(child) } };
    }

    fn cast(self: *Lowerer, op: mir.CastOp, child: *ir.Expr, to: *cy.Type) Error!Rvalue {
        // A pointer becomes an integer by its bits, as a `bitcast` does: on wasm32 a 4-byte one is extended
        // (`as[int] p`, a `zext` from 32 bits).
        const from_ptr = op == .zext and child.type.isRefLike() and !to.isRefLike();
        if (op != .bitcast and !from_ptr and (child.type.isRefLike() or to.isRefLike())) return error.MirUnsupported;
        return .{ .cast = .{ .op = op, .operand = try self.lowerOperand(child), .to = to } };
    }

    /// Lowers a direct call. The statements that follow go to the block after it.
    fn lowerCall(self: *Lowerer, call: *ir.Call, dest: ?Place) Error!void {
        errdefer if (self.fail_node == null) { self.fail_node = call.base.node; };
        errdefer if (self.fail == null) {
            self.fail = "call";
        };
        const func = call.func;
        if (func.info.gen_intrinsic > 0 and !hostIntrinsicArgs(call)) return self.lowerIntrinsic(call, dest);
        switch (func.type) {
            // `bc_emit.pushCall`: an extern function is a host call through a relocation.
            .userFunc, .hostFunc, .extern_, .vm_extern_variant => {},
            else => {
                self.fail = "call of a function";
                return error.MirUnsupported;
            },
        }
        if (func.type == .userFunc and inline_policy.can_inline(func)) {
            if (self.inlineCost(func)) |cost| return self.lowerInline(call, cost, dest);
        }

        const ret_t = func.sig.ret;
        const ret_ok = if (dest != null)
            isValue(ret_t) and call.base.type == ret_t
        else ret_t.kind() == .never or isVoid(ret_t) or isValue(ret_t);
        if (!ret_ok) {
            self.fail = "call result";
            self.fail_type = ret_t;
            return error.MirUnsupported;
        }

        const ops = try self.lowerArgs(call.args[0..call.numArgs]);
        const cancel = try self.lowerCancel(@intFromPtr(call));
        const next = try self.body.addBlock();
        self.terminate(.{ .call = .{
            .dest = dest,
            .callee = .{ .func = func },
            .args = ops,
            .next = next,
            .cancel = cancel,
        } }, call.base.node);
        self.cur = next;
        try self.endMovedTemps(ops);
    }

    fn lowerAnyCall(self: *Lowerer, expr: *ir.Expr, dest: ?Place) Error!void {
        return switch (expr.code) {
            .call => self.lowerCall(expr.cast(.call), dest),
            .call_ptr => {
                const data = expr.cast(.call_ptr);
                // An extern function pointer goes through a dispatch function.
                const kind: std.meta.Tag(mir.Callee) = if (data.callee.type.cast(.func_ptr).sig.extern_) .extern_ptr else .ptr;
                return switch (kind) {
                    inline .ptr, .extern_ptr => |k| self.lowerCallValue(expr, k, data.callee, data.args[0..data.nargs], dest),
                    else => unreachable,
                };
            },
            .call_union => {
                const data = expr.cast(.call_union);
                return self.lowerCallValue(expr, .func_union, data.callee, data.args[0..data.nargs], dest);
            },
            .call_trait => {
                // A method of a trait object: the trait object, then the arguments without the receiver, which the
                // trait object carries.
                const data = expr.cast(.call_trait);
                if (data.nargs == 0) return error.MirUnsupported;
                return self.lowerCallValue(expr, .trait, data.trait, data.args[1..data.nargs], dest);
            },
            // The generator's frame runs on this frame's stack.
            .gen_next => self.lowerCallValue(expr, .gen_next, expr.cast(.gen_next).gen, &.{}, dest),
            .gen_end => self.lowerCallValue(expr, .gen_end, expr.cast(.gen_end).gen, &.{}, dest),
            // The fiber runs on its own stack.
            .fiber_resume => self.lowerCallValue(expr, .fiber_resume, expr.cast(.fiber_resume).expr, &.{}, dest),
            else => unreachable,
        };
    }

    /// The cost of lowering the body of `func` in place of a call of it here, or `null` when the call stays a call. The
    /// caller has checked the function with `inline_policy.can_inline`. This function applies the rules for the site
    /// (`docs/decisions/project_bc_inline.md`):
    /// - A small body is inlined anywhere.
    /// - A larger body is inlined at a hot site (in a loop, in a function that a loop calls, a self call) or with
    ///   `#[inline]`.
    /// - Nothing is inlined on an error path or in a cancel pad, past the nesting and size limits, or where a cancel
    ///   would mix a destruction routine with other code.
    fn inlineCost(self: *Lowerer, func: *cy.Func) ?u32 {
        if (self.in_pad or self.cold_depth > 0) return null;
        // An inlined body adds its registers to the frame, so inlining stops at a frame size
        // (`inline_policy.inline_max_reg_end`). The size counts the locals and temporaries alive here, and the
        // parameters of `func`, which become locals (a call would take its large arguments in its own frame instead).
        var params: usize = 0;
        for (func.data.userFunc.loc.cast(.funcBlock).params[0..func.sig.params_len]) |param| {
            params += bc_emit.type_reg_size(param.declType);
        }
        if (self.regEstimate() + params >= inline_policy.inline_max_reg_end) return null;
        if (!self.inlineKeepsCancel(func)) return null;
        const proc_func = self.body.func;
        const self_call = proc_func == func;
        const block = func.data.userFunc.loc.cast(.funcBlock);
        const cost = block.bc_inline_cost;
        const hot = self.loop_depth > 0 or (if (proc_func) |f| f.info.bc_hot else false);
        if (cost > inline_policy.inline_small_nodes and !hot and !block.bc_inline_attr and !self_call) return null;
        const ctx = self.inline_ctx orelse return cost;
        if (ctx.depth >= inline_policy.inline_max_depth) return null;
        var root = ctx;
        var cur: ?*InlineCtx = ctx;
        while (cur) |cx| {
            // A function that is being inlined stays a call in its own body: recursion unrolls once.
            if (cx.func == func) return null;
            root = cx;
            cur = cx.parent;
        }
        if (root.total_cost + cost > inline_policy.inline_max_total) return null;
        return cost;
    }

    /// The registers of the return value, the parameters, and the locals and temporaries that are alive here.
    fn regEstimate(self: *Lowerer) usize {
        const locals = self.body.locals.items;
        const first = self.body.firstFree();
        var n: usize = 0;
        for (locals[0..first]) |l| n += bc_emit.type_reg_size(l.type);
        for (self.ir_locals.items) |x| {
            if (x >= first) n += bc_emit.type_reg_size(locals[x].type);
        }
        for (self.temps.items) |x| n += bc_emit.type_reg_size(locals[x].type);
        return n;
    }

    /// Whether the function of the frame and all the inlined bodies around this point are destruction routines.
    fn keepChain(self: *Lowerer) bool {
        const compiler = self.c.compiler;
        const proc_func = self.body.func orelse return false;
        if (!cy.sema_call.isCancelKeepFunc(compiler, proc_func)) return false;
        var cur = self.inline_ctx;
        while (cur) |cx| : (cur = cx.parent) {
            if (!cy.sema_call.isCancelKeepFunc(compiler, cx.func)) return false;
        }
        return true;
    }

    /// Whether `func` can be inlined here without breaking a cancel. A cancel site in an inlined body needs all the
    /// parts of the frame to be destruction routines, or none.
    fn inlineKeepsCancel(self: *Lowerer, func: *cy.Func) bool {
        const callee_keep = cy.sema_call.isCancelKeepFunc(self.c.compiler, func);
        if (self.keepChain()) {
            if (callee_keep) return true;
            const decl = func.decl orelse return true;
            return self.c.compiler.chunks.items[decl.src()].is_builtin;
        }
        if (!callee_keep) return true;
        const subject = cy.sema_call.cancelKeepSubject(self.c, func) orelse return false;
        return !cy.sema_call.destructMayRunScript(self.c, subject, 0);
    }

    /// Lowers the body of the called function in place of the call. The arguments are evaluated like a call's and given
    /// to new locals for the parameters. In the body, `set_ret` writes a temporary, which is moved to `dest` after the
    /// body, and `ret` goes on after the call. The statements of the body carry the new inline site. A cancel inside
    /// the body runs the body's pad and then the call's.
    fn lowerInline(self: *Lowerer, call: *ir.Call, cost: u32, dest: ?Place) Error!void {
        const func = call.func;
        const block = func.data.userFunc.loc.cast(.funcBlock);
        const node = call.base.node;
        const ret_t = func.sig.ret;
        const ret_ok = if (dest) |d| isValue(ret_t) and self.body.placeType(d).? == ret_t else isVoid(ret_t) or isValue(ret_t);
        if (!ret_ok) {
            self.fail = "inline call result";
            self.fail_type = ret_t;
            return error.MirUnsupported;
        }
        const params = block.params[0..func.sig.params_len];
        if (call.numArgs != params.len) return error.MirUnsupported;
        for (params) |param| {
            if (!isValue(param.declType) and !isVoid(param.declType) and param.declType.kind() != .never) {
                self.fail = "inline parameter type";
                self.fail_type = param.declType;
                return error.MirUnsupported;
            }
        }

        // Each argument is evaluated into its parameter, with no temporary and no copy. So an argument is read before
        // the next one runs (`lowerArgs`). The parameters become the callee's IR locals only after all the arguments,
        // because the arguments are the caller's code.
        const param_ids = try self.alloc().alloc(LocalId, params.len);
        for (params, call.args[0..call.numArgs], param_ids) |param, arg, *id| {
            // The argument of a `never` parameter does not return (`lowerInto`).
            if (!isValue(arg.type) and !isVoid(arg.type) and !isNever(arg)) {
                self.fail = "argument type";
                self.fail_type = arg.type;
                return error.MirUnsupported;
            }
            id.* = try self.body.addLocal(.{ .type = param.declType, .kind = .user, .name = param.name(), .node = node });
            try self.mark(id.*, true);
            // A call passes the bits: an argument can have another type of the same size (a `Ptr` for a `&T`),
            // which `lowerInto` casts.
            if (!isVoid(param.declType) and !isVoid(arg.type) and arg.type.reg_size() != param.declType.reg_size()) {
                return error.MirUnsupported;
            }
            try self.lowerInto(Place.of(id.*), arg);
        }
        const call_locals = try self.body.dupe(LocalId, self.ir_locals.items);
        const ret: ?LocalId = if (isVoid(ret_t)) null else try self.newTemp(ret_t, node);

        const local_start = self.ir_locals.items.len;
        try self.ir_locals.appendSlice(self.body.gpa, param_ids);

        const site: u32 = @intCast(self.body.inline_sites.items.len);
        try self.body.inline_sites.append(self.body.gpa, .{ .func = func, .node = node, .parent = self.site });
        const parent = self.inline_ctx;
        var ctx = InlineCtx{
            .parent = parent,
            .func = func,
            .depth = if (parent) |p| p.depth + 1 else 1,
            .total_cost = cost,
            .site = site,
            .ret = ret,
            .local_start = local_start,
            .call_key = @intFromPtr(call),
            .call_locals = call_locals,
            .outer_base = self.ir_base,
        };
        if (parent) |p| {
            var root = p;
            while (root.parent) |pp| root = pp;
            root.total_cost += cost;
        }

        const saved_site = self.site;
        const saved_base = self.ir_base;
        const saved_scope_base = self.scope_base;
        const saved_scopes = self.scopes.items.len;
        self.inline_ctx = &ctx;
        self.site = site;
        self.ir_base = local_start;
        self.scope_base = saved_scopes;
        defer {
            self.inline_ctx = parent;
            self.site = saved_site;
            self.ir_base = saved_base;
            self.scope_base = saved_scope_base;
        }
        // The function's block: block offset 0 of the body.
        try self.pushScope(.{ .local_start = self.ir_locals.items.len });
        try self.lowerStmts(block.bodyHead);
        // Where sema found that the end is not reached, a build without trace has no `ret` there (`lowerFunc`).
        self.terminate(.unreachable_, block.base.node);
        self.scopes.items.len = saved_scopes;
        self.ir_locals.items.len = local_start;
        self.cur = ctx.end;
        // The move to the destination is the caller's code (the `defer` restores the rest).
        self.inline_ctx = parent;
        self.site = saved_site;
        if (dest) |d| {
            if (ret) |r| try self.assign(d, .{ .use = .{ .move = Place.of(r) } }, node);
        }
    }

    /// Lowers a call of a function value: a function pointer, a function union or a method of a trait object. The
    /// callee is evaluated before the arguments.
    fn lowerCallValue(self: *Lowerer, expr: *ir.Expr, comptime kind: std.meta.Tag(mir.Callee), callee: *ir.Expr,
        args: []const *ir.Expr, dest: ?Place) Error!void {
        errdefer if (self.fail_node == null) { self.fail_node = expr.node; };
        errdefer if (self.fail == null) {
            self.fail = @tagName(expr.code);
        };
        const ret_t = expr.type;
        const ret_ok = if (dest != null)
            isValue(ret_t) and self.body.placeType(dest.?).? == ret_t
        else ret_t.kind() == .never or isVoid(ret_t) or isValue(ret_t);
        if (!ret_ok) {
            self.fail = "call result";
            self.fail_type = ret_t;
            return error.MirUnsupported;
        }
        const all = try self.alloc().alloc(*ir.Expr, args.len + 1);
        all[0] = callee;
        @memcpy(all[1..], args);
        const ops = try self.lowerArgs(all);
        // A resumed fiber is cancelled on its own stack: this frame is not under it and has no site there.
        const cancel: mir.Cancel = if (kind == .fiber_resume) .none else try self.lowerCancel(@intFromPtr(expr));
        const next = try self.body.addBlock();
        const target: mir.Callee = if (kind == .trait) .{ .trait = .{
            .recv = ops[0],
            .vtable_idx = expr.cast(.call_trait).vtable_idx,
            .ret = ret_t,
        } } else @unionInit(mir.Callee, @tagName(kind), ops[0]);
        self.terminate(.{ .call = .{
            .dest = dest,
            .callee = target,
            .args = ops[1..],
            .next = next,
            .cancel = cancel,
        } }, expr.node);
        self.cur = next;
        try self.endMovedTemps(ops);
    }

    /// Lowers the `init` of a choice, an option or a result: the tag, then the payload of the case (`init_case`) when
    /// the case has one. `none` has `voidv` for the payload.
    fn lowerInitCase(self: *Lowerer, t: *cy.Type, args: []const *ir.Expr) Error!Rvalue {
        if (args.len != 2) return error.MirUnsupported;
        var case: u32 = 0;
        var payload = args[1];
        if (payload.code == .init_case) {
            case = payload.cast(.init_case).case;
            payload = payload.cast(.init_case).child;
        }
        if (!isScalar(args[0].type) or args[0].type.size() != 8) return error.MirUnsupported;
        // A `void` payload (`none`, or `?void` of a call) is only evaluated. The tag is a constant, so there is no
        // other code to order it with.
        const n: usize = if (isVoid(payload.type)) 1 else 2;
        if (n == 1 and payload.code != .voidv) {
            switch (args[0].code) {
                .const8, .const16, .const32, .const64, .truev, .falsev => {},
                else => return error.MirUnsupported,
            }
            try self.lowerVoid(payload);
        }
        const parts = [_]*ir.Expr{ args[0], payload };
        const ops = try self.lowerArgs(parts[0..n]);
        return .{ .aggregate = .{ .kind = .init_case, .type = t, .case = case, .operands = ops } };
    }

    /// Whether `call` of a `str` intrinsic is left to its `#[bind]` host function: an operand that is not a scalar,
    /// such as `r.len()` of a `r ^str`, is passed as it is to the host.
    fn hostIntrinsicArgs(call: *const ir.Call) bool {
        const kind: bc_emit.Intrinsic = @enumFromInt(call.func.info.gen_intrinsic);
        switch (kind) {
            .str_len, .str_byte, .str_order => {},
            else => return false,
        }
        for (call.args[0..call.numArgs]) |arg| {
            if (!isScalar(arg.type)) return true;
        }
        return false;
    }

    /// Lowers a call of a function of `core` that is one instruction. It runs no script code, so it is a statement and
    /// not a terminator.
    fn lowerIntrinsic(self: *Lowerer, call: *ir.Call, dest: ?Place) Error!void {
        const kind: mir.Intrinsic = switch (@as(bc_emit.Intrinsic, @fromBackingInt(@intCast(call.func.info.gen_intrinsic)))) {
            .null => return error.MirUnsupported,
            .dtor_str => .dtor_str,
            .cmp_str => .cmp_str,
            .copy_str => .copy_str,
            .retain => .retain,
            .release_only => .release_only,
            .free_object => .free_object,
            .borrow_end => .borrow_end,
            .borrow_check => .borrow_check,
            .borrow_mark => .borrow_mark,
            .borrow_mark_dyn => .borrow_mark_dyn,
            .str_len => .str_len,
            .str_byte => .str_byte,
            .str_order => .str_order,
        };
        const ret_t = call.func.sig.ret;
        if (dest != null and (!isValue(ret_t) or call.base.type != ret_t)) return error.MirUnsupported;
        const args = call.args[0..call.numArgs];
        if (kind == .borrow_mark or kind == .borrow_mark_dyn) return self.lowerMark(call, kind, dest);
        if (kind == .borrow_check) {
            if (dest != null or args[2].code != .string) return error.MirUnsupported;
            const ops = try self.lowerArgs(args[0..2]);
            try self.push(.{ .intrinsic = .{ .dest = null, .kind = kind, .args = ops, .text = args[2].cast(.string).raw() } }, call.base.node);
            return;
        }
        for (args) |arg| {
            if (!isScalar(arg.type)) return error.MirUnsupported;
        }
        // `copy_str`, `cmp_str`, `str_len` and `str_order` for their effects only are nothing. `str_byte` can panic, so it
        // stays.
        if (dest == null and (kind == .copy_str or kind == .cmp_str or kind == .str_len or kind == .str_order)) {
            for (args) |arg| try self.lowerDiscard(arg);
            return;
        }
        const ops = try self.lowerArgs(args);
        try self.push(.{ .intrinsic = .{ .dest = dest, .kind = kind, .args = ops } }, call.base.node);
    }

    /// The second word of the `^Dyn[T]` at `dyn`: the address of the object.
    fn dynObject(self: *Lowerer, dyn: Place) Error!Place {
        const proj = try self.alloc().alloc(mir.Proj, dyn.proj.len + 1);
        @memcpy(proj[0..dyn.proj.len], dyn.proj);
        proj[dyn.proj.len] = .{ .field = .{ .offset = 8, .type = self.c.sema.i64_t } };
        return .{ .local = dyn.local, .proj = proj };
    }

    /// Lowers a mark of a borrow (`sema_alias.mark3`, `markDyn`). The flags and the text are literals.
    fn lowerMark(self: *Lowerer, call: *ir.Call, kind: mir.Intrinsic, dest: ?Place) Error!void {
        const args = call.args[0..call.numArgs];
        const place = dest orelse return error.MirUnsupported;
        const what = args[if (kind == .borrow_mark) 4 else 1];
        if (what.code != .string) return error.MirUnsupported;
        var ops: []Operand = undefined;
        if (kind == .borrow_mark_dyn) {
            ops = try self.alloc().alloc(Operand, 1);
            ops[0] = .{ .copy = try self.dynObject(try self.lowerPlace(args[0])) };
        } else {
            const addr = try self.lowerArgs(args[0..2]);
            var flags: [4]bool = undefined;
            for ([_]usize{ 2, 3, 5, 6 }, 0..) |i, k| {
                const op = try self.lowerOperand(args[i]);
                if (op != .constant) return error.MirUnsupported;
                flags[k] = op.constant.bits != 0;
            }
            const bits: u16 = @bitCast(mir.MarkFlags{ .ex = flags[0], .local = flags[1], .entry = flags[2], .unchecked = flags[3] });
            ops = try self.alloc().alloc(Operand, 3);
            @memcpy(ops[0..2], addr);
            ops[2] = .{ .constant = .{ .type = self.c.sema.i64_t, .bits = bits } };
        }
        try self.push(.{ .intrinsic = .{ .dest = place, .kind = kind, .args = ops, .text = what.cast(.string).raw() } }, call.base.node);
    }

    /// Where a frame goes when its fiber is cancelled at the site whose tree IR node is at `key`
    /// (`sema_call.semaCancelPad`). A pad is lowered once for each set of locals that are alive at its sites, so sites
    /// with the same locals share it.
    fn lowerCancel(self: *Lowerer, key: usize) Error!mir.Cancel {
        // A call inside a pad lets the frame finish its cleanup.
        if (self.in_pad) return .keep;
        // The main block is not in a fiber that can be cancelled.
        if (self.body.kind == .main) return .none;
        const pad = findCancelPad(self.c, self.inline_ctx != null, key) orelse return .none;
        // In an inlined body, the frames of the site and of the inlined calls are one frame. Each of these parts must
        // have a cancel entry, and they must all keep running or all have a pad. The cancel of the innermost inlined
        // call already takes in the calls around it.
        var next: ?BlockId = null;
        if (self.inline_ctx) |ctx| {
            // Look at the kind first: a pad of the call is lowered only when the site goes on to it.
            switch (self.callCancelKind(ctx)) {
                .none => return .none,
                .keep => return if (pad == .keep) .keep else .none,
                .pad => {
                    if (pad == .keep) return .none;
                    next = (try self.callCancel(ctx)).pad;
                },
            }
        }
        const head = switch (pad) {
            .keep => return .keep,
            .pad => |head| head,
        };
        for (self.pads.items) |p| {
            if (p.head == head and p.next == next and std.mem.eql(LocalId, p.locals, self.ir_locals.items)) return .{ .pad = p.block };
        }
        const block = try self.body.addBlock();
        try self.pads.append(self.body.gpa, .{
            .head = head,
            .locals = try self.body.dupe(LocalId, self.ir_locals.items),
            .block = block,
            .next = next,
        });

        // The pad's statements run with the locals of the site, and its `ret` ends the frame (`cancel_return`).
        const saved_cur = self.cur;
        // The pad can declare locals over the site's slots: the mapping is restored, not only its length.
        const saved_locals = try self.body.dupe(LocalId, self.ir_locals.items);
        const saved_scopes = self.scopes.items.len;
        const saved_in_pad = self.in_pad;
        const saved_next = self.pad_next;
        self.cur = block;
        self.in_pad = true;
        self.pad_next = next;
        try self.lowerStmts(head);
        if (self.cur != null) {
            self.fail = "cancel pad falls through";
            return error.MirUnsupported;
        }
        self.pad_next = saved_next;
        self.cur = saved_cur;
        self.ir_locals.clearRetainingCapacity();
        try self.ir_locals.appendSlice(self.body.gpa, saved_locals);
        self.scopes.items.len = saved_scopes;
        self.in_pad = saved_in_pad;
        return .{ .pad = block };
    }

    /// The pad of the site whose tree IR node is at `key`, or `null`. The body itself is analyzed in chunk `c`, but an
    /// inlined body (a template's instance) can be analyzed in another chunk, so the other chunks are searched too.
    fn findCancelPad(c: *Chunk, inlined: bool, key: usize) ?cy.sema_call.CancelPad {
        if (c.cancel_pads.get(key)) |pad| return pad;
        if (!inlined) return null;
        for (c.compiler.chunks.items) |chunk| {
            if (chunk == c) continue;
            if (chunk.cancel_pads.get(key)) |pad| return pad;
        }
        return null;
    }

    /// The kind of `callCancel` without lowering a pad.
    fn callCancelKind(self: *Lowerer, ctx: *InlineCtx) std.meta.Tag(mir.Cancel) {
        const pad: std.meta.Tag(mir.Cancel) = switch (findCancelPad(self.c, ctx.parent != null, ctx.call_key) orelse return .none) {
            .keep => .keep,
            .pad => .pad,
        };
        const outer = if (ctx.parent) |p| self.callCancelKind(p) else return pad;
        return switch (outer) {
            .none => .none,
            .keep => if (pad == .keep) .keep else .none,
            .pad => if (pad == .keep) .none else .pad,
        };
    }

    /// The cancel of the inlined call of `ctx`, lowered with the caller's locals at the call (`InlineCtx.call_cancel`).
    fn callCancel(self: *Lowerer, ctx: *InlineCtx) Error!mir.Cancel {
        if (ctx.call_cancel) |cancel| return cancel;
        const saved_locals = try self.body.dupe(LocalId, self.ir_locals.items);
        const saved_ctx = self.inline_ctx;
        const saved_site = self.site;
        const saved_base = self.ir_base;
        self.ir_locals.clearRetainingCapacity();
        try self.ir_locals.appendSlice(self.body.gpa, ctx.call_locals);
        self.inline_ctx = ctx.parent;
        self.site = if (ctx.parent) |p| p.site else mir.no_inline;
        self.ir_base = ctx.outer_base;
        const cancel = try self.lowerCancel(ctx.call_key);
        self.ir_locals.clearRetainingCapacity();
        try self.ir_locals.appendSlice(self.body.gpa, saved_locals);
        self.inline_ctx = saved_ctx;
        self.site = saved_site;
        self.ir_base = saved_base;
        ctx.call_cancel = cancel;
        return cancel;
    }

    /// The code that a generator's frame runs when the generator is destroyed while it is suspended at a `ret_gen` or a
    /// `yield`: it destructs the locals that are alive there and ends with the last `yield` (`yield_end`). `null` when
    /// there is nothing to destruct. The code is a normal successor of the site and is laid out right after it
    /// (`mir.layout`).
    fn lowerSideCode(self: *Lowerer, head: ?*ir.Stmt) Error!?BlockId {
        const first = head orelse return null;
        const block = try self.body.addBlock();
        const saved_cur = self.cur;
        // The code can declare locals over the site's slots: the mapping is restored, not only its length.
        const saved_locals = try self.body.dupe(LocalId, self.ir_locals.items);
        const saved_scopes = self.scopes.items.len;
        const saved_temps = self.temps.items.len;
        self.cur = block;
        try self.lowerStmts(first);
        if (self.cur != null) {
            self.fail = "deinit code falls through";
            return error.MirUnsupported;
        }
        self.cur = saved_cur;
        self.ir_locals.clearRetainingCapacity();
        try self.ir_locals.appendSlice(self.body.gpa, saved_locals);
        self.scopes.items.len = saved_scopes;
        self.temps.items.len = saved_temps;
        return block;
    }

    /// Lowers the operands of a call or an `init`, in order. A place is read before the operands after it run
    /// (`docs/decisions/project_eval_order.md`): `two(x, set(&&x, 7))` passes the old `x`. So a place before an operand
    /// that can run code is copied to a temporary.
    fn lowerArgs(self: *Lowerer, args: []const *ir.Expr) Error![]const Operand {
        const ops = try self.alloc().alloc(Operand, args.len);
        var last_complex: usize = 0;
        for (args, 0..) |arg, i| {
            if (!isPlainOperand(arg)) last_complex = i;
        }
        for (args, 0..) |arg, i| {
            // The argument of a `never` parameter: a call that does not return. The call is not reached, and the
            // operand takes no slot.
            if (isNever(arg)) {
                try self.lowerNever(arg);
                ops[i] = .{ .constant = .{ .type = arg.type, .bits = 0 } };
                continue;
            }
            if (!isValue(arg.type) and !isVoid(arg.type)) {
                self.fail = "argument type";
                self.fail_type = arg.type;
                return error.MirUnsupported;
            }
            const op = try self.lowerOperand(arg);
            if (i < last_complex and readsPlace(self.body, op)) {
                // The copy takes no frame space of its own. It is moved into the call, which ends the temporary
                // (`endMovedTemps`), and the generator gives the temporary the argument's slot
                // (`mir_bc.wantFrameSlots`).
                const temp = try self.newTemp(arg.type, arg.node);
                try self.assign(Place.of(temp), .{ .use = op }, arg.node);
                ops[i] = .{ .move = Place.of(temp) };
            } else {
                ops[i] = op;
            }
        }
        return ops;
    }

    // ---------------------------------------------------------------------------------------------- helpers

    /// The place that `expr` names: a local, a field of a place, or `p.*`. Another value is computed into a
    /// temporary. A field of a struct behind a pointer is `p.*.f`.
    fn lowerPlace(self: *Lowerer, expr: *ir.Expr) Error!Place {
        switch (expr.code) {
            .local => return Place.of(try self.irLocal(expr.cast(.local).id)),
            .global => return self.globalPlace(expr.cast(.global).sym, expr.type, expr.node),
            .captured => {
                const closure = self.closure orelse return error.MirUnsupported;
                const proj = try self.alloc().alloc(mir.Proj, 1);
                proj[0] = .{ .captured = .{ .idx = expr.cast(.captured).idx, .type = expr.type } };
                return .{ .local = closure, .proj = proj };
            },
            .field => {
                const data = expr.cast(.field);
                const rec_t = data.rec.type;
                const rec_base = rec_t.pointeeOrSelf();
                const fields = rec_base.fields() orelse return error.MirUnsupported;
                const field = fields[data.idx];
                // The payload of a choice, an option or a result has the type of the case that is read
                // (`sema_access.semaUnwrapResultNoCheck`). Every case of a C union is at offset 0, read as its
                // own type (`sema_type` declares the one field as `void`).
                const is_payload = switch (rec_base.kind()) {
                    .option, .result, .choice => data.idx == 1,
                    .c_union => true,
                    else => false,
                };
                // The tag of a choice is declared as an `int` and read as the enum `Tag`: the same bits, loaded as
                // the type of the read.
                const same_bits = isScalar(field.type) and isScalar(expr.type) and field.type.size() == expr.type.size();
                if (field.type != expr.type and !is_payload and !same_bits) return error.MirUnsupported;
                const base = if (rec_t.isRefLike())
                    try self.lowerDerefOf(data.rec)
                else
                    try self.lowerPlace(data.rec);
                // A field's offset from the last pointer is a 16-bit operand of `load` and `store`.
                var off: usize = 0;
                for (base.proj) |pr| switch (pr) {
                    .field => |f| off += f.offset,
                    .deref => off = 0,
                    else => {},
                };
                off += field.offset;
                if (off > std.math.maxInt(u16)) return error.MirUnsupported;
                const proj = try self.alloc().alloc(mir.Proj, base.proj.len + 1);
                @memcpy(proj[0..base.proj.len], base.proj);
                proj[base.proj.len] = .{ .field = .{ .offset = @intCast(field.offset), .type = expr.type } };
                return .{ .local = base.local, .proj = proj };
            },
            .deref => {
                const inner = expr.cast(.deref).expr;
                if (inner.code == .address_of) {
                    const x = inner.cast(.address_of).expr;
                    if (x.code == .local and !x.type.isRefLike() and x.type == expr.type) {
                        return Place.of(try self.irLocal(x.cast(.local).id));
                    }
                }
                if (inner.type.getRefLikeChild() != expr.type) {
                    // A raw pointer read as another type (`as[Ptr] p` read as `Raw`): the value at offset 0 of the
                    // pointee, loaded as the type of the read.
                    if (!inner.type.isPointer() or !isValue(expr.type)) return error.MirUnsupported;
                    const ptr = try self.lowerDerefOf(inner);
                    const proj = try self.alloc().alloc(mir.Proj, ptr.proj.len + 1);
                    @memcpy(proj[0..ptr.proj.len], ptr.proj);
                    proj[ptr.proj.len] = .{ .field = .{ .offset = 0, .type = expr.type } };
                    return .{ .local = ptr.local, .proj = proj };
                }
                return self.lowerDerefOf(inner);
            },
            // The payload field read as its case.
            .case => {
                const child = expr.cast(.case).child;
                if (child.type != expr.type) return error.MirUnsupported;
                return self.lowerPlace(child);
            },
            else => {
                if (!isValue(expr.type)) return error.MirUnsupported;
                const temp = try self.newTemp(expr.type, expr.node);
                try self.lowerInto(Place.of(temp), expr);
                return Place.of(temp);
            },
        }
    }


    /// The local that holds the pointer `expr`: the local itself, or a temporary that the pointer is computed into.
    fn lowerPtrLocal(self: *Lowerer, expr: *ir.Expr) Error!LocalId {
        if (!expr.type.isRefLike()) return error.MirUnsupported;
        if (expr.code == .local) return self.irLocal(expr.cast(.local).id);
        const temp = try self.newTemp(expr.type, expr.node);
        try self.lowerInto(Place.of(temp), expr);
        return temp;
    }

    /// The place `ptr.*` of a pointer expression. A pointer in a place (a local or a field) is read where the place is
    /// used, when the value is stored (`docs/decisions/project_eval_order.md`): in `h.p.n = f(&&h)` the call can change
    /// `h.p`. Any other pointer is computed into a temporary first.
    fn lowerDerefOf(self: *Lowerer, ptr: *ir.Expr) Error!Place {
        if (!ptr.type.isRefLike()) return error.MirUnsupported;
        if (!isPlacePath(ptr)) return self.derefPlace(try self.lowerPtrLocal(ptr));
        switch (ptr.code) {
            .local, .field, .deref, .case, .captured, .global => {
                const base = try self.lowerPlace(ptr);
                const proj = try self.alloc().alloc(mir.Proj, base.proj.len + 1);
                @memcpy(proj[0..base.proj.len], base.proj);
                proj[base.proj.len] = .deref;
                return .{ .local = base.local, .proj = proj };
            },
            else => return self.derefPlace(try self.lowerPtrLocal(ptr)),
        }
    }

    /// The place of a global of type `t`: the pointee of a temporary that holds the address of the global. The address
    /// is a `Ptr[void]`, and the pointee is read as `t` at offset 0.
    fn globalPlace(self: *Lowerer, sym: *cy.Sym, t: *cy.Type, node: *ast.Node) Error!Place {
        const ptr_t = self.c.sema.ptr_void_t;
        const temp = try self.newTemp(ptr_t, node);
        try self.assign(Place.of(temp), .{ .global_addr = .{ .sym = sym, .type = ptr_t } }, node);
        const proj = try self.alloc().alloc(mir.Proj, 2);
        proj[0] = .deref;
        proj[1] = .{ .field = .{ .offset = 0, .type = t } };
        return .{ .local = temp, .proj = proj };
    }

    /// `ptr.*`
    fn derefPlace(_: *Lowerer, ptr: LocalId) Error!Place {
        return .{ .local = ptr, .proj = &deref_proj };
    }

    fn irLocal(self: *Lowerer, id: usize) Error!LocalId {
        const idx = self.ir_base + id;
        if (idx >= self.ir_locals.items.len) return error.MirUnsupported;
        return self.ir_locals.items[idx];
    }

    fn newTemp(self: *Lowerer, t: *cy.Type, node: *ast.Node) Error!LocalId {
        const id = try self.body.addLocal(.{ .type = t, .kind = .temp, .node = node });
        try self.temps.append(self.body.gpa, id);
        try self.mark(id, true);
        return id;
    }

    /// Ends the temporaries from `start` in the current block (when there is one) and forgets them.
    fn endTemps(self: *Lowerer, start: usize) Error!void {
        try self.killTemps(start);
        self.temps.items.len = start;
    }

    /// Ends the storage of the temporary `id` now, because its value has been moved out. Its registers are then free
    /// for what follows in the statement (a large field made in place, the next argument's slot).
    fn endTemp(self: *Lowerer, id: LocalId) Error!void {
        if (self.cur == null) return;
        var i = self.temps.items.len;
        while (i > 0) {
            i -= 1;
            if (self.temps.items[i] != id) continue;
            _ = self.temps.orderedRemove(i);
            return self.mark(id, false);
        }
    }

    /// Ends the temporaries that were moved into a call (`endTemp`): the callee owns their values now.
    fn endMovedTemps(self: *Lowerer, ops: []const Operand) Error!void {
        for (ops) |op| {
            if (op == .move and op.move.proj.len == 0 and self.body.locals.items[op.move.local].kind == .temp) {
                try self.endTemp(op.move.local);
            }
        }
    }

    fn killTemps(self: *Lowerer, start: usize) Error!void {
        if (self.cur == null) return;
        var i = self.temps.items.len;
        while (i > start) {
            i -= 1;
            try self.mark(self.temps.items[i], false);
        }
    }

    /// Ends the storage of the tree IR locals from `start` in the current block. The mapping is kept: the scope
    /// that declared them forgets them when it ends.
    fn killLocalsFrom(self: *Lowerer, start: usize) Error!void {
        if (self.cur == null) return;
        var i = self.ir_locals.items.len;
        while (i > start) {
            i -= 1;
            const id = self.ir_locals.items[i];
            if (self.body.locals.items[id].kind == .param) continue;
            try self.mark(id, false);
        }
    }

    fn pushScope(self: *Lowerer, scope: Scope) Error!void {
        try self.scopes.append(self.body.gpa, scope);
    }

    fn topScope(self: *Lowerer) *Scope {
        return &self.scopes.items[self.scopes.items.len - 1];
    }

    /// Ends the innermost scope and forgets its locals. Their storage ended on every edge that left it.
    fn popScope(self: *Lowerer) Scope {
        const scope = self.scopes.pop().?;
        self.ir_locals.items.len = scope.local_start;
        return scope;
    }

    fn breakTarget(self: *Lowerer, idx: usize) Error!BlockId {
        const scope = &self.scopes.items[idx];
        if (scope.brk == null) scope.brk = try self.body.addBlock();
        return scope.brk.?;
    }

    fn contTarget(self: *Lowerer, idx: usize) Error!BlockId {
        const scope = &self.scopes.items[idx];
        if (scope.cont == null) {
            if (!scope.lazy_cont) return error.MirUnsupported;
            scope.cont = try self.body.addBlock();
        }
        return scope.cont.?;
    }

    fn push(self: *Lowerer, kind: mir.Stmt.Kind, node: *ast.Node) Error!void {
        const b = self.cur orelse return;
        try self.body.pushAt(b, kind, node, self.site);
    }

    /// `storage_live` (`live`) or `storage_dead` of `local` in the current block (`mir.Mark`).
    fn mark(self: *Lowerer, local: LocalId, live: bool) Error!void {
        const b = self.cur orelse return;
        try self.body.mark(b, local, live);
    }

    fn assign(self: *Lowerer, place: Place, rv: Rvalue, node: *ast.Node) Error!void {
        try self.push(.{ .assign = .{ .place = place, .rvalue = rv } }, node);
    }

    fn terminate(self: *Lowerer, kind: mir.Terminator.Kind, node: *ast.Node) void {
        const b = self.cur orelse return;
        self.body.terminateAt(b, kind, node, self.site);
        self.cur = null;
    }
};

/// The projections of `p.*`. The projections of a place are never written, so all such places share these.
const deref_proj = [_]mir.Proj{.deref};

/// Whether `expr` is a struct literal larger than `large_init_regs` whose fields match its type (`lowerFieldsInto`).
fn isLargeStructInit(expr: *ir.Expr) bool {
    if (expr.code != .init or expr.type.kind() != .struct_t) return false;
    if (expr.type.reg_size() <= large_init_regs or expr.type.size() > std.math.maxInt(u16)) return false;
    const data = expr.cast(.init);
    const fields = expr.type.cast(.struct_t).fields();
    if (fields.len != data.nargs) return false;
    // The fields cover every byte, in whole registers: there is no padding to zero (`mir_bc.genInit` zeroes it).
    var covered: usize = 0;
    for (fields, data.args[0..data.nargs]) |field, arg| {
        if (field.type != arg.type) return false;
        const size = field.type.size();
        if (size == 0 or size % 8 != 0 or field.offset % 8 != 0) return false;
        covered += size;
    }
    return covered == expr.type.size();
}

/// A struct literal larger than this (in registers) is made in place (`lowerFieldsInto`).
const large_init_regs = 64;

fn copyOf(local: LocalId) Operand {
    return .{ .copy = Place.of(local) };
}

/// A value of one machine word: 8 bytes, or a pointer, a borrow or a function pointer of the target (4 bytes on
/// wasm32, `bc_emit.ptr_bytes`). A 4-byte value is the low half of its register: the upper half is not cleared, and
/// the instructions that read it use the type's size.
fn isWord(t: *cy.Type) bool {
    return t.size() == 8 or t.size() == bc_emit.ptr_bytes;
}

/// A value in one register that needs no cleanup: a `bool`, an integer, a float, or a pointer or a borrow
/// (`Ptr[T]`, `&T`, `&&T`).
fn isScalar(t: *cy.Type) bool {
    return switch (t.kind()) {
        .bool, .int, .raw, .float, .enum_t => true,
        .borrow, .ex_borrow => isWord(t),
        // Not `^T`, which is counted.
        .pointer => !t.cast(.pointer).ref and isWord(t),
        else => false,
    };
}

/// How long a chain of operators `Lowerer.lowerChainLeft` leaves to the recursion.
const chain_loop_min = 64;

/// Whether `expr` is a level of a chain of operators (`Lowerer.lowerChainLeft`). `lowerRvalue` lowers such an operator
/// with `binop` (`add` also as `offset`): before anything else of the expression it reads the left operand itself, with
/// `lowerOperand`. The left operand is an operator of the same kind, so its value is computed into a temporary.
fn isChainLevel(expr: *ir.Expr) bool {
    switch (expr.code) {
        .add, .sub, .mul, .imul, .div, .idiv, .mod, .imod, .and_op, .or_op, .xor, .lsl, .lsr, .asr,
        .fadd, .fsub, .fmul, .fdiv, .fmod => {},
        else => return false,
    }
    if (!isValue(expr.type) or isNever(expr)) return false;
    const data: *ir.BinOp2 = @ptrCast(@alignCast(expr));
    if (data.left.type.isRefLike() or data.right.type.isRefLike()) return false;
    switch (data.left.code) {
        .add, .sub, .mul, .imul, .div, .idiv, .mod, .imod, .and_op, .or_op, .xor, .lsl, .lsr, .asr,
        .fadd, .fsub, .fmul, .fdiv, .fmod => {},
        else => return false,
    }
    return isValue(data.left.type) and !isVoid(data.left.type) and !isNever(data.left);
}

fn chainLeft(expr: *ir.Expr) *ir.Expr {
    const data: *ir.BinOp2 = @ptrCast(@alignCast(expr));
    return data.left;
}

/// The value under `bitcast`s and casts without a check (`as[Ptr[T]] p`) between scalars of one word: the same register
/// bits.
fn stripBitcast(expr: *ir.Expr) *ir.Expr {
    var e = expr;
    while (true) {
        const child = switch (e.code) {
            .bitcast => e.cast(.bitcast).expr,
            .cast => if (e.cast(.cast).isRtCast) return e else e.cast(.cast).expr,
            else => return e,
        };
        if (!isScalar(child.type) or !isWord(child.type) or e.type.size() != child.type.size()) return e;
        e = child;
    }
}

/// Whether the place is read through a pointer.
fn throughPointer(p: Place) bool {
    for (p.proj) |pr| {
        if (pr == .deref) return true;
    }
    return false;
}

/// Whether `e` is a place reached from a local or a global through fields and `p.*`. Reading it has no effect. A
/// pointer in such a place is read when the value is stored (`docs/decisions/project_eval_order.md`).
fn isPlacePath(e: *ir.Expr) bool {
    return switch (e.code) {
        // The closure's captured values do not change while it runs: sema rejects an assignment to one and a borrow
        // of one (`sema_local.sharedCaptureType`).
        // The storage of a global does not move. Its value is read with the rest of the path: the right side of
        // `R.v = f()` can release the object that `R` pointed to before (N-79).
        .local, .captured, .global => true,
        .field => isPlacePath(e.cast(.field).rec),
        .case => isPlacePath(e.cast(.case).child),
        .deref => isPlacePath(e.cast(.deref).expr),
        else => false,
    };
}

/// Whether `e` is a local, a captured value, a constant, or a field or a `p.*` of one: reading it runs no code.
fn isPlainOperand(e: *ir.Expr) bool {
    return switch (e.code) {
        .local, .captured, .const8, .const16, .const32, .const64, .truev, .falsev => true,
        .field => isPlainOperand(e.cast(.field).rec),
        .case => isPlainOperand(e.cast(.case).child),
        .deref => isPlainOperand(e.cast(.deref).expr),
        else => false,
    };
}

/// Whether the operand reads a place that code can change. A constant does not, and neither does a temporary that holds
/// a value made for the operand.
fn readsPlace(body: *const mir.Body, op: Operand) bool {
    return switch (op) {
        .constant => false,
        .copy, .move => |p| if (p.proj.len == 1 and p.proj[0] == .captured)
            // The closure's captured values do not change while it runs.
            false
        else
            p.proj.len > 0 or (body.locals.items[p.local].kind != .temp and !body.locals.items[p.local].flags.seq),
    };
}

/// Whether the lowering covers values of type `t`: a scalar, a counted pointer (`^T`), or a struct. The tree IR makes
/// ownership explicit (`release`, `retain`, calls of destructors and copy constructors), so a value is moved and copied
/// as its bits. The type of a field matters only where the field is read: `lowerOperand` checks it there.
fn isValue(t: *cy.Type) bool {
    if (isScalar(t)) return true;
    return switch (t.kind()) {
        .pointer => t.cast(.pointer).ref,
        // A function pointer, and a function union (`Func`), which is counted like `^T`.
        .func_ptr, .func => isWord(t),
        // A trait object: the vtable and the receiver (`&Dyn[T]`, or the counted `^Dyn[T]`, whose destructor
        // the tree IR calls).
        .borrow_trait, .ref_trait => t.size() == 16,
        .struct_t, .option, .result, .choice, .vector, .partial_vector, .c_union => t.size() > 0,
        else => false,
    };
}

/// A type with no size: `void`, and a struct, vector or C union with no size (`FnTuple` of no parameters, `[0]T`).
/// Its places take no value and its operands no register.
fn isVoid(t: *cy.Type) bool {
    return switch (t.kind()) {
        .void => true,
        .struct_t, .vector, .c_union => t.size() == 0,
        else => false,
    };
}

/// A value with a reference count: `^T` or a function union (`release`, `retain`).
fn isCounted(t: *cy.Type) bool {
    return t.isRefPointer() or (t.kind() == .func and isWord(t));
}

/// The `?T` that `next` of a generator gives. `gen_t` is the `^Generator` that the generator function returns. Sema has
/// already made the `?T`.
pub fn generatorNextType(c: *Chunk, gen_t: *cy.Type) Error!*cy.Type {
    const box_t = gen_t.cast(.pointer).child_t;
    const val_t = box_t.sym().instance.?.params[0].asPtr(*cy.Type).cast(.func_ptr).sig.ret;
    return cy.sema.getOptionType(c, val_t) catch |err| switch (err) {
        error.OutOfMemory => error.OutOfMemory,
        else => error.MirUnsupported,
    };
}

/// A call that does not return (`panic(..)`). Sema lets one stand where a value of any type goes.
fn isNever(expr: *ir.Expr) bool {
    return expr.type.kind() == .never;
}

fn isI64OrNever(expr: *ir.Expr, i64_t: *cy.Type) bool {
    return expr.type == i64_t or isNever(expr);
}

fn isCall(expr: *ir.Expr) bool {
    return switch (expr.code) {
        .call, .call_ptr, .call_union, .call_trait, .gen_next, .gen_end, .fiber_resume => true,
        else => false,
    };
}

/// An option whose none is zero: one register, the payload's bits.
fn isZeroUnion(t: *cy.Type) bool {
    return t.kind() == .option and t.cast(.option).zero_union and isWord(t);
}

fn borrowKind(t: *cy.Type) mir.BorrowKind {
    return switch (t.kind()) {
        .borrow => .shared,
        .ex_borrow => .exclusive,
        else => .raw,
    };
}

/// Whether `bc_emit.pushCmp` compares values of type `t`: the numbers, a `symbol`, an `error` or a value of an error
/// set, an enum, a pointer (`^T` by identity), a function pointer.
fn isEqComparable(t: *cy.Type) bool {
    return switch (t.id()) {
        bt.Bool, bt.R8, bt.I8, bt.F32, bt.F64, bt.R16, bt.I16, bt.R32, bt.I32, bt.R64, bt.I64, bt.Symbol, bt.Error => true,
        else => if (cy.types.errSetOf(t) != null) true else switch (t.kind()) {
            .enum_t => true,
            .pointer, .func_ptr => isWord(t),
            else => false,
        },
    };
}

/// The width that `sext` and `zext` extend from: an integer's, or a 4-byte pointer's or borrow's on wasm32
/// (`as[int] p`). `mir_bc.widenBits` agrees.
fn widenBits(t: *cy.Type) u32 {
    return switch (t.kind()) {
        .pointer, .borrow, .ex_borrow => if (isWord(t)) @intCast(t.size() * 8) else 0,
        else => intBits(t),
    };
}

fn intBits(t: *cy.Type) u32 {
    return switch (t.kind()) {
        .int => t.cast(.int).bits,
        .raw => t.cast(.raw).bits,
        else => 0,
    };
}
