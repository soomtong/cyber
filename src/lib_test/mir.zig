const std = @import("std");
const stdx = @import("stdx");
const cy = @import("../cyber.zig");
const C = @import("../capi.zig");
const zt = stdx.testing;
const mir = cy.mir;

/// A VM that compiled a small program, for its types and an AST node to hang statements on.
const Fixture = struct {
    vm: *C.VM,
    zvm: *cy.VM,
    int_t: *cy.Type,
    bool_t: *cy.Type,
    node: *cy.ast.Node,

    fn init() !Fixture {
        const vm = C.vm_init();
        errdefer C.vm_deinit(vm);
        var res: C.EvalResult = undefined;
        try zt.eq(C.Success, C.vm_eval(vm, "_ = 1", &res));
        const zvm: *cy.VM = @ptrCast(@alignCast(vm));
        return .{
            .vm = vm,
            .zvm = zvm,
            .int_t = zvm.sema.i64_t,
            .bool_t = zvm.sema.bool_t,
            .node = zvm.compiler.main_chunk.ast.null_node,
        };
    }

    fn deinit(self: *Fixture) void {
        C.vm_deinit(self.vm);
    }
};

fn int(f: *const Fixture, n: u64) mir.Operand {
    return .{ .constant = .{ .type = f.int_t, .bits = n } };
}

fn copy(l: mir.LocalId) mir.Operand {
    return .{ .copy = .of(l) };
}

/// `fn count(n int) -> int`: `i := 0; while i < n: i += 1; return i`.
fn buildLoop(f: *const Fixture, body: *mir.Body) !void {
    const n = f.node;
    _ = try body.addLocal(.{ .type = f.int_t, .kind = .ret });
    const p = try body.addLocal(.{ .type = f.int_t, .kind = .param, .name = "n" });
    const i = try body.addLocal(.{ .type = f.int_t, .kind = .user, .name = "i" });
    const c = try body.addLocal(.{ .type = f.bool_t, .kind = .temp });

    const entry = try body.addBlock();
    const head = try body.addBlock();
    const loop = try body.addBlock();
    const exit = try body.addBlock();

    try body.mark(entry, i, true);
    try body.push(entry, .{ .assign = .{ .place = .of(i), .rvalue = .{ .use = int(f, 0) } } }, n);
    body.terminate(entry, .{ .goto = head }, n);

    try body.mark(head, c, true);
    try body.push(head, .{ .assign = .{ .place = .of(c), .rvalue = .{ .compare = .{ .cond = .lt, .left = copy(i), .right = copy(p) } } } }, n);
    const cases = try body.dupe(mir.SwitchCase, &.{.{ .value = 1, .target = loop }});
    body.terminate(head, .{ .switch_ = .{ .discr = copy(c), .cases = cases, .otherwise = exit } }, n);

    try body.mark(loop, c, false);
    try body.push(loop, .{ .assign = .{ .place = .of(i), .rvalue = .{ .binop = .{ .op = .add, .left = copy(i), .right = int(f, 1) } } } }, n);
    body.terminate(loop, .{ .goto = head }, n);

    try body.mark(exit, c, false);
    try body.push(exit, .{ .assign = .{ .place = .of(0), .rvalue = .{ .use = copy(i) } } }, n);
    try body.mark(exit, i, false);
    body.terminate(exit, .return_, n);
}

test "MIR: a loop body verifies, prints and is laid out in reverse postorder." {
    var f = try Fixture.init();
    defer f.deinit();

    var body = mir.Body.init(std.testing.allocator, .func, null, f.node);
    defer body.deinit();
    try buildLoop(&f, &body);

    try zt.expect((try mir.verify(&body, std.testing.allocator)) == null);

    const order = try mir.reversePostorder(&body, std.testing.allocator);
    defer std.testing.allocator.free(order);
    // The loop body falls through from the head, and the exit comes after it.
    try zt.eqSlice(mir.BlockId, &.{ 0, 1, 2, 3 }, order);
    const lay = try mir.layout(&body, std.testing.allocator);
    defer std.testing.allocator.free(lay);
    try zt.eqSlice(mir.BlockId, &.{ 0, 1, 2, 3 }, lay);

    var w = std.Io.Writer.Allocating.init(std.testing.allocator);
    defer w.deinit();
    try mir.write(&body, &w.writer);
    try zt.eqStr(
        \\fn main (func)
        \\  _0: Int ret
        \\  _1: Int param n
        \\  _2: Int user i
        \\  _3: bool temp
        \\bb0:
        \\  storage_live _2
        \\  _2 = const 0: Int
        \\  goto bb1
        \\bb1:
        \\  storage_live _3
        \\  _3 = cmp.lt copy _2, copy _1
        \\  switch copy _3 [1 => bb2] else bb3
        \\bb2:
        \\  storage_dead _3
        \\  _2 = add copy _2, const 1: Int
        \\  goto bb1
        \\bb3:
        \\  storage_dead _3
        \\  _0 = copy _2
        \\  storage_dead _2
        \\  return
        \\
    , w.written());
}

test "MIR: the verifier finds broken bodies." {
    var f = try Fixture.init();
    defer f.deinit();
    const alloc = std.testing.allocator;
    const n = f.node;

    // A use on a path where the storage is dead: the loop's back edge brings `i` back dead.
    {
        var body = mir.Body.init(alloc, .func, null, n);
        defer body.deinit();
        try buildLoop(&f, &body);
        // bb2 is already terminated, so `Body.mark` would refuse it: append past the last statement.
        const blk = &body.blocks.items[2];
        try blk.marks.append(alloc, .{ .at = @intCast(blk.stmts.items.len), .local = 2, .live = false });
        const issue = (try mir.verify(&body, alloc)).?;
        try zt.eq(mir.IssueKind.use_before_live, issue.kind);
        try zt.eq(@as(mir.BlockId, 1), issue.block);
        try zt.eq(@as(?mir.LocalId, 2), issue.local);
    }
    // A type mismatch: a `bool` into an `int`.
    {
        var body = mir.Body.init(alloc, .func, null, n);
        defer body.deinit();
        try buildLoop(&f, &body);
        body.blocks.items[3].stmts.items[0].kind.assign.rvalue = .{ .use = copy(3) };
        const issue = (try mir.verify(&body, alloc)).?;
        try zt.eq(mir.IssueKind.type_mismatch, issue.kind);
        try zt.eq(@as(?u32, 0), issue.stmt);
    }
    // An unreachable block, a block without terminator, a bad target, a bad local.
    {
        var body = mir.Body.init(alloc, .func, null, n);
        defer body.deinit();
        try buildLoop(&f, &body);
        const dead = try body.addBlock();
        body.terminate(dead, .return_, n);
        try zt.eq(mir.IssueKind.unreachable_block, (try mir.verify(&body, alloc)).?.kind);
    }
    {
        var body = mir.Body.init(alloc, .func, null, n);
        defer body.deinit();
        try buildLoop(&f, &body);
        _ = try body.addBlock();
        try zt.eq(mir.IssueKind.no_terminator, (try mir.verify(&body, alloc)).?.kind);
    }
    {
        var body = mir.Body.init(alloc, .func, null, n);
        defer body.deinit();
        try buildLoop(&f, &body);
        body.blocks.items[2].term.?.kind = .{ .goto = 9 };
        try zt.eq(mir.IssueKind.bad_block, (try mir.verify(&body, alloc)).?.kind);
    }
    {
        var body = mir.Body.init(alloc, .func, null, n);
        defer body.deinit();
        try buildLoop(&f, &body);
        body.blocks.items[3].stmts.items[0].kind.assign.place = .of(7);
        try zt.eq(mir.IssueKind.bad_local, (try mir.verify(&body, alloc)).?.kind);
    }
    // A deref of an `int`.
    {
        var body = mir.Body.init(alloc, .func, null, n);
        defer body.deinit();
        try buildLoop(&f, &body);
        body.blocks.items[3].stmts.items[0].kind.assign.place = try body.place(0, &.{.deref});
        try zt.eq(mir.IssueKind.bad_projection, (try mir.verify(&body, alloc)).?.kind);
    }
    // The return value is not local 0.
    {
        var body = mir.Body.init(alloc, .func, null, n);
        defer body.deinit();
        _ = try body.addLocal(.{ .type = f.int_t, .kind = .user });
        const b = try body.addBlock();
        body.terminate(b, .return_, n);
        try zt.eq(mir.IssueKind.bad_local_order, (try mir.verify(&body, alloc)).?.kind);
    }
}

test "MIR: cancel pads are laid out after the body, and is_zero makes a bool." {
    var f = try Fixture.init();
    defer f.deinit();
    const alloc = std.testing.allocator;
    const n = f.node;

    var body = mir.Body.init(alloc, .func, null, n);
    defer body.deinit();
    _ = try body.addLocal(.{ .type = f.bool_t, .kind = .ret });
    const p = try body.addLocal(.{ .type = f.int_t, .kind = .param });
    const b0 = try body.addBlock();
    const b1 = try body.addBlock();
    const pad = try body.addBlock();
    const b3 = try body.addBlock();
    body.terminate(b0, .{ .suspend_ = .{ .kind = .suspend_, .resume_ = b1, .cancel = .{ .pad = pad } } }, n);
    try body.push(b1, .{ .assign = .{ .place = .of(0), .rvalue = .{ .unop = .{ .op = .is_zero, .operand = copy(p) } } } }, n);
    body.terminate(b1, .{ .goto = b3 }, n);
    body.terminate(pad, .cancel_return, n);
    body.terminate(b3, .return_, n);

    try zt.expect((try mir.verify(&body, alloc)) == null);

    const lay = try mir.layout(&body, alloc);
    defer alloc.free(lay);
    try zt.eqSlice(mir.BlockId, &.{ 0, 1, 3, 2 }, lay);

    var w = std.Io.Writer.Allocating.init(alloc);
    defer w.deinit();
    try mir.writeTerm(&w.writer, body.blocks.items[0].term.?);
    try zt.eqStr("suspend_ -> bb1 cancel bb2", w.written());

    // `is_zero` into an `int` is a mismatch.
    body.locals.items[0].type = f.int_t;
    try zt.eq(mir.IssueKind.type_mismatch, (try mir.verify(&body, alloc)).?.kind);
}
