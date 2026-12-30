const std = @import("std");
const stdx = @import("stdx");
const cy = @import("../cyber.zig");
const C = @import("../capi.zig");
const zt = stdx.testing;
const is_wasm = @import("util.zig").is_wasm;

test "JIT backend is rejected with a clear compile error." {
    const vm = C.vm_init();
    defer C.vm_deinit(vm);

    C.setSilent(true);
    defer C.setSilent(false);

    var config = C.defaultEvalConfig();
    config.backend = C.BackendJIT;
    var res: C.EvalResult = undefined;
    try zt.eq(C.ErrorCompile, C.vm_evalx(vm, "t", "_ = 1 + 2", config, &res));
    const summary = C.vm_compile_error_summary(vm);
    defer C.vm_freeb(vm, summary);
    try zt.expect(std.mem.indexOf(u8, summary, "The JIT backend is not supported.") != null);
}

/// Builds a source with `n` repetitions of `item` (`{}` is the index) between `head` and `tail`, joined by `sep`.
fn repeat_src(w: *std.Io.Writer, head: []const u8, item: []const u8, sep: []const u8, n: usize, tail: []const u8) !void {
    try w.writeAll(head);
    for (0..n) |i| {
        if (i > 0) try w.writeAll(sep);
        var rest = item;
        while (std.mem.indexOf(u8, rest, "{}")) |idx| {
            try w.writeAll(rest[0..idx]);
            try w.print("{}", .{i});
            rest = rest[idx + 2 ..];
        }
        try w.writeAll(rest);
    }
    try w.writeAll(tail);
}

fn expect_limit_error(vm: *C.VM, src: []const u8, msg: []const u8) !void {
    var res: C.EvalResult = undefined;
    try zt.eq(C.ErrorCompile, C.vm_eval(vm, src, &res));
    const summary = C.vm_compile_error_summary(vm);
    defer C.vm_freeb(vm, summary);
    if (std.mem.indexOf(u8, summary, msg) == null) {
        std.debug.print("expected `{s}`, got:\n{s}\n", .{ msg, summary });
        return error.TestUnexpectedResult;
    }
}

test "The memory limit of compile-time evaluation holds after a reset." {
    // N-30 review: the limit used to be gone after a reset. The compiler's heap counts its growth from what its
    // account held when the compile began. Memory that other allocators freed through the account (template
    // instances, `ct_params`) took the count below zero. The next compile then began with a wrapped count, and
    // every growth looked like none.
    if (is_wasm) return;
    C.setSilent(true);
    defer C.setSilent(false);

    const vm = C.vm_init();
    defer C.vm_deinit(vm);
    var res: C.EvalResult = undefined;
    try zt.eq(C.Success, C.vm_eval(vm, "xs := []int{1, 2}\nprint(xs.len())\n", &res));
    C.vm_reset(vm);
    try zt.eq(C.ErrorCompile, C.vm_eval(vm, "fn f(\n", &res));
    C.vm_reset(vm);
    const src =
        \\fn dbl(n int) -> str:
        \\    s := 'ab'
        \\    for 0..n |i|:
        \\        s = s + s
        \\    return s
        \\const E = dbl(25)
        \\const F = dbl(25)
        \\const G = dbl(25)
        \\const H = dbl(25)
        \\
    ;
    try expect_limit_error(vm, src, "Compile-time evaluation uses too much memory. A compile can hold at most 256 MiB");
}

test "Compiler limits are compile errors, not panics." {
    // F-08. IR local ids, `FuncSig.numParams`, call `nargs` and field `idx` are `u8`. Exceeding them used to
    // trip an `@intCast` or `+=` panic in sema and abort the host.
    if (is_wasm) return;
    C.setSilent(true);
    defer C.setSilent(false);

    var lw = std.Io.Writer.Allocating.init(zt.alloc);
    defer lw.deinit();
    const w = &lw.writer;

    const locals_msg = "Too many local variables. A function can have at most 256 locals, including hidden temporaries.";
    const params_msg = "Too many parameters. A function can have at most 255 parameters.";
    const fields_msg = "Too many fields. A struct can have at most 255 fields.";

    // 257 locals in a function, 300 in main.
    {
        const vm = C.vm_init();
        defer C.vm_deinit(vm);
        lw.clearRetainingCapacity();
        try repeat_src(w, "fn f() -> int:\n", "    v{} := {}\n", "", 257, "    return v256\nprint(f())\n");
        try expect_limit_error(vm, lw.written(), locals_msg);
    }
    {
        const vm = C.vm_init();
        defer C.vm_deinit(vm);
        lw.clearRetainingCapacity();
        try repeat_src(w, "", "v{} := {}\n", "", 300, "print(v299)\n");
        try expect_limit_error(vm, lw.written(), locals_msg);
    }
    // 256 params of a function, a lambda and a function type.
    {
        const vm = C.vm_init();
        defer C.vm_deinit(vm);
        lw.clearRetainingCapacity();
        try repeat_src(w, "fn f(", "a{} int", ", ", 256, ") -> int:\n    return a0\nprint(1)\n");
        try expect_limit_error(vm, lw.written(), params_msg);
    }
    {
        const vm = C.vm_init();
        defer C.vm_deinit(vm);
        lw.clearRetainingCapacity();
        try repeat_src(w, "f := fn(", "a{} int", ", ", 256, ") -> int:\n    return a0\nprint(1)\n");
        try expect_limit_error(vm, lw.written(), params_msg);
    }
    {
        const vm = C.vm_init();
        defer C.vm_deinit(vm);
        lw.clearRetainingCapacity();
        try repeat_src(w, "type F = fn(", "int", ", ", 256, ") -> int\nprint(1)\n");
        try expect_limit_error(vm, lw.written(), params_msg);
    }
    // 256 fields of a struct.
    {
        const vm = C.vm_init();
        defer C.vm_deinit(vm);
        lw.clearRetainingCapacity();
        try repeat_src(w, "type S:\n", "    f{} int\n", "", 256, "s := S{}\nprint(1)\n");
        try expect_limit_error(vm, lw.written(), fields_msg);
    }
    // The limits themselves compile and run: 255 params + 1 local = 256 IR locals, 255 fields.
    {
        const vm = C.vm_init();
        defer C.vm_deinit(vm);
        lw.clearRetainingCapacity();
        try repeat_src(w, "fn f(", "a{} int", ", ", 255, ") -> int:\n    x := a254\n    return x\n");
        try repeat_src(w, "use test\ntest.eq(254, f(", "{}", ", ", 255, "))\n");
        var res: C.EvalResult = undefined;
        try zt.eq(C.Success, C.vm_eval(vm, lw.written(), &res));
    }
    {
        const vm = C.vm_init();
        defer C.vm_deinit(vm);
        lw.clearRetainingCapacity();
        try repeat_src(w, "type S:\n", "    f{} int\n", "", 255, "");
        try repeat_src(w, "s := S{", "f{}: {}", ", ", 255, "}\nuse test\ntest.eq(254, s.f254)\n");
        var res: C.EvalResult = undefined;
        try zt.eq(C.Success, C.vm_eval(vm, lw.written(), &res));
    }
}

test "Deep nesting is a compile error, not a stack overflow." {
    // N-21. Sema and the parser recurse into every operand, argument and body. A long chain or deep nesting used
    // to overflow the native stack: SIGSEGV with no output.
    if (is_wasm) return;
    C.setSilent(true);
    defer C.setSilent(false);

    var lw = std.Io.Writer.Allocating.init(zt.alloc);
    defer lw.deinit();
    const w = &lw.writer;

    const sema_msg = "The code nests too deeply. Expressions and statements can nest at most 256 levels.";
    const parse_msg = "The code nests too deeply. The parser can nest at most 1000 levels of terms and statements.";

    const vm = C.vm_init();
    defer C.vm_deinit(vm);

    // 300 parentheses, 257 operands of `and`, 300 nested calls, 300 nested `if` statements.
    lw.clearRetainingCapacity();
    try repeat_src(w, "x := ", "(", "", 300, "1");
    try repeat_src(w, "", ")", "", 300, "\nprint(x)\n");
    try expect_limit_error(vm, lw.written(), sema_msg);

    lw.clearRetainingCapacity();
    try repeat_src(w, "x := ", "true", " and ", 257, "\nprint(x)\n");
    try expect_limit_error(vm, lw.written(), sema_msg);

    lw.clearRetainingCapacity();
    try repeat_src(w, "fn f(a int) -> int:\n    return a\nx := ", "f(", "", 300, "1");
    try repeat_src(w, "", ")", "", 300, "\nprint(x)\n");
    try expect_limit_error(vm, lw.written(), sema_msg);

    lw.clearRetainingCapacity();
    for (0..300) |i| {
        try w.splatByteAll(' ', i * 2);
        try w.writeAll("if true:\n");
    }
    try w.splatByteAll(' ', 600);
    try w.writeAll("print(1)\n");
    try expect_limit_error(vm, lw.written(), sema_msg);

    // 2000 parentheses and 100000 operands stop in the parser.
    lw.clearRetainingCapacity();
    try repeat_src(w, "x := ", "(", "", 2000, "1");
    try repeat_src(w, "", ")", "", 2000, "\nprint(x)\n");
    try expect_limit_error(vm, lw.written(), parse_msg);

    lw.clearRetainingCapacity();
    try repeat_src(w, "x := ", "1", " + ", 100000, "\nprint(x)\n");
    try expect_limit_error(vm, lw.written(), parse_msg);

    // A chain of function return types and a `use` path recurse outside terms.
    lw.clearRetainingCapacity();
    try repeat_src(w, "type F = ", "fn() -> ", "", 20000, "int\n");
    try expect_limit_error(vm, lw.written(), parse_msg);

    lw.clearRetainingCapacity();
    try repeat_src(w, "use a", ".b", "", 100000, "\n");
    try expect_limit_error(vm, lw.written(), parse_msg);

    // Below the limit: 200 operands, 100 nested calls and 200 nested `if` statements compile and run. Sema
    // analyzes a chain of arithmetic operators in a loop, so only the parser's limit applies to the 900 operands.
    lw.clearRetainingCapacity();
    try repeat_src(w, "use test\nfn f(a int) -> int:\n    return a\ntest.eq(200, ", "1", " + ", 200, ")\n");
    try repeat_src(w, "y := 2\ntest.eq(1800, ", "y", " + ", 900, ")\n");
    try repeat_src(w, "test.eq(-1797, 1 - ", "y * 1", " - ", 900, " + y)\n");
    try repeat_src(w, "test.eq(3, 1 || ", "y", " || ", 900, ")\n");
    try repeat_src(w, "test.eq(900.5, 0.5 + ", "1.0", " + ", 900, ")\n");
    try repeat_src(w, "test.eq(201, (\"z\" + ", "\"a\"", " + ", 200, ").len())\n");
    try repeat_src(w, "test.eq(1, ", "f(", "", 100, "1");
    try repeat_src(w, "", ")", "", 100, ")\n");
    for (0..200) |i| {
        try w.splatByteAll(' ', i * 2);
        try w.writeAll("if true:\n");
    }
    try w.splatByteAll(' ', 400);
    try w.writeAll("test.eq(1, 1)\n");
    var res: C.EvalResult = undefined;
    try zt.eq(C.Success, C.vm_eval(vm, lw.written(), &res));
}

test "A chain of 900 arithmetic operators compiles on a 4 MiB stack." {
    // Sema analyzes a chain of arithmetic operators in a loop, so the chain can be as long as the parser allows. The
    // lowering to MIR used to recurse one level for each operator, and in a Debug build 800 operands took more than
    // the 16 MiB stack of a worker thread. A long chain is now lowered in a loop too (`mir_lower.lowerChainLeft`).
    if (is_wasm) return;
    const S = struct {
        fn run(out: *bool) void {
            out.* = compile() catch false;
        }
        fn compile() !bool {
            var lw = std.Io.Writer.Allocating.init(zt.alloc);
            defer lw.deinit();
            const w = &lw.writer;
            try repeat_src(w, "use test\nfn f(y int) -> int:\n    return ", "y", " + ", 900, "\ntest.eq(1800, f(2))\n");
            try repeat_src(w, "x := 2.0\ntest.eq(2.0, 0.5 * x + ", "x / x", " - ", 900, " + 899.0)\n");
            try repeat_src(w, "k := 3\ntest.eq(3, 1 || ", "k && 2", " || ", 900, ")\n");
            const vm = C.vm_init();
            defer C.vm_deinit(vm);
            var res: C.EvalResult = undefined;
            return C.vm_eval(vm, lw.written(), &res) == C.Success;
        }
    };
    var ok = false;
    const thread = try std.Thread.spawn(.{ .stack_size = 4 * 1024 * 1024 }, S.run, .{&ok});
    thread.join();
    try zt.expect(ok);
}

test "Nested pointer types compile in linear time." {
    // N-22. The compile-time evaluator evaluated the child of `^T` twice, so 30 levels of `^` took 2^30 steps.
    // At 60 levels the old code would not finish.
    var lw = std.Io.Writer.Allocating.init(zt.alloc);
    defer lw.deinit();
    const w = &lw.writer;

    try repeat_src(w, "use test\nfn f(a ", "^", "", 60, "int) -> int:\n    return 1\n");
    try repeat_src(w, "type P = ", "^", "", 60, "int\n");
    try w.writeAll("fn g(a ^^%T) -> T:\n    return a.*.*\n");
    try w.writeAll("test.eq(5, g(^^5))\n");

    const vm = C.vm_init();
    defer C.vm_deinit(vm);
    var res: C.EvalResult = undefined;
    try zt.eq(C.Success, C.vm_eval(vm, lw.written(), &res));
}

test "Nested lambdas that infer their result type compile in polynomial time." {
    // O-19. A lambda whose result type is inferred is checked twice, and the lambdas inside it were checked again in
    // each check: 2^(d+1) - 2 checks at depth d. 20 levels took 3 s (ReleaseSafe), so 40 levels would not finish.
    var lw = std.Io.Writer.Allocating.init(zt.alloc);
    defer lw.deinit();
    const w = &lw.writer;
    const depth = 40;

    try w.writeAll("use test\nfn apply(x %T, f fn(T) -> %U) -> U:\n    return f(x)\n");
    // Block lambdas.
    try w.writeAll("r := apply(0, |x0|):\n");
    for (1..depth) |i| {
        // A compile-time block in each lambda: its generation is the same in each check.
        try w.splatByteAll(' ', 4 * i);
        try w.writeAll("#if true:\n");
        try w.splatByteAll(' ', 4 * i + 4);
        try w.writeAll("z := 1\n");
        try w.splatByteAll(' ', 4 * i);
        try w.print("y{} := apply(x{} + 1, |x{}|):\n", .{ i, i - 1, i });
    }
    try w.splatByteAll(' ', 4 * depth);
    try w.print("return x{} + 1\n", .{depth - 1});
    for (1..depth) |j| {
        const i = depth - j;
        try w.splatByteAll(' ', 4 * i);
        try w.print("return y{}\n", .{i});
    }
    try w.print("test.eq({}, r)\n", .{depth});
    // Expression lambdas with a `!` that makes each result type a `!T`, checked three times each.
    try w.writeAll("fn ok(x int) -> !int:\n    return x\n");
    try w.writeAll("s := apply(0, |x0| ");
    for (1..depth) |i| {
        try w.print("apply(ok(x{})! + 1, |x{}| ", .{ i - 1, i });
    }
    try w.print("ok(x{})! + 1", .{depth - 1});
    for (1..depth) |_| try w.writeAll(")!");
    try w.writeAll(")\n");
    try w.print("test.eq({}, s!)\n", .{depth});

    const vm = C.vm_init();
    defer C.vm_deinit(vm);
    var res: C.EvalResult = undefined;
    try zt.eq(C.Success, C.vm_eval(vm, lw.written(), &res));
}

test "Jumps past the one-slot offset are compile errors, not panics or runtime crashes." {
    // F-09. `jump` · `release` offsets are i16, `jump_f` · `jump_t` offsets u16, and `loop_x` jumps back by a u16. A long body used to trip `@intCast` in
    // bc_gen (host abort), and a forward `jump` of 32768..65535 slots was read back as negative by the VM (SIGSEGV).
    if (is_wasm) return;
    C.setSilent(true);
    defer C.setSilent(false);

    var lw = std.Io.Writer.Allocating.init(zt.alloc);
    defer lw.deinit();
    const w = &lw.writer;

    const jump_msg = "The function body is too large. A jump can span at most 32767 bytecode slots.";
    const cond_jump_msg = "The function body is too large. A jump can span at most 65535 bytecode slots.";

    // Loop body: the backward `loop_x` at the end of the body (u16).
    {
        const vm = C.vm_init();
        defer C.vm_deinit(vm);
        lw.clearRetainingCapacity();
        try repeat_src(w, "s := 0\ni := 0\nwhile i < 2:\n    i += 1\n", "    s += 1\n", "", 14000, "print(s)\n");
        try expect_limit_error(vm, lw.written(), cond_jump_msg);
    }
    // A `continue` far from the end of a loop that does not repeat there. The exit, where its copy of the test
    // goes, is farther than a forward `jump` can go.
    {
        const vm = C.vm_init();
        defer C.vm_deinit(vm);
        lw.clearRetainingCapacity();
        try repeat_src(w, "use test\ns := 0\ni := 0\nwhile i < 9:\n    i += 1\n    if i < 3:\n        continue\n", "    s += 1\n", "", 8000, "    break\ntest.eq(s, 8000)\n");
        var res: C.EvalResult = undefined;
        try zt.eq(C.Success, C.vm_eval(vm, lw.written(), &res));
    }
    // A loop with two tests: the second one, a forward `j_x` over the body.
    {
        const vm = C.vm_init();
        defer C.vm_deinit(vm);
        lw.clearRetainingCapacity();
        try repeat_src(w, "s := 0\ni := 0\nwhile i < 2 and s != 7:\n    i += 1\n", "    s += 1\n", "", 14000, "print(s)\n");
        try expect_limit_error(vm, lw.written(), cond_jump_msg);
    }
    // `if` without `else`: the forward `jump_f` over the body (u16).
    {
        const vm = C.vm_init();
        defer C.vm_deinit(vm);
        lw.clearRetainingCapacity();
        try repeat_src(w, "fn f(n int):\n    s := n\n    if s == 0:\n", "        s += 1\n", "", 17000, "    print(s)\nf(0)\n");
        try expect_limit_error(vm, lw.written(), cond_jump_msg);
    }
    // Long `else` body: the forward `jump` at the end of the `if` body (i16). This one used to compile and crash at runtime.
    {
        const vm = C.vm_init();
        defer C.vm_deinit(vm);
        lw.clearRetainingCapacity();
        try repeat_src(w, "fn f(n int):\n    s := n\n    if s == 1:\n        s = -1\n    else:\n", "        s += 1\n", "", 9000, "    print(s)\nf(1)\n");
        try expect_limit_error(vm, lw.written(), jump_msg);
    }
    // Inside the limits the bodies compile and run: a loop body of 12000 `add_i16_ovf` (5 slots each) and an `if` body
    // of 12000 (60000 slots fit the u16 distances).
    {
        const vm = C.vm_init();
        defer C.vm_deinit(vm);
        lw.clearRetainingCapacity();
        try repeat_src(w, "use test\ns := 0\ni := 0\nwhile i < 2:\n    i += 1\n", "    s += 1\n", "", 12000, "test.eq(s, 24000)\n");
        var res: C.EvalResult = undefined;
        try zt.eq(C.Success, C.vm_eval(vm, lw.written(), &res));
    }
    {
        const vm = C.vm_init();
        defer C.vm_deinit(vm);
        lw.clearRetainingCapacity();
        try repeat_src(w, "use test\ns := 0\nif s == 0:\n", "    s += 1\n", "", 12000, "test.eq(s, 12000)\n");
        var res: C.EvalResult = undefined;
        try zt.eq(C.Success, C.vm_eval(vm, lw.written(), &res));
    }
}

test "String literals past 65535 bytes are compile errors, not truncated." {
    // F-24. `const_str` keeps the length in the upper 16 bits of its u64 operand, so a 70000-byte literal used to run
    // with `len()` 4464 and a 65536-byte one with `len()` 0.
    if (is_wasm) return;
    C.setSilent(true);
    defer C.setSilent(false);

    var lw = std.Io.Writer.Allocating.init(zt.alloc);
    defer lw.deinit();
    const w = &lw.writer;
    const msg = "The string literal is too long. A string literal can have at most 65535 bytes.";

    {
        const vm = C.vm_init();
        defer C.vm_deinit(vm);
        lw.clearRetainingCapacity();
        try repeat_src(w, "s := '", "a", "", 65536, "'\nprint(s.len())\n");
        try expect_limit_error(vm, lw.written(), msg);
    }
    // The pieces of an interpolated string are literals too.
    {
        const vm = C.vm_init();
        defer C.vm_deinit(vm);
        lw.clearRetainingCapacity();
        try repeat_src(w, "x := 1\ns := '", "a", "", 70000, "%{x}'\nprint(s.len())\n");
        try expect_limit_error(vm, lw.written(), msg);
    }
    // 65535 bytes is the limit and runs.
    {
        const vm = C.vm_init();
        defer C.vm_deinit(vm);
        lw.clearRetainingCapacity();
        try repeat_src(w, "use test\ns := '", "a", "", 65535, "'\ntest.eq(s.len(), 65535)\n");
        var res: C.EvalResult = undefined;
        try zt.eq(C.Success, C.vm_eval(vm, lw.written(), &res));
    }
}

fn expect_deny_raw_ptr_error(vm: *C.VM, src: []const u8, type_name: []const u8) !void {
    var config = C.defaultEvalConfig();
    config.deny_raw_ptrs = true;
    var res: C.EvalResult = undefined;
    try zt.eq(C.ErrorCompile, C.vm_evalx(vm, "t", src, config, &res));
    const summary = C.vm_compile_error_summary(vm);
    defer C.vm_freeb(vm, summary);
    var buf: [128]u8 = undefined;
    const msg = try std.fmt.bufPrint(&buf, "Raw pointer type `{s}` is not allowed.", .{type_name});
    if (std.mem.indexOf(u8, summary, msg) == null) {
        std.debug.print("expected `{s}`, got:\n{s}\n", .{ msg, summary });
        return error.TestUnexpectedResult;
    }
}

test "deny_raw_ptrs rejects raw pointers in script chunks." {
    // F-06. Without the option a script dereferences any address (`as[Ptr[int]] 8` → SIGSEGV in the host).
    if (is_wasm) return;
    C.setSilent(true);
    defer C.setSilent(false);

    const cast_src = "p := as[Ptr[int]] 8\nprint(p.*)\n";
    {
        const vm = C.vm_init();
        defer C.vm_deinit(vm);
        try expect_deny_raw_ptr_error(vm, cast_src, "Ptr[int]");
        try expect_deny_raw_ptr_error(vm, "p := Ptr[int](8)\nprint(p.*)\n", "Ptr[int]");
        try expect_deny_raw_ptr_error(vm, "x := 1\nr := &x\np := as[Ptr[int]] r\nprint(p[100000000])\n", "Ptr[int]");
        try expect_deny_raw_ptr_error(vm, "p := alloc(int)\np.* = 1\n", "Ptr[int]");
        try expect_deny_raw_ptr_error(vm, "ps := PtrSpan[int]{length: 4}\nprint(ps[1])\n", "PtrSpan[int]");
        try expect_deny_raw_ptr_error(vm, "fn f(p Ptr[int]) -> int:\n    return p.*\nprint(f(as[Ptr[int]] 8))\n", "Ptr[int]");
        // `?Ptr[T]` (what `StaticMap.get` returns) is checked through the option.
        try expect_deny_raw_ptr_error(vm, "fn g() -> ?Ptr[int]:\n    return none\nprint(g())\n", "Ptr[int]");
        // A compile-time call evaluates the body in the compiler, where the pointer addresses the host's memory (N-41).
        try expect_deny_raw_ptr_error(vm, "fn peek() -> int:\n    p := as[Ptr[int]] 4096\n    return p.*\nconst A = peek()\nprint(A)\n", "Ptr[int]");
    }
    // Safe code still runs: spans, slices, maps, strings and borrows are implemented with raw pointers inside core.
    {
        const vm = C.vm_init();
        defer C.vm_deinit(vm);
        var config = C.defaultEvalConfig();
        config.deny_raw_ptrs = true;
        var res: C.EvalResult = undefined;
        const src =
            \\use test
            \\xs := []int{1, 2, 3}
            \\xs += 4
            \\sp := [&]int{4, 5, 6}
            \\m := Map[str, int]{}
            \\m['a'] = 1
            \\x := 42
            \\r := &x
            \\test.eq(xs[3] + sp[2] + m['a'] + r.*, 4 + 6 + 1 + 42)
            \\s := 'ab%{x}'
            \\test.eq(s.len(), 4)
            \\test.eq('xay'.trim({'x', 'y'}), 'a')
            \\test.eq(' a\n'.trim(), 'a')
            \\
        ;
        try zt.eq(C.Success, C.vm_evalx(vm, "t", src, config, &res));
    }
    // REPL: a rejected eval does not break the next one.
    {
        const vm = C.vm_init();
        defer C.vm_deinit(vm);
        var config = C.defaultEvalConfig();
        config.deny_raw_ptrs = true;
        config.persist_main = true;
        var res: C.EvalResult = undefined;
        try zt.eq(C.Success, C.vm_evalx(vm, "t", "a := 1\n", config, &res));
        try zt.eq(C.ErrorCompile, C.vm_evalx(vm, "t", cast_src, config, &res));
        try zt.eq(C.Success, C.vm_evalx(vm, "t", "use test\ntest.eq(a, 1)\n", config, &res));
    }
    // The default keeps raw pointers (the CLI and existing hosts). Compile only: running it would crash.
    {
        const vm = C.vm_init();
        defer C.vm_deinit(vm);
        try zt.eq(C.Success, C.vm_compile(vm, "t", cast_src, C.defaultCompileConfig()));
    }
}

/// Counts `funcs_debug` entries named `name` in the main chunk. A function body has one entry and each inline site of it
/// adds one, so the result minus one is the number of inline sites.
fn count_debug_frames(vm: ?*C.VM, name: []const u8) u32 {
    const zvm: *cy.VM = @ptrCast(@alignCast(vm.?));
    var n: u32 = 0;
    for (zvm.compiler.main_chunk.funcs_debug.items) |f| {
        if (std.mem.eql(u8, f.name, name)) n += 1;
    }
    return n;
}

test "Bytecode inlining of functions with loops." {
    if (cy.NoInline) return error.SkipZigTest;
    const vm = C.vm_init();
    defer C.vm_deinit(vm);

    try zt.eq(C.Success, C.vm_compile(vm, "main",
        \\fn find_first(xs []int, target int) -> int:
        \\  for 0..xs.len() |i|:
        \\    if xs[i] == target:
        \\      return i
        \\  return -1
        \\
        \\fn unwrap_sum(o ?int) -> int:
        \\  cur := o
        \\  total := 0
        \\  while cur |v|:
        \\    total += v
        \\    cur = none
        \\  return total
        \\
        \\fn rec(n int) -> int:
        \\  if n <= 0:
        \\    return 0
        \\  t := 0
        \\  for 0..n |i|:
        \\    t += i
        \\  return t + rec(n - 1)
        \\
        \\xs := []int{4, 8, 15}
        \\for 0..2 |i|:
        \\  _ = find_first(xs, 15)
        \\  _ = find_first(xs, i)
        \\  _ = unwrap_sum(i)
        \\  _ = rec(i)
    , C.defaultCompileConfig()));

    // `for` and `while` bodies are inlined at each call. The bodies are bigger than `inline_small_nodes`,
    // so the sites are in a loop (hot). See "Inline site rules." for sites outside a loop.
    try zt.eq(3, count_debug_frames(vm, "find_first"));
    try zt.eq(2, count_debug_frames(vm, "unwrap_sum"));
    // A recursive function is inlined once into `main` and unrolled one level into its own body
    // (the self call site counts as hot). The unrolled copy's self call stays a call.
    try zt.eq(3, count_debug_frames(vm, "rec"));
}

test "Inline site rules." {
    if (cy.NoInline) return error.SkipZigTest;
    const vm = C.vm_init();
    defer C.vm_deinit(vm);

    try zt.eq(C.Success, C.vm_compile(vm, "main",
        \\fn small(a int, b int) -> int:
        \\  return a * b + 1
        \\
        \\fn big(xs []int, target int) -> int:
        \\  for 0..xs.len() |i|:
        \\    if xs[i] == target:
        \\      return i
        \\  return -1
        \\
        \\fn die(code int) -> never:
        \\  _ = code
        \\  panic('dead')
        \\
        \\xs := []int{4, 8, 15}
        \\a := small(2, 3)
        \\b := big(xs, 8)
        \\if a == 0:
        \\  c := small(a, b)
        \\  die(c)
        \\if b == 99:
        \\  die(b)
        \\  b = 1
        \\for 0..2 |i|:
        \\  b += big(xs, i)
    , C.defaultCompileConfig()));

    // A small body is inlined at any site, but not in a block that ends with a `never` call (an error path).
    try zt.eq(2, count_debug_frames(vm, "small"));
    // A body over `inline_small_nodes` is inlined only at a site inside a loop.
    try zt.eq(2, count_debug_frames(vm, "big"));
    // A function that does not return is never inlined. Its body is small and the second `die` site is followed
    // by a statement, so neither the size nor the error path rule applies there and only the `never` rule keeps it a call.
    try zt.eq(1, count_debug_frames(vm, "die"));
}

test "Hot callee sites." {
    if (cy.NoInline) return error.SkipZigTest;
    const vm = C.vm_init();
    defer C.vm_deinit(vm);

    try zt.eq(C.Success, C.vm_compile(vm, "main",
        \\fn big(xs []int, target int) -> int:
        \\  for 0..xs.len() |i|:
        \\    if xs[i] == target:
        \\      return i
        \\  return -1
        \\
        \\fn wrap_hot(xs []int, t int) -> int:
        \\  return big(xs, t) + 1
        \\
        \\fn wrap_cold(xs []int, t int) -> int:
        \\  return big(xs, t) + 2
        \\
        \\xs := []int{4, 8, 15}
        \\a := wrap_cold(xs, 8)
        \\for 0..2 |i|:
        \\  a += wrap_hot(xs, i)
    , C.defaultCompileConfig()));

    // `wrap_hot` is called from a loop, so the `big` site in its body is hot. `big` then has three entries: its body,
    // the site in `wrap_hot` and the site in the copy of `wrap_hot` inside the main loop. `wrap_cold` is called once
    // outside loops, so `big` stays a call in both the body of `wrap_cold` and its copy in main.
    try zt.eq(3, count_debug_frames(vm, "big"));
    try zt.eq(2, count_debug_frames(vm, "wrap_hot"));
    try zt.eq(2, count_debug_frames(vm, "wrap_cold"));
}

/// Counts the instructions `code` in the body of `name` in the main chunk.
fn count_insts(vm: ?*C.VM, name: []const u8, code: cy.OpCode) !u32 {
    const zvm: *cy.VM = @ptrCast(@alignCast(vm.?));
    const chunk = zvm.compiler.main_chunk;
    var start: ?u32 = null;
    var iter = chunk.buf.markers.iterator();
    while (iter.next()) |e| {
        if (std.mem.eql(u8, e.value_ptr.*.name(), name)) start = e.key_ptr.*;
    }
    const ops = chunk.buf.ops.items;
    var pc: usize = start orelse return error.FuncNotFound;
    var n: u32 = 0;
    while (pc < ops.len and ops[pc].opcode() != .nop32) {
        if (ops[pc].opcode() == code) n += 1;
        pc += cy.bytecode.getInstLenAt(ops.ptr + pc);
    }
    return n;
}

test "An index that can be negative keeps its check." {
    if (cy.NoInline) return error.SkipZigTest;
    const vm = C.vm_init();
    defer C.vm_deinit(vm);

    try zt.eq(C.Success, C.vm_compile(vm, "main",
        \\type Pos:
        \\  i int
        \\  k int
        \\
        \\fn none_(xs []int) -> int:
        \\  return xs.len()
        \\
        \\fn counted(xs []int) -> int:
        \\  t := 0
        \\  i := 0
        \\  while i < xs.len():
        \\    t += xs[i]
        \\    i += 1
        \\  return t
        \\
        \\fn undef_local(xs []int) -> int:
        \\  t := 0
        \\  var i int = undef
        \\  while i < xs.len():
        \\    t += xs[i]
        \\    i += 1
        \\  return t
        \\
        \\fn undef_field(xs []int, n int) -> int:
        \\  t := 0
        \\  var p Pos = undef
        \\  while p.i < xs.len():
        \\    t += xs[p.i]
        \\    p.i += 1
        \\  if n > 100:
        \\    p = Pos{i: 0, k: 1}
        \\    t += p.i + p.k
        \\  return t
        \\
        \\_ = none_({1})
        \\_ = counted({1})
        \\_ = undef_local({1})
        \\_ = undef_field({1}, 3)
    , C.defaultCompileConfig()));

    // The panic of a check ends with a `trap`. A Trace build ends each function with one more.
    const base = try count_insts(vm, "none_", .trap);
    try zt.eq(base, try count_insts(vm, "counted", .trap));
    // What was in the register before can be negative.
    try zt.eq(base + 1, try count_insts(vm, "undef_local", .trap));
    try zt.eq(base + 1, try count_insts(vm, "undef_field", .trap));
}

/// Counts the instructions after the last `ret` of `name`'s body in the main chunk (from its `markers` entry to the
/// next function header). Only the Trace build's `trap` end marker may follow a body's last return.
fn count_insts_after_last_ret(vm: ?*C.VM, name: []const u8) !u32 {
    const zvm: *cy.VM = @ptrCast(@alignCast(vm.?));
    const chunk = zvm.compiler.main_chunk;
    var start: ?u32 = null;
    var iter = chunk.buf.markers.iterator();
    while (iter.next()) |e| {
        if (std.mem.eql(u8, e.value_ptr.*.name(), name)) start = e.key_ptr.*;
    }
    const ops = chunk.buf.ops.items;
    var pc: usize = start orelse return error.FuncNotFound;
    var after: u32 = 0;
    while (pc < ops.len) {
        const code = ops[pc].opcode();
        // The next function starts with a `nop32` header.
        if (code == .nop32) break;
        switch (code) {
            .ret, .ret_0, .ret_n => after = 0,
            .trap => {},
            else => after += 1,
        }
        pc += cy.bytecode.getInstLenAt(ops.ptr + pc);
    }
    return after;
}

test "A function body ends at its last return." {
    const vm = C.vm_init();
    defer C.vm_deinit(vm);

    // Both params are managed values that a block end would destruct. `return` destructs them itself,
    // so sema must not emit the block end destructors after it.
    try zt.eq(C.Success, C.vm_compile(vm, "main",
        \\fn find_first(xs []int, target int) -> int:
        \\  for 0..xs.len() |i|:
        \\    if xs[i] == target:
        \\      return i
        \\  return -1
        \\
        \\fn pick(s str, n int) -> int:
        \\  if n > 0:
        \\    return s.len()
        \\  else:
        \\    return -1
        \\
        \\xs := []int{4, 8, 15}
        \\_ = find_first(xs, 15)
        \\_ = pick('abc', 1)
    , C.defaultCompileConfig()));

    try zt.eq(0, count_insts_after_last_ret(vm, "find_first"));
    try zt.eq(0, count_insts_after_last_ret(vm, "pick"));
}

test "setOpArgU48 writes only its 6-byte operand." {
    // A `*u48` store is 8 bytes. At the end of the ops buffer it overwrote the allocator's metadata.
    var buf: cy.ByteCodeBuffer = undefined;
    buf.ops = .empty;
    defer buf.ops.deinit(zt.alloc);
    try buf.ops.ensureTotalCapacityPrecise(zt.alloc, 8);
    buf.ops.items.len = 8;
    @memset(buf.ops.items, .{ .val = 0xabcd });
    buf.ops.items.len = 4;

    buf.setOpArgU48(1, 0x112233445566);
    try zt.eq(0xabcd, buf.ops.items[0].val);
    try zt.eq(0x5566, buf.ops.items[1].val);
    try zt.eq(0x3344, buf.ops.items[2].val);
    try zt.eq(0x1122, buf.ops.items[3].val);
    try zt.eq(0xabcd, buf.ops.items.ptr[4].val);
}

test "Compile error summaries have no escape codes unless the host asks." {
    // The marker line used to be wrapped in `\x1b[31m` .. `\x1b[0m` for every host (F-52).
    const vm = C.vm_init();
    defer C.vm_deinit(vm);

    const src = "a := 1\nprint(nope)";
    var res: C.EvalResult = undefined;
    try zt.eq(C.ErrorCompile, C.vm_eval(vm, src, &res));
    {
        const summary = C.vm_compile_error_summary(vm);
        defer C.vm_freeb(vm, summary);
        try zt.eqStr(
            \\CompileError: Undeclared variable `nope`.
            \\
            \\eval:2:7:
            \\print(nope)
            \\      ^~~~
            \\
        , summary);
    }

    C.vm_set_error_color(vm, true);
    {
        const summary = C.vm_compile_error_summary(vm);
        defer C.vm_freeb(vm, summary);
        try zt.expect(std.mem.endsWith(u8, summary, "print(nope)\n      \x1b[31m^~~~\x1b[0m\n"));
    }

    // The setting is the host's, like the printer: a reset keeps it.
    C.vm_reset(vm);
    try zt.eq(C.ErrorCompile, C.vm_eval(vm, src, &res));
    {
        const summary = C.vm_error_summary(vm);
        defer C.vm_freeb(vm, summary);
        try zt.expect(std.mem.endsWith(u8, summary, "print(nope)\n      \x1b[31m^~~~\x1b[0m\n"));
    }

    // A VM that a script creates reports to the same place, so it takes the setting of its parent.
    const S = struct {
        var escapes: usize = 0;
        var markers: usize = 0;
        fn printer(_: ?*C.Thread, str: C.Bytes) callconv(.c) void {
            const bytes = C.from_bytes(str);
            escapes += std.mem.count(u8, bytes, "\x1b[31m");
            markers += std.mem.count(u8, bytes, "^~~~");
        }
    };
    C.vm_set_printer(vm, &S.printer);
    const child_src =
        \\use cy
        \\vm := cy.VM()
        \\_ = vm.eval('print(nope)')
        \\print(vm.compile_error_summary())
    ;
    C.vm_reset(vm);
    try zt.eq(C.Success, C.vm_eval(vm, child_src, &res));
    try zt.eq(@as(usize, 1), S.markers);
    try zt.eq(@as(usize, 1), S.escapes);

    C.vm_set_error_color(vm, false);
    C.vm_reset(vm);
    try zt.eq(C.Success, C.vm_eval(vm, child_src, &res));
    try zt.eq(@as(usize, 2), S.markers);
    try zt.eq(@as(usize, 1), S.escapes);
}

test "cl_vm_compile_error returns the location of a compile error." {
    // A host had to parse `uri:line:col` out of the summary text (F-52).
    const vm = C.vm_init();
    defer C.vm_deinit(vm);

    var res: C.EvalResult = undefined;
    var err: C.CompileError = undefined;

    // Nothing was compiled yet.
    try zt.expect(!C.vm_compile_error(vm, &err));
    try zt.eq(@as(usize, 0), err.msg.len);

    // A compile error reports the range of a node. `line` and `col` start at 0.
    try zt.eq(C.ErrorCompile, C.vm_eval(vm, "a := 1\nprint(nope)", &res));
    try zt.expect(C.vm_compile_error(vm, &err));
    try zt.eq(C.ReportCompileError, err.kind);
    try zt.eqStr("Undeclared variable `nope`.", C.from_bytes(err.msg));
    try zt.eqStr("eval", C.from_bytes(err.uri));
    try zt.expect(err.has_loc);
    try zt.eq(@as(u32, 1), err.line);
    try zt.eq(@as(u32, 6), err.col);
    try zt.eq(@as(u32, 4), err.len);

    // `col` counts bytes: the summary prints column 17 here, and `한글` is 6 bytes.
    C.vm_reset(vm);
    try zt.eq(C.ErrorCompile, C.vm_eval(vm, "x := '한글' + nope", &res));
    try zt.expect(C.vm_compile_error(vm, &err));
    try zt.eq(@as(u32, 0), err.line);
    try zt.eq(@as(u32, 16), err.col);
    try zt.eq(@as(u32, 4), err.len);

    // A node that continues on later lines is cut at the end of its first line, like the marker in the summary.
    C.vm_reset(vm);
    try zt.eq(C.ErrorCompile, C.vm_eval(vm, "fn a():\n  pass\nfn a():\n  pass", &res));
    try zt.expect(C.vm_compile_error(vm, &err));
    try zt.eq(@as(u32, 2), err.line);
    try zt.eq(@as(u32, 0), err.col);
    try zt.eq(@as(u32, 7), err.len);

    // A parse error and a token error report a position.
    C.vm_reset(vm);
    try zt.eq(C.ErrorCompile, C.vm_eval(vm, "a := 1\nb := a +\n", &res));
    try zt.expect(C.vm_compile_error(vm, &err));
    try zt.eq(C.ReportParseError, err.kind);
    try zt.eqStr("Expected an operand on the right.", C.from_bytes(err.msg));
    try zt.expect(err.has_loc);
    try zt.eq(@as(u32, 2), err.line);
    try zt.eq(@as(u32, 0), err.col);
    try zt.eq(@as(u32, 1), err.len);

    C.vm_reset(vm);
    try zt.eq(C.ErrorCompile, C.vm_eval(vm, "a := 'abc", &res));
    try zt.expect(C.vm_compile_error(vm, &err));
    try zt.eq(C.ReportTokenError, err.kind);
    try zt.expect(err.has_loc);
    try zt.eq(@as(u32, 0), err.line);
    try zt.eq(@as(u32, 6), err.col);
    try zt.eq(@as(u32, 1), err.len);

    // `cl_vm_validate` records its error the same way.
    C.vm_reset(vm);
    try zt.eq(C.ErrorCompile, C.vm_validate(vm, "print(nope)"));
    try zt.expect(C.vm_compile_error(vm, &err));
    try zt.eq(C.ReportCompileError, err.kind);
    try zt.eq(@as(u32, 6), err.col);

    // An error that does not belong to a source has no location.
    C.vm_reset(vm);
    var config = C.defaultEvalConfig();
    config.backend = C.BackendJIT;
    try zt.eq(C.ErrorCompile, C.vm_evalx(vm, "main", "a := 1", config, &res));
    try zt.expect(C.vm_compile_error(vm, &err));
    try zt.eq(C.ReportCompileError, err.kind);
    try zt.expect(std.mem.startsWith(u8, C.from_bytes(err.msg), "The JIT backend is not supported."));
    try zt.eq(@as(usize, 0), err.uri.len);
    try zt.expect(!err.has_loc);
    {
        const summary = C.vm_compile_error_summary(vm);
        defer C.vm_freeb(vm, summary);
        try zt.expect(std.mem.startsWith(u8, summary, "CompileError: The JIT backend is not supported."));
    }

    // The error is that of the last compile: a panic or a success does not leave the earlier one behind.
    C.vm_reset(vm);
    try zt.eq(C.ErrorCompile, C.vm_eval(vm, "print(nope)", &res));
    try zt.eq(C.ErrorPanic, C.vm_eval(vm, "panic('boom')", &res));
    try zt.expect(!C.vm_compile_error(vm, &err));
    try zt.eq(@as(usize, 0), err.msg.len);
    try zt.expect(!err.has_loc);
    try zt.eq(C.Success, C.vm_eval(vm, "a := 1", &res));
    try zt.expect(!C.vm_compile_error(vm, &err));
}

test "Compile reports give the range and the notes of a compile error." {
    // `cl_vm_compile_error` gives the start, the length on the first line and the head of the chain only.
    // A language server needs the whole range and the related places (docs/specs/2026-11-12-lsp-design.md, P0).
    const vm = C.vm_init();
    defer C.vm_deinit(vm);

    var res: C.EvalResult = undefined;
    var rep: C.Report = undefined;

    // Nothing was compiled yet.
    try zt.eq(@as(usize, 0), C.vm_compile_report_count(vm));
    try zt.expect(!C.vm_compile_report(vm, 0, &rep));
    try zt.expect(!C.vm_compile_report_note(vm, 0, 0, &rep));
    try zt.eq(@as(usize, 0), rep.msg.len);

    // The range of a node, as lines and columns and as byte offsets. The end is exclusive.
    try zt.eq(C.ErrorCompile, C.vm_eval(vm, "a := 1\nprint(nope)", &res));
    try zt.eq(@as(usize, 1), C.vm_compile_report_count(vm));
    try zt.expect(C.vm_compile_report(vm, 0, &rep));
    try zt.eq(C.ReportCompileError, rep.kind);
    try zt.eqStr("Undeclared variable `nope`.", C.from_bytes(rep.msg));
    try zt.eqStr("eval", C.from_bytes(rep.uri));
    try zt.expect(rep.has_loc);
    try zt.eq(@as(u32, 1), rep.line);
    try zt.eq(@as(u32, 6), rep.col);
    try zt.eq(@as(u32, 1), rep.end_line);
    try zt.eq(@as(u32, 10), rep.end_col);
    try zt.eq(@as(u32, 13), rep.pos);
    try zt.eq(@as(u32, 17), rep.end_pos);
    // There is no other report and this one has no notes.
    try zt.expect(!C.vm_compile_report(vm, 1, &rep));
    try zt.expect(!rep.has_loc);
    try zt.expect(!C.vm_compile_report_note(vm, 0, 0, &rep));
    try zt.expect(!C.vm_compile_report_note(vm, 1, 0, &rep));

    // Columns count bytes: `한글` is 6 bytes.
    C.vm_reset(vm);
    try zt.eq(C.ErrorCompile, C.vm_eval(vm, "x := '한글' + nope", &res));
    try zt.expect(C.vm_compile_report(vm, 0, &rep));
    try zt.eq(@as(u32, 16), rep.col);
    try zt.eq(@as(u32, 20), rep.end_col);
    try zt.eq(@as(u32, 16), rep.pos);
    try zt.eq(@as(u32, 20), rep.end_pos);

    // A node that continues on later lines ends on its last line. `CLCompileError.len` stops at the first.
    // A context note carries its message and the place it points to.
    C.vm_reset(vm);
    const dup_src = "type A:\n  a int\n\ntype A:\n  b int\n";
    try zt.eq(C.ErrorCompile, C.vm_eval(vm, dup_src, &res));
    try zt.expect(C.vm_compile_report(vm, 0, &rep));
    try zt.eqStr("`A` has already been declared as a `type`.", C.from_bytes(rep.msg));
    try zt.eq(@as(u32, 3), rep.line);
    try zt.eq(@as(u32, 0), rep.col);
    try zt.eq(@as(u32, 4), rep.end_line);
    try zt.eq(@as(u32, 7), rep.end_col);
    try zt.eqStr("type A:\n  b int", dup_src[rep.pos..rep.end_pos]);
    try zt.expect(C.vm_compile_report_note(vm, 0, 0, &rep));
    try zt.eq(C.ReportNote, rep.kind);
    try zt.eqStr("First declared at:", C.from_bytes(rep.msg));
    try zt.eqStr("eval", C.from_bytes(rep.uri));
    try zt.expect(rep.has_loc);
    try zt.eq(@as(u32, 0), rep.line);
    try zt.eq(@as(u32, 0), rep.col);
    try zt.eq(@as(u32, 1), rep.end_line);
    try zt.eqStr("type A:\n  a int", dup_src[rep.pos..rep.end_pos]);
    try zt.expect(!C.vm_compile_report_note(vm, 0, 1, &rep));
    try zt.eq(@as(usize, 0), rep.msg.len);

    // An error inside a template has the call that expanded it as a note without a message.
    C.vm_reset(vm);
    const tmpl_src = "type Foo[T Any]:\n  a T.nope\n\nfn main():\n  f := Foo[int]{a: 1}\n";
    try zt.eq(C.ErrorCompile, C.vm_eval(vm, tmpl_src, &res));
    try zt.expect(C.vm_compile_report(vm, 0, &rep));
    try zt.eqStr("Cannot find the symbol `nope` in `int`.", C.from_bytes(rep.msg));
    try zt.eq(@as(u32, 1), rep.line);
    try zt.eqStr("nope", tmpl_src[rep.pos..rep.end_pos]);
    try zt.expect(C.vm_compile_report_note(vm, 0, 0, &rep));
    try zt.eq(C.ReportNote, rep.kind);
    try zt.eq(@as(usize, 0), rep.msg.len);
    try zt.eq(@as(u32, 4), rep.line);
    try zt.eq(@as(u32, 7), rep.col);
    try zt.eqStr("Foo[int]", tmpl_src[rep.pos..rep.end_pos]);
    try zt.expect(!C.vm_compile_report_note(vm, 0, 1, &rep));

    // A parse error and a token error report a position. The range is the code point there.
    C.vm_reset(vm);
    try zt.eq(C.ErrorCompile, C.vm_eval(vm, "a := 'abc", &res));
    try zt.expect(C.vm_compile_report(vm, 0, &rep));
    try zt.eq(C.ReportTokenError, rep.kind);
    try zt.eq(@as(u32, 0), rep.line);
    try zt.eq(@as(u32, 6), rep.col);
    try zt.eq(@as(u32, 0), rep.end_line);
    try zt.eq(@as(u32, 7), rep.end_col);
    try zt.eq(@as(u32, 6), rep.pos);
    try zt.eq(@as(u32, 7), rep.end_pos);

    // At the end of the source the range is empty.
    C.vm_reset(vm);
    try zt.eq(C.ErrorCompile, C.vm_eval(vm, "a := 1\nb := a +\n", &res));
    try zt.expect(C.vm_compile_report(vm, 0, &rep));
    try zt.eq(C.ReportParseError, rep.kind);
    try zt.expect(rep.has_loc);
    try zt.eq(@as(u32, 2), rep.line);
    try zt.eq(@as(u32, 0), rep.col);
    try zt.eq(@as(u32, 2), rep.end_line);
    try zt.eq(@as(u32, 0), rep.end_col);
    try zt.eq(@as(u32, 16), rep.pos);
    try zt.eq(@as(u32, 16), rep.end_pos);

    // `cl_vm_validate` records its error the same way.
    C.vm_reset(vm);
    try zt.eq(C.ErrorCompile, C.vm_validate(vm, "print(nope)"));
    try zt.eq(@as(usize, 1), C.vm_compile_report_count(vm));
    try zt.expect(C.vm_compile_report(vm, 0, &rep));
    try zt.eq(@as(u32, 6), rep.pos);
    try zt.eq(@as(u32, 10), rep.end_pos);

    // An error that does not belong to a source has no location.
    C.vm_reset(vm);
    var config = C.defaultEvalConfig();
    config.backend = C.BackendJIT;
    try zt.eq(C.ErrorCompile, C.vm_evalx(vm, "main", "a := 1", config, &res));
    try zt.expect(C.vm_compile_report(vm, 0, &rep));
    try zt.eq(@as(usize, 0), rep.uri.len);
    try zt.expect(!rep.has_loc);

    // The reports are those of the last compile.
    C.vm_reset(vm);
    try zt.eq(C.ErrorCompile, C.vm_eval(vm, "print(nope)", &res));
    try zt.eq(C.ErrorPanic, C.vm_eval(vm, "panic('boom')", &res));
    try zt.eq(@as(usize, 0), C.vm_compile_report_count(vm));
    try zt.expect(!C.vm_compile_report(vm, 0, &rep));
    try zt.eq(C.Success, C.vm_eval(vm, "a := 1", &res));
    try zt.eq(@as(usize, 0), C.vm_compile_report_count(vm));
}

test "A compile-time call with a string argument does not end the host." {
    // `#print('x')` ended the process with `panic: Unsupported: .eval_ref`, and a generic function evaluated
    // with a string freed the string twice (F-112). A host that only compiles, like the language server, died too.
    const vm = C.vm_init();
    defer C.vm_deinit(vm);

    var res: C.EvalResult = undefined;
    var err: C.CompileError = undefined;

    try zt.eq(C.ErrorCompile, C.vm_eval(vm, "#print('hello')\nprint(1)", &res));
    try zt.expect(C.vm_compile_error(vm, &err));
    try zt.eqStr("`type.info` does not support the type `EvalStr`.", C.from_bytes(err.msg));

    C.vm_reset(vm);
    try zt.eq(C.ErrorCompile, C.vm_validate(vm, "#print('hello')"));

    // The callee owns the argument, also when it passes it on and when it fails.
    C.vm_reset(vm);
    try zt.eq(C.Success, C.vm_eval(vm,
        \\fn g(x %T) -> int:
        \\    return 2
        \\fn f(x %T) -> int:
        \\    return g(x)
        \\#a := f('abc')
    , &res));

    C.vm_reset(vm);
    try zt.eq(C.ErrorCompile, C.vm_eval(vm,
        \\fn f(x %T) -> int:
        \\    return nope
        \\#a := f('abc')
    , &res));
    try zt.expect(C.vm_compile_error(vm, &err));
    try zt.eqStr("Cannot find the symbol `nope`.", C.from_bytes(err.msg));
}

const ExpectedReport = struct { line: u32, msg: []const u8 };

fn expectReports(vm: anytype, expected: []const ExpectedReport) !void {
    var rep: C.Report = undefined;
    for (expected, 0..) |exp, i| {
        try zt.expect(C.vm_compile_report(vm, i, &rep));
        try zt.eq(C.ReportCompileError, rep.kind);
        try zt.eqStr(exp.msg, C.from_bytes(rep.msg));
        try zt.eq(exp.line, rep.line);
    }
    try zt.eq(expected.len, C.vm_compile_report_count(vm));
}

test "With error recovery every body reports its errors." {
    // docs/specs/2026-11-12-lsp-design.md, P2.
    const vm = C.vm_init();
    defer C.vm_deinit(vm);

    var res: C.EvalResult = undefined;
    var rep: C.Report = undefined;
    var err: C.CompileError = undefined;

    const src =
        \\fn a() -> int:
        \\    return nope1
        \\
        \\fn b() -> int:
        \\    x := 1
        \\    if x == 1:
        \\        return nope2
        \\    return nope2b
        \\
        \\type T:
        \\    v int
        \\
        \\fn (&T) m() -> int:
        \\    f := fn(y int) -> int:
        \\        return y + self.zz
        \\    return f(1)
        \\
        \\fn ok() -> int:
        \\    return 1
        \\
        \\print(a() + nope3)
        \\print(nope4)
    ;

    // Off by default: the compile ends at the first error, which is in the main block.
    try zt.eq(C.ErrorCompile, C.vm_eval(vm, src, &res));
    try zt.eq(@as(usize, 1), C.vm_compile_report_count(vm));
    try zt.expect(C.vm_compile_report(vm, 0, &rep));
    try zt.eqStr("Undeclared variable `nope3`.", C.from_bytes(rep.msg));

    // On: the main block and then each function report their errors. A body is checked again without the
    // statement that failed, so `nope4` and `nope2b` are reported too. The setting is kept across a reset.
    C.vm_set_error_recovery(vm, true);
    C.vm_reset(vm);
    try zt.eq(C.ErrorCompile, C.vm_eval(vm, src, &res));
    const expected = [_]ExpectedReport{
        .{ .line = 20, .msg = "Undeclared variable `nope3`." },
        .{ .line = 21, .msg = "Undeclared variable `nope4`." },
        .{ .line = 1, .msg = "Undeclared variable `nope1`." },
        .{ .line = 6, .msg = "Undeclared variable `nope2`." },
        .{ .line = 7, .msg = "Undeclared variable `nope2b`." },
        .{ .line = 14, .msg = "Field `zz` does not exist in `T`." },
    };
    try expectReports(vm, &expected);
    // The summary and `cl_vm_compile_error` describe the first one.
    try zt.expect(C.vm_compile_error(vm, &err));
    try zt.eqStr("Undeclared variable `nope3`.", C.from_bytes(err.msg));

    // Nothing ran, and the next compile starts clean.
    try zt.eq(C.Success, C.vm_eval(vm, "fn main() -> int:\n    return 7", &res));
    try zt.eq(@as(i64, 7), @as(*i64, @ptrCast(@alignCast(res.res))).*);
    try zt.eq(@as(usize, 0), C.vm_compile_report_count(vm));

    // A failed declaration ends its block: the uses of its name after it are not reported as undeclared.
    // A skipped `return` is not reported as a missing one. Errors in other blocks of the body are still reported.
    C.vm_reset(vm);
    try zt.eq(C.ErrorCompile, C.vm_eval(vm,
        \\fn f(n int) -> int:
        \\    x := nope1
        \\    print(x)
        \\    return x
        \\
        \\fn g(n int) -> int:
        \\    if n > 0:
        \\        y := nope2
        \\        print(y)
        \\    else:
        \\        print(nope3)
        \\    print(nope4 + n)
        \\    return nope5
        \\
        \\a := nope6
        \\print(a)
    , &res));
    try expectReports(vm, &.{
        .{ .line = 14, .msg = "Undeclared variable `nope6`." },
        .{ .line = 1, .msg = "Undeclared variable `nope1`." },
        .{ .line = 7, .msg = "Undeclared variable `nope2`." },
        .{ .line = 10, .msg = "Undeclared variable `nope3`." },
        .{ .line = 11, .msg = "Undeclared variable `nope4`." },
        .{ .line = 12, .msg = "Undeclared variable `nope5`." },
    });

    // The body of a function template is checked per instance. Its error is reported once.
    C.vm_reset(vm);
    try zt.eq(C.ErrorCompile, C.vm_eval(vm,
        \\fn add(%T type, a T, b T) -> T:
        \\    print(nope1)
        \\    return a + b
        \\print(nope2)
        \\print(add(int, 1, 2))
        \\print(add(float, 1.0, 2.0))
    , &res));
    try expectReports(vm, &.{
        .{ .line = 3, .msg = "Undeclared variable `nope2`." },
        .{ .line = 1, .msg = "Undeclared variable `nope1`." },
    });

    // `cl_vm_validate` recovers the same way.
    C.vm_reset(vm);
    try zt.eq(C.ErrorCompile, C.vm_validate(vm, "fn a() -> int:\n    return nope1\nfn b() -> int:\n    return nope2"));
    try zt.eq(@as(usize, 2), C.vm_compile_report_count(vm));

    // A source with a syntax error is not checked further: only the syntax errors are reported.
    C.vm_reset(vm);
    try zt.eq(C.ErrorCompile, C.vm_eval(vm, "fn a() -> int:\n    return nope1\nfn b( -> int:\n    return nope2", &res));
    try zt.eq(@as(usize, 1), C.vm_compile_report_count(vm));
    try zt.expect(C.vm_compile_report(vm, 0, &rep));
    try zt.eq(C.ReportParseError, rep.kind);

    // Every syntax error is reported. The statement with the error is skipped with the lines indented under it,
    // and parsing goes on at the next line of the same body or of a body around it.
    const syntax_src =
        \\fn a() -> int:
        \\    return nope1
        \\fn b( -> int:
        \\    return 1
        \\x := )
        \\fn c():
        \\    y := 1 + ]
        \\    z := 3
        \\    if z ==:
        \\        pass
        \\w := 4
        \\    v := 5
        \\print(w)
    ;
    C.vm_reset(vm);
    try zt.eq(C.ErrorCompile, C.vm_eval(vm, syntax_src, &res));
    const syntax_lines = [_]u32{ 2, 4, 6, 8, 11 };
    try zt.eq(syntax_lines.len, C.vm_compile_report_count(vm));
    for (syntax_lines, 0..) |line, i| {
        try zt.expect(C.vm_compile_report(vm, i, &rep));
        try zt.eq(C.ReportParseError, rep.kind);
        try zt.eq(line, rep.line);
    }
    // Without recovery the first one ends the compile.
    C.vm_set_error_recovery(vm, false);
    C.vm_reset(vm);
    try zt.eq(C.ErrorCompile, C.vm_eval(vm, syntax_src, &res));
    try zt.eq(@as(usize, 1), C.vm_compile_report_count(vm));
}

test "With error recovery every declaration reports its error." {
    // docs/specs/2026-11-12-lsp-design.md, section 17.
    const vm = C.vm_init();
    defer C.vm_deinit(vm);
    C.vm_set_error_recovery(vm, true);

    var res: C.EvalResult = undefined;

    // Signatures, fields and the types of globals and consts. With an error in a declaration no body is checked.
    const src =
        \\fn a(x Nope1) -> int:
        \\    return 1
        \\
        \\fn b() -> Nope2:
        \\    return nope_body
        \\
        \\type T:
        \\    v Nope3
        \\
        \\global g Nope4 = 1
        \\const C Nope5 = 1
        \\type Al = Nope6
        \\
        \\fn ok() -> int:
        \\    return 1
        \\print(nope_main)
    ;
    try zt.eq(C.ErrorCompile, C.vm_eval(vm, src, &res));
    try expectReports(vm, &.{
        .{ .line = 7, .msg = "Cannot find the symbol `Nope3`." },
        .{ .line = 9, .msg = "Cannot find the symbol `Nope4`." },
        .{ .line = 10, .msg = "Cannot find the symbol `Nope5`." },
        .{ .line = 11, .msg = "Cannot find the symbol `Nope6`." },
        .{ .line = 0, .msg = "Cannot find the symbol `Nope1`." },
        .{ .line = 3, .msg = "Cannot find the symbol `Nope2`." },
    });

    // Without recovery the first one ends the compile.
    C.vm_set_error_recovery(vm, false);
    C.vm_reset(vm);
    try zt.eq(C.ErrorCompile, C.vm_eval(vm, src, &res));
    try zt.eq(@as(usize, 1), C.vm_compile_report_count(vm));
    C.vm_set_error_recovery(vm, true);

    // A declaration that refers to a failed declaration fails without a report of its own, in either order. No false
    // circular dependency is reported. `f` takes the failed type and its body is not checked.
    for ([_][]const u8{
        "type A:\n    x Nope\ntype B:\n    a A\nfn f(a A) -> int:\n    return a.x\nprint(f(A{x: 1}))",
        "type B:\n    a A\ntype A:\n    x Nope\nfn f(a A) -> int:\n    return a.x\nprint(f(A{x: 1}))",
    }, [_]u32{ 1, 3 }) |cascade_src, line| {
        C.vm_reset(vm);
        try zt.eq(C.ErrorCompile, C.vm_eval(vm, cascade_src, &res));
        try expectReports(vm, &.{.{ .line = line, .msg = "Cannot find the symbol `Nope`." }});
    }

    // A choice with a duplicate case: its tag enum has the same cases and is not reported again.
    C.vm_reset(vm);
    try zt.eq(C.ErrorCompile, C.vm_eval(vm, "type Shape enum:\n    case circle float\n    case circle int", &res));
    try expectReports(vm, &.{.{ .line = 2, .msg = "`circle` has already been declared as a `choice_case`." }});

    // A true cycle is reported once.
    C.vm_reset(vm);
    try zt.eq(C.ErrorCompile, C.vm_eval(vm, "type A:\n    b B\ntype B:\n    a A\nfn bad() -> Nope:\n    return 1", &res));
    try expectReports(vm, &.{
        .{ .line = 3, .msg = "A struct cannot contain itself, directly or through its fields." },
        .{ .line = 4, .msg = "Cannot find the symbol `Nope`." },
    });

    // A trait method and a method of a type.
    C.vm_reset(vm);
    try zt.eq(C.ErrorCompile, C.vm_eval(vm,
        \\type Tr trait:
        \\    fn m() -> Nope1
        \\
        \\type S:
        \\    v int
        \\
        \\fn (&S) n(x Nope2) -> int:
        \\    return 1
    , &res));
    try expectReports(vm, &.{
        .{ .line = 1, .msg = "Cannot find the symbol `Nope1`." },
        .{ .line = 6, .msg = "Cannot find the symbol `Nope2`." },
    });

    // An error in a top level compile-time statement still ends the compile.
    C.vm_reset(vm);
    try zt.eq(C.ErrorCompile, C.vm_eval(vm, "#if nope_ct:\n    pass\nfn a(x Nope) -> int:\n    return 1", &res));
    try zt.eq(@as(usize, 1), C.vm_compile_report_count(vm));

    // The reports stop at the cap.
    var buf: std.ArrayListUnmanaged(u8) = .empty;
    defer buf.deinit(zt.alloc);
    for (0..150) |i| {
        try buf.print(zt.alloc, "fn f{}(x Nope{}) -> int:\n    return 1\n", .{ i, i });
    }
    C.vm_reset(vm);
    try zt.eq(C.ErrorCompile, C.vm_eval(vm, buf.items, &res));
    try zt.eq(@as(usize, 100), C.vm_compile_report_count(vm));

    // Nothing ran, and the next compile starts clean.
    C.vm_reset(vm);
    try zt.eq(C.Success, C.vm_eval(vm, "fn main() -> int:\n    return 7", &res));
    try zt.eq(@as(usize, 0), C.vm_compile_report_count(vm));
}

test "With error recovery a body that failed leaves no borrow loan to the next pass." {
    const vm = C.vm_init();
    defer C.vm_deinit(vm);
    C.vm_set_error_recovery(vm, true);

    var res: C.EvalResult = undefined;
    var rep: C.Report = undefined;

    // `h` borrows from `p` and from `y`, and the borrow of `y` is a loan. The `return` fails and the body is checked
    // again without it. The loan of the first pass used to stay, and the end of `h` in the second pass took it for
    // its own. The count of the borrows of `y` then went below zero (a panic in a safe build).
    try zt.eq(C.ErrorCompile, C.vm_eval(vm,
        \\type H:
        \\    a &int
        \\    b &int
        \\
        \\fn pick(scope p &int) -> scope &int:
        \\    y := 5
        \\    h := H{a: p, b: &y}
        \\    return h.b
        \\
        \\fn next(scope p &int) -> scope &int:
        \\    z := 6
        \\    h := H{a: p, b: &z}
        \\    k := H{a: &z, b: p}
        \\    return k.a
        \\
        \\x := 1
        \\print(pick(&x).*)
    , &res));
    try zt.eq(@as(usize, 2), C.vm_compile_report_count(vm));
    try zt.expect(C.vm_compile_report(vm, 0, &rep));
    try zt.eqStr("The returned borrow must point to what the `scope` parameter `p` borrows.", C.from_bytes(rep.msg));
    try zt.expect(C.vm_compile_report(vm, 1, &rep));
    try zt.eqStr("The returned borrow must point to what the `scope` parameter `p` borrows.", C.from_bytes(rep.msg));

    // The same VM checks a source without errors afterwards.
    C.vm_reset(vm);
    try zt.eq(C.Success, C.vm_eval(vm, "fn main() -> int:\n    return 7", &res));
    try zt.eq(@as(usize, 0), C.vm_compile_report_count(vm));
}

test "With error recovery the methods of a type that failed to resolve are not checked." {
    const vm = C.vm_init();
    defer C.vm_deinit(vm);
    C.vm_set_error_recovery(vm, true);

    var res: C.EvalResult = undefined;
    var rep: C.Report = undefined;

    // `[]Array[int]` fails when it is resolved, because a slice copies its elements. Its methods in `core` used to
    // be checked all the same, against types that only they ask for and that were never resolved. That gave one
    // more error from inside `core`, and a read of a number of fields that was never set.
    try zt.eq(C.ErrorCompile, C.vm_eval(vm,
        \\xs := []Array[int]{}
        \\
        \\fn other() -> int:
        \\    return nope
    , &res));
    try zt.eq(@as(usize, 2), C.vm_compile_report_count(vm));
    try zt.expect(C.vm_compile_report(vm, 0, &rep));
    try zt.eqStr("A slice `[]Array[int]` copies its elements, so the element type `Array[int]` cannot be `NoCopy`. Use `Array[Array[int]]`, which moves them.", C.from_bytes(rep.msg));
    try zt.expect(C.vm_compile_report(vm, 1, &rep));
    try zt.eqStr("Undeclared variable `nope`.", C.from_bytes(rep.msg));

    C.vm_reset(vm);
    try zt.eq(C.Success, C.vm_eval(vm, "fn main() -> int:\n    return 7", &res));
    try zt.eq(@as(usize, 0), C.vm_compile_report_count(vm));
}

test "With error recovery the traits of a struct that failed to resolve are not read." {
    const vm = C.vm_init();
    defer C.vm_deinit(vm);
    C.vm_set_error_recovery(vm, true);

    var res: C.EvalResult = undefined;
    var rep: C.Report = undefined;

    // `I` fails at its trait and `K` at a field, so neither has a list of traits. `Wrap[I]` and `Wrap[K]` ask
    // whether `I` and `K` implement `Num`, which used to read that list (a segmentation fault).
    try zt.eq(C.ErrorCompile, C.vm_eval(vm,
        \\type Num trait:
        \\    fn val() -> int
        \\
        \\type I:
        \\    with Nope
        \\    v int
        \\
        \\type K:
        \\    with Num
        \\    v nope
        \\
        \\type Wrap[T Num]:
        \\    inner T
        \\
        \\fn wrap_i(x int) -> Wrap[I]:
        \\    return Wrap[I]{inner: I{v: x}}
        \\
        \\fn wrap_k(x int) -> Wrap[K]:
        \\    return Wrap[K]{inner: K{v: x}}
    , &res));
    try zt.eq(@as(usize, 2), C.vm_compile_report_count(vm));
    try zt.expect(C.vm_compile_report(vm, 0, &rep));
    try zt.eqStr("Cannot find the symbol `Nope`.", C.from_bytes(rep.msg));
    try zt.expect(C.vm_compile_report(vm, 1, &rep));
    try zt.eqStr("Cannot find the symbol `nope`.", C.from_bytes(rep.msg));

    C.vm_reset(vm);
    try zt.eq(C.Success, C.vm_eval(vm, "fn main() -> int:\n    return 7", &res));
    try zt.eq(@as(usize, 0), C.vm_compile_report_count(vm));
}

test "With error recovery a template that failed to expand is reported once." {
    const vm = C.vm_init();
    defer C.vm_deinit(vm);
    C.vm_set_error_recovery(vm, true);

    var res: C.EvalResult = undefined;
    var rep: C.Report = undefined;

    // `Foo[int]` fails in `a`. `b` asks for the same instance. The check of `b` stops without a second report and
    // does not use the instance that was left half resolved. `c` expands another instance, which has its own error.
    try zt.eq(C.ErrorCompile, C.vm_eval(vm,
        \\type Foo[T Any]:
        \\    a T.nope
        \\
        \\fn a():
        \\    f := Foo[int]{a: 1}
        \\
        \\fn b():
        \\    g := Foo[int]{a: 2}
        \\
        \\fn c():
        \\    h := Foo[str]{a: 2}
    , &res));
    try zt.eq(@as(usize, 2), C.vm_compile_report_count(vm));
    try zt.expect(C.vm_compile_report(vm, 0, &rep));
    try zt.eqStr("Cannot find the symbol `nope` in `int`.", C.from_bytes(rep.msg));
    try zt.expect(C.vm_compile_report_note(vm, 0, 0, &rep));
    try zt.eq(@as(u32, 4), rep.line);
    try zt.expect(C.vm_compile_report(vm, 1, &rep));
    try zt.eqStr("Cannot find the symbol `nope` in `str`.", C.from_bytes(rep.msg));
    try zt.expect(C.vm_compile_report_note(vm, 1, 0, &rep));
    try zt.eq(@as(u32, 10), rep.line);

    // The body of a function template is checked as a body of its own for each instance.
    C.vm_reset(vm);
    try zt.eq(C.ErrorCompile, C.vm_eval(vm,
        \\fn id[T Any](x T) -> T:
        \\    return x.nope
        \\
        \\fn a() -> int:
        \\    return id[int](1)
        \\
        \\fn b() -> float:
        \\    return id[float](1.0) + nope2
    , &res));
    try zt.eq(@as(usize, 3), C.vm_compile_report_count(vm));
    try zt.expect(C.vm_compile_report(vm, 0, &rep));
    try zt.eqStr("Undeclared variable `nope2`.", C.from_bytes(rep.msg));
    try zt.expect(C.vm_compile_report(vm, 1, &rep));
    try zt.eqStr("Field `nope` does not exist in `int`.", C.from_bytes(rep.msg));
    try zt.expect(C.vm_compile_report(vm, 2, &rep));
    try zt.eqStr("Field `nope` does not exist in `float`.", C.from_bytes(rep.msg));

    // An instance whose signature does not resolve has no body to check. This used to abort the compiler.
    C.vm_reset(vm);
    try zt.eq(C.ErrorCompile, C.vm_eval(vm,
        \\type Shape trait:
        \\    fn area() -> float
        \\fn hash[K Any](key K) -> int:
        \\    return 1
        \\x := hash[Shape]
    , &res));
    try zt.eq(@as(usize, 1), C.vm_compile_report_count(vm));
    try zt.expect(C.vm_compile_report(vm, 0, &rep));
    try zt.eqStr("Expected the type of a value for the parameter. `Shape` is a trait.", C.from_bytes(rep.msg));
}

test "cl_vm_symbol_at describes the names of the main source." {
    // docs/specs/2026-11-12-lsp-design.md, P3.
    const vm = C.vm_init();
    defer C.vm_deinit(vm);

    const src =
        \\use math
        \\
        \\type Vec2:
        \\    x float
        \\    y float
        \\
        \\fn (&Vec2) len() -> float:
        \\    return math.sqrt(self.x * self.x + self.y * self.y)
        \\
        \\type Color enum:
        \\    case red
        \\    case green
        \\
        \\const limit = 10
        \\
        \\fn add(a int, b int) -> int:
        \\    total := a + b
        \\    return total + limit
        \\
        \\v := Vec2{x: 1.0, y: 2.0}
        \\n := add(1, 2)
        \\c := Color.green
        \\print(v.len() + float(n))
        \\s := 'abc'
        \\print(s.len())
    ;
    const S = struct {
        /// Asks at the `nth` occurrence of `needle` and checks the range, the description and the declaration.
        fn expect(vm_: *C.VM, src_: []const u8, needle: []const u8, nth: usize, detail: []const u8, def: ?[]const u8) !void {
            var pos: usize = 0;
            var n: usize = 0;
            while (true) : (n += 1) {
                pos = std.mem.findPos(u8, src_, pos, needle).?;
                if (n == nth) break;
                pos += 1;
            }
            var info: C.SymbolInfo = undefined;
            try zt.expect(C.vm_symbol_at(vm_, @intCast(pos), &info));
            // `needle` starts with the name and can go on to tell one occurrence from another.
            try zt.eq(@as(u32, @intCast(pos)), info.pos);
            try zt.expect(std.mem.startsWith(u8, needle, src_[info.pos..info.end_pos]));
            try zt.eqStr(detail, C.from_bytes(info.detail));
            if (def) |text| {
                try zt.expect(info.has_def);
                try zt.eqStr("main", C.from_bytes(info.def_uri));
                try zt.eqStr(text, src_[info.def_pos..info.def_end_pos]);
            }
            // The position right after the name finds it too.
            var after: C.SymbolInfo = undefined;
            try zt.expect(C.vm_symbol_at(vm_, info.end_pos, &after));
            try zt.eq(info.pos, after.pos);
        }
    };

    var config = C.defaultCompileConfig();
    config.skip_codegen = true;
    var info: C.SymbolInfo = undefined;

    // Off by default: nothing is recorded.
    try zt.eq(C.Success, C.vm_compile(vm, "main", src, config));
    try zt.expect(!C.vm_symbol_at(vm, 5, &info));
    try zt.eq(@as(usize, 0), info.detail.len);

    C.vm_set_symbol_info(vm, true);
    try zt.eq(C.Success, C.vm_compile(vm, "main", src, config));

    // A local, at its declaration and at a use. Its type is the one that was inferred.
    try S.expect(vm, src, "total", 0, "total int", "total");
    try S.expect(vm, src, "total", 1, "total int", "total");
    try S.expect(vm, src, "v", 0, "v Vec2", "v");
    // A parameter.
    try S.expect(vm, src, "a + b", 0, "a int", "a");
    try S.expect(vm, src, "self", 0, "self &Vec2", null);
    // A field is declared by its name in the type.
    try S.expect(vm, src, "x *", 0, "x float", "x");
    // Functions, methods, types, constants: the first line of the declaration.
    try S.expect(vm, src, "add(1", 0, "fn add(a int, b int) -> int", "fn add(a int, b int) -> int:\n    total := a + b\n    return total + limit");
    try S.expect(vm, src, "len()", 1, "fn (&Vec2) len() -> float", null);
    try S.expect(vm, src, "Vec2{", 0, "type Vec2", "type Vec2:\n    x float\n    y float");
    try S.expect(vm, src, "limit", 1, "const limit = 10", "const limit = 10");
    try S.expect(vm, src, "Color.", 0, "type Color enum", null);
    try S.expect(vm, src, "green", 1, "case Color.green", null);

    // A name from a module is declared in that module. Attributes are not part of the description.
    var pos: u32 = @intCast(std.mem.find(u8, src, "sqrt").?);
    try zt.expect(C.vm_symbol_at(vm, pos, &info));
    try zt.eqStr("fn sqrt(a float) -> float", C.from_bytes(info.detail));
    try zt.expect(info.has_def);
    try zt.eqStr("math", C.from_bytes(info.def_uri));
    pos = @intCast(std.mem.find(u8, src, "math.").?);
    try zt.expect(C.vm_symbol_at(vm, pos, &info));
    try zt.eqStr("module math", C.from_bytes(info.detail));
    pos = @intCast(std.mem.find(u8, src, "s.len()").? + 2);
    try zt.expect(C.vm_symbol_at(vm, pos, &info));
    try zt.eqStr("fn (&str) len() -> int", C.from_bytes(info.detail));
    try zt.eqStr("core", C.from_bytes(info.def_uri));

    // Any other expression has its type. The smallest expression at the position is taken.
    pos = @intCast(std.mem.find(u8, src, "1.0").?);
    try zt.expect(C.vm_symbol_at(vm, pos, &info));
    try zt.eqStr("1.0", src[info.pos..info.end_pos]);
    try zt.eqStr("float", C.from_bytes(info.detail));
    try zt.expect(!info.has_def);
    pos = @intCast(std.mem.find(u8, src, "+ limit").?);
    try zt.expect(C.vm_symbol_at(vm, pos, &info));
    try zt.eqStr("total + limit", src[info.pos..info.end_pos]);
    try zt.eqStr("int", C.from_bytes(info.detail));

    // Nothing at a keyword or past the end.
    try zt.expect(!C.vm_symbol_at(vm, 0, &info));
    try zt.expect(!C.vm_symbol_at(vm, @intCast(src.len + 10), &info));

    // A compile that fails keeps what was resolved before the error.
    const bad = "fn add(a int, b int) -> int:\n    return a + b\nn := add(1, 2)\nprint(n + nope)";
    try zt.eq(C.ErrorCompile, C.vm_compile(vm, "main", bad, config));
    pos = @intCast(std.mem.find(u8, bad, "add(1").?);
    try zt.expect(C.vm_symbol_at(vm, pos, &info));
    try zt.eqStr("fn add(a int, b int) -> int", C.from_bytes(info.detail));
    pos = @intCast(std.mem.find(u8, bad, "nope").?);
    try zt.expect(!C.vm_symbol_at(vm, pos, &info));

    // The references are those of the last compile.
    try zt.eq(C.Success, C.vm_compile(vm, "main", "a := 1", config));
    try zt.expect(C.vm_symbol_at(vm, 0, &info));
    try zt.eqStr("a int", C.from_bytes(info.detail));
    try zt.expect(!C.vm_symbol_at(vm, 40, &info));
}

test "cl_vm_symbol_at finds nothing in the comments of a long source." {
    // A list literal and a string method evaluate templates of `core` in the main chunk. The positions of their
    // nodes are positions in `core`. In a main source as long as `core` they used to fall on the comments.
    const vm = C.vm_init();
    defer C.vm_deinit(vm);
    C.vm_set_symbol_info(vm, true);

    var buf: std.ArrayListUnmanaged(u8) = .empty;
    defer buf.deinit(std.testing.allocator);
    for (0..4000) |_| try buf.appendSlice(std.testing.allocator, "-- padding ...................................................\n");
    const code_start = buf.items.len;
    try buf.appendSlice(std.testing.allocator, "xs := []int{1, 2}\nprint(xs[0])\ns := 'abc'\nprint(s.len())\n");

    var config = C.defaultCompileConfig();
    config.skip_codegen = true;
    try zt.eq(C.Success, C.vm_compile(vm, "main", buf.items, config));
    var info: C.SymbolInfo = undefined;
    var pos: u32 = 0;
    while (pos < code_start) : (pos += 1) {
        if (C.vm_symbol_at(vm, pos, &info)) {
            std.debug.print("A symbol at {}: {s}\n", .{ pos, C.from_bytes(info.detail) });
            return error.TestUnexpectedResult;
        }
    }
    try zt.expect(C.vm_symbol_at(vm, @intCast(code_start), &info));
    try zt.eqStr("xs []int", C.from_bytes(info.detail));
}

test "cl_vm_symbol_refs finds the places that name the same thing." {
    const vm = C.vm_init();
    defer C.vm_deinit(vm);
    C.vm_set_symbol_info(vm, true);

    const src =
        \\type Vec2:
        \\    x float
        \\    y float
        \\
        \\fn (&Vec2) sum() -> float:
        \\    return self.x + self.y + self.x
        \\
        \\fn add(a int, b int) -> int:
        \\    total := a + b
        \\    if total > 0:
        \\        total := a
        \\        return total
        \\    return total + a
        \\
        \\fn id[T Any](x T) -> T:
        \\    return x
        \\
        \\v := Vec2{x: 1.0, y: 2.0}
        \\print(v.sum() + float(add(1, 2)))
        \\print(add(id[int](3), 4))
        \\print(id[float](1.5))
    ;
    const S = struct {
        /// Asks at the `nth` occurrence of `needle` and checks that the ranges start at the occurrences of `needle`
        /// listed in `expected`. Offsets are compared, because the texts of the lines are not useful to compare.
        fn expect(vm_: *C.VM, src_: []const u8, needle: []const u8, nth: usize, expected: []const usize) !void {
            var offsets: [16]u32 = undefined;
            var n: usize = 0;
            var pos: usize = 0;
            while (std.mem.findPos(u8, src_, pos, needle)) |found| : (n += 1) {
                offsets[n] = @intCast(found);
                pos = found + 1;
            }
            var ptr: [*c]const C.Range = null;
            const len = C.vm_symbol_refs(vm_, offsets[nth], &ptr);
            try zt.eq(expected.len, len);
            for (expected, 0..) |occurrence, i| {
                try zt.eq(offsets[occurrence], ptr[i].pos);
            }
        }
    };

    var config = C.defaultCompileConfig();
    config.skip_codegen = true;
    try zt.eq(C.Success, C.vm_compile(vm, "main", src, config));

    var info: C.SymbolInfo = undefined;
    var ptr: [*c]const C.Range = null;

    // A local: its declaration and its uses, asked from any of these places. The inner `total` is another local.
    try S.expect(vm, src, "total", 0, &.{ 0, 1, 4 });
    try S.expect(vm, src, "total", 4, &.{ 0, 1, 4 });
    try S.expect(vm, src, "total", 2, &.{ 2, 3 });
    try S.expect(vm, src, "total", 3, &.{ 2, 3 });
    try zt.expect(C.vm_symbol_at(vm, @intCast(std.mem.find(u8, src, "total").?), &info));
    try zt.eq(C.SymbolLocal, info.kind);

    // A function: the name in its declaration and the calls, asked at a call.
    try S.expect(vm, src, "add(", 1, &.{ 0, 1, 2 });
    try zt.expect(C.vm_symbol_at(vm, @intCast(std.mem.find(u8, src, "add(1").?), &info));
    try zt.eq(C.SymbolDecl, info.kind);

    // A field and a method.
    // `self` is not declared in the source. Its uses in the method are still found.
    try S.expect(vm, src, "self.", 0, &.{ 0, 1, 2 });
    const field_use: u32 = @intCast(std.mem.find(u8, src, "self.x").? + 5);
    var len = C.vm_symbol_refs(vm, field_use, &ptr);
    // The declaration, two uses in the method, and the name in the initializer `Vec2{x: 1.0, ...}`.
    try zt.eq(@as(usize, 4), len);
    try zt.eqStr("x float", src[ptr[0].pos .. ptr[0].pos + 7]);
    try zt.eqStr("x + self.y", src[ptr[1].pos .. ptr[1].pos + 10]);
    try zt.eq(@as(u32, 1), ptr[0].end_pos - ptr[0].pos);
    try S.expect(vm, src, "sum()", 1, &.{ 0, 1 });

    // A type.
    try S.expect(vm, src, "Vec2", 2, &.{ 0, 1, 2 });

    // A name inside a template is checked once per instance and listed once.
    const x_use: u32 = @intCast(std.mem.find(u8, src, "return x").? + 7);
    len = C.vm_symbol_refs(vm, x_use, &ptr);
    try zt.eq(@as(usize, 2), len);
    try zt.eqStr("x T)", src[ptr[0].pos .. ptr[0].pos + 4]);
    try zt.eq(x_use, ptr[1].pos);
    try S.expect(vm, src, "id[", 1, &.{ 0, 1, 2 });

    // An expression that is not a name, and a place without anything.
    len = C.vm_symbol_refs(vm, @intCast(std.mem.find(u8, src, "1.0").?), &ptr);
    try zt.eq(@as(usize, 0), len);
    try zt.expect(ptr == null);
    try zt.eq(@as(usize, 0), C.vm_symbol_refs(vm, 0, &ptr));
    try zt.expect(C.vm_symbol_at(vm, @intCast(std.mem.find(u8, src, "1.0").?), &info));
    try zt.eq(C.SymbolExpr, info.kind);
}

test "cl_vm_members_at and cl_vm_names_at list what can be written at a place." {
    const vm = C.vm_init();
    defer C.vm_deinit(vm);
    C.vm_set_symbol_info(vm, true);

    const src =
        \\use math
        \\
        \\type Vec2:
        \\    x float
        \\    y float
        \\    -secret int
        \\
        \\fn (&Vec2) sum() -> float:
        \\    return self.x + self.y
        \\
        \\fn Vec2::zero() -> Vec2:
        \\    return Vec2{x: 0.0, y: 0.0, secret: 0}
        \\
        \\type Color enum:
        \\    case red
        \\    case green
        \\
        \\const limit = 10
        \\
        \\fn add(first int, second int) -> int:
        \\    total := first + second
        \\    if total > limit:
        \\        inner := 1
        \\        return inner
        \\    return total
        \\
        \\v := Vec2.zero()
        \\s := 'abc'
        \\print(v.x)
        \\print(math.pi)
        \\print(s)
        \\c := Color.red
    ;
    const S = struct {
        fn find(items: [*c]const C.Item, len: usize, name: []const u8) ?C.Item {
            for (items[0..len]) |item| {
                if (std.mem.eql(u8, C.from_bytes(item.name), name)) return item;
            }
            return null;
        }
        /// The offset right after the `nth` occurrence of `needle`.
        fn after(src_: []const u8, needle: []const u8, nth: usize) u32 {
            var pos: usize = 0;
            var n: usize = 0;
            while (true) : (n += 1) {
                pos = std.mem.findPos(u8, src_, pos, needle).?;
                if (n == nth) return @intCast(pos + needle.len);
                pos += 1;
            }
        }
    };

    var config = C.defaultCompileConfig();
    config.skip_codegen = true;
    try zt.eq(C.Success, C.vm_compile(vm, "main", src, config));
    var items: [*c]const C.Item = null;

    // The members of a value: its fields and methods, also the private ones of a type of the main source.
    var len = C.vm_members_at(vm, S.after(src, "print(v", 0), &items);
    try zt.eqStr("x float", C.from_bytes(S.find(items, len, "x").?.detail));
    try zt.eq(C.ItemField, S.find(items, len, "x").?.kind);
    try zt.eqStr("fn (&Vec2) sum() -> float", C.from_bytes(S.find(items, len, "sum").?.detail));
    try zt.eq(C.ItemMethod, S.find(items, len, "sum").?.kind);
    try zt.eq(C.OriginMain, S.find(items, len, "sum").?.origin);
    try zt.expect(S.find(items, len, "secret") != null);
    try zt.expect(S.find(items, len, "y") != null);
    // A function that does not take the value first is called on the type, not on a value.
    try zt.expect(S.find(items, len, "zero") == null);
    // Sorted by name.
    for (1..len) |i| {
        try zt.expect(std.mem.order(u8, C.from_bytes(items[i - 1].name), C.from_bytes(items[i].name)) == .lt);
    }

    // Through a borrow: `self` is `&Vec2`.
    len = C.vm_members_at(vm, S.after(src, "self", 0), &items);
    try zt.expect(S.find(items, len, "x") != null);
    try zt.expect(S.find(items, len, "sum") != null);

    // A builtin type has methods and no hooks or operators in the list.
    len = C.vm_members_at(vm, S.after(src, "print(s", 0), &items);
    try zt.eqStr("fn (&str) len() -> int", C.from_bytes(S.find(items, len, "len").?.detail));
    try zt.eq(C.OriginBuiltin, S.find(items, len, "len").?.origin);
    try zt.expect(S.find(items, len, "from_utf8") == null);
    for (items[0..len]) |item| {
        const name = C.from_bytes(item.name);
        try zt.expect(std.ascii.isAlphabetic(name[0]) or name[0] == '_');
    }

    // A module and a type are asked for what they declare.
    len = C.vm_members_at(vm, S.after(src, "print(math", 0), &items);
    try zt.eqStr("fn sqrt(a float) -> float", C.from_bytes(S.find(items, len, "sqrt").?.detail));
    try zt.expect(S.find(items, len, "pi") != null);
    try zt.eq(C.OriginModule, S.find(items, len, "pi").?.origin);
    len = C.vm_members_at(vm, S.after(src, ":= Color", 0), &items);
    try zt.eq(C.ItemCase, S.find(items, len, "red").?.kind);
    try zt.eqStr("case Color.green", C.from_bytes(S.find(items, len, "green").?.detail));
    len = C.vm_members_at(vm, S.after(src, ":= Vec2", 0), &items);
    try zt.eqStr("fn Vec2::zero() -> Vec2", C.from_bytes(S.find(items, len, "zero").?.detail));
    // A function of a type without a receiver is a function, one with a receiver is a method.
    try zt.eq(C.ItemFunction, S.find(items, len, "zero").?.kind);
    try zt.eq(C.ItemMethod, S.find(items, len, "sum").?.kind);

    // Nothing ends at a keyword.
    try zt.eq(@as(usize, 0), C.vm_members_at(vm, 3, &items));
    try zt.expect(items == null);

    // The names in a function: its parameters and the locals declared before the position, the declarations
    // of the source, the module it uses and the builtins. Not the locals of the main block or of later lines.
    len = C.vm_names_at(vm, S.after(src, "return inner", 0), &items);
    try zt.eqStr("first int", C.from_bytes(S.find(items, len, "first").?.detail));
    try zt.eq(C.ItemLocal, S.find(items, len, "first").?.kind);
    try zt.eqStr("total int", C.from_bytes(S.find(items, len, "total").?.detail));
    try zt.expect(S.find(items, len, "inner") != null);
    try zt.eqStr("fn add(first int, second int) -> int", C.from_bytes(S.find(items, len, "add").?.detail));
    try zt.eq(C.ItemType, S.find(items, len, "Vec2").?.kind);
    try zt.eq(C.ItemConstant, S.find(items, len, "limit").?.kind);
    try zt.eq(C.ItemModule, S.find(items, len, "math").?.kind);
    try zt.eqStr("fn print(x %T)", C.from_bytes(S.find(items, len, "print").?.detail));
    try zt.expect(S.find(items, len, "int") != null);
    try zt.eq(C.OriginLocal, S.find(items, len, "first").?.origin);
    try zt.eq(C.OriginMain, S.find(items, len, "add").?.origin);
    try zt.eq(C.OriginMain, S.find(items, len, "math").?.origin);
    try zt.eq(C.OriginBuiltin, S.find(items, len, "print").?.origin);
    try zt.expect(S.find(items, len, "v") == null);
    try zt.expect(S.find(items, len, "s") == null);
    len = C.vm_names_at(vm, S.after(src, "total := first", 0), &items);
    try zt.expect(S.find(items, len, "first") != null);
    try zt.expect(S.find(items, len, "inner") == null);

    // In the main block: its locals declared so far, not those of a function.
    len = C.vm_names_at(vm, S.after(src, "print(s", 0), &items);
    try zt.eqStr("v Vec2", C.from_bytes(S.find(items, len, "v").?.detail));
    try zt.eqStr("s str", C.from_bytes(S.find(items, len, "s").?.detail));
    try zt.expect(S.find(items, len, "c") == null);
    try zt.expect(S.find(items, len, "total") == null);
    try zt.expect(S.find(items, len, "add") != null);
}

test "Compiling again and again with one VM does not grow its memory." {
    // Every compile left about 14 compile-time objects that nothing owned. A reset kept the pages of that heap,
    // so a host that checks sources with one VM (the language server) grew without bound (F-114).
    var da: std.heap.DebugAllocator(.{ .enable_memory_limit = true, .stack_trace_frames = 0 }) = .init;
    defer _ = da.deinit();
    const vm = C.vm_initx(da.allocator());
    defer C.vm_deinit(vm);
    const cvm: *cy.VM = @ptrCast(@alignCast(vm));

    var config = C.defaultCompileConfig();
    config.skip_codegen = true;
    // The template has a string parameter: its instance owns a compile-time object, which the syms release.
    const src = "type Foo[T Any]:\n    a T\ntype Tag[const S EvalStr]:\n    v int\nfn a() -> int:\n    f := Foo[int]{a: 1}\n    t := Tag['x']{v: 2}\n    return f.a + t.v\nprint(a())\n";
    const bad = "fn a() -> int:\n    return nope\nprint(a() + 'x')\n";

    try zt.eq(C.Success, C.vm_compile(vm, "main", src, config));
    C.vm_reset(vm);
    // Error recovery checks every body of the builtin modules, which a plain compile leaves until they are reached
    // (`Compiler.needsBody`). Its buffers, kept across a reset, are larger: take them in before the base.
    C.vm_set_error_recovery(vm, true);
    try zt.eq(C.Success, C.vm_compile(vm, "main", src, config));
    C.vm_set_error_recovery(vm, false);
    C.vm_reset(vm);
    const base = da.total_requested_bytes;
    try zt.eq(@as(usize, 0), cvm.compiler.heap.count_objects());

    var i: usize = 0;
    while (i < 40) : (i += 1) {
        // Sources that compile and sources that do not, also with the options of the language server.
        C.vm_set_error_recovery(vm, i % 4 >= 2);
        C.vm_set_symbol_info(vm, i % 4 >= 2);
        if (i % 2 == 0) {
            try zt.eq(C.Success, C.vm_compile(vm, "main", src, config));
        } else {
            try zt.eq(C.ErrorCompile, C.vm_compile(vm, "main", bad, config));
        }
    }
    C.vm_reset(vm);
    try zt.eq(@as(usize, 0), cvm.compiler.heap.count_objects());
    try zt.eq(@as(usize, 1), cvm.compiler.heap.heapPages.items.len);
    // Buffers that keep their capacity across a reset may have grown once. They do not grow with every compile.
    const after_40 = da.total_requested_bytes;
    i = 0;
    while (i < 40) : (i += 1) {
        _ = C.vm_compile(vm, "main", if (i % 2 == 0) src else bad, config);
    }
    C.vm_reset(vm);
    try zt.eq(after_40, da.total_requested_bytes);
    try zt.expect(after_40 < base + 64 * 1024);

    // An eval after all of that still runs.
    C.vm_set_error_recovery(vm, false);
    C.vm_set_symbol_info(vm, false);
    var res: C.EvalResult = undefined;
    try zt.eq(C.Success, C.vm_eval(vm, "fn main() -> int:\n    return 7", &res));
    try zt.eq(@as(i64, 7), @as(*i64, @ptrCast(@alignCast(res.res))).*);
}

test "cl_vm_symbol_refs_to and cl_vm_symbol_tokens." {
    const vm = C.vm_init();
    defer C.vm_deinit(vm);
    C.vm_set_symbol_info(vm, true);
    var config = C.defaultCompileConfig();
    config.skip_codegen = true;

    const src =
        \\type Vec2:
        \\    x float
        \\
        \\fn (&Vec2) get() -> float:
        \\    return self.x
        \\
        \\fn add(a int, b int) -> int:
        \\    return a + b
        \\
        \\const limit = 10
        \\v := Vec2{x: 1.0}
        \\print(v.get() + float(add(limit, 2)))
        \\print(add(1, 2))
    ;
    try zt.eq(C.Success, C.vm_compile(vm, "main", src, config));
    var info: C.SymbolInfo = undefined;
    var ranges: [*c]const C.Range = null;

    // The name in a declaration can be asked like a use of it.
    const decl_name: u32 = @intCast(std.mem.find(u8, src, "add(a int").?);
    try zt.expect(C.vm_symbol_at(vm, decl_name, &info));
    try zt.eq(C.SymbolDecl, info.kind);
    try zt.eqStr("add", src[info.pos..info.end_pos]);
    try zt.eqStr("fn add(a int, b int) -> int", C.from_bytes(info.detail));
    try zt.eq(@as(usize, 3), C.vm_symbol_refs(vm, decl_name, &ranges));
    try zt.eq(decl_name, ranges[0].pos);
    // A field and a type too.
    try zt.expect(C.vm_symbol_at(vm, @intCast(std.mem.find(u8, src, "x float").?), &info));
    try zt.eqStr("x float", C.from_bytes(info.detail));
    try zt.eq(@as(usize, 3), C.vm_symbol_refs(vm, info.pos, &ranges));
    try zt.expect(C.vm_symbol_at(vm, 6, &info));
    try zt.eqStr("type Vec2", C.from_bytes(info.detail));

    // The places that name the declaration at a location: the same answer as asking at one of them.
    try zt.expect(C.vm_symbol_at(vm, @intCast(std.mem.find(u8, src, "add(1").?), &info));
    const def_pos = info.def_pos;
    try zt.eq(@as(usize, 3), C.vm_symbol_refs_to(vm, C.to_bytes("main"), def_pos, &ranges));
    try zt.eq(decl_name, ranges[0].pos);
    try zt.eq(@as(u32, 3), ranges[0].end_pos - ranges[0].pos);
    // Another source, or another place, declares something else.
    try zt.eq(@as(usize, 0), C.vm_symbol_refs_to(vm, C.to_bytes("other"), def_pos, &ranges));
    try zt.expect(ranges == null);
    try zt.eq(@as(usize, 0), C.vm_symbol_refs_to(vm, C.to_bytes("main"), def_pos + 1, &ranges));

    // The resolved names with what they are, sorted, one per name.
    var tokens: [*c]const C.Token = null;
    const len = C.vm_symbol_tokens(vm, &tokens);
    try zt.expect(len > 10);
    const S = struct {
        fn kindOf(src_: []const u8, tokens_: [*c]const C.Token, len_: usize, needle: []const u8) ?u32 {
            const pos = std.mem.find(u8, src_, needle).?;
            for (tokens_[0..len_]) |token| {
                if (token.pos == pos) return token.kind;
            }
            return null;
        }
    };
    try zt.eq(@as(?u32, C.ItemLocal), S.kindOf(src, tokens, len, "self.x"));
    try zt.eq(@as(?u32, C.ItemField), S.kindOf(src, tokens, len, "x\n\nfn add"));
    try zt.eq(@as(?u32, C.ItemLocal), S.kindOf(src, tokens, len, "v := "));
    try zt.eq(@as(?u32, C.ItemType), S.kindOf(src, tokens, len, "Vec2{"));
    try zt.eq(@as(?u32, C.ItemMethod), S.kindOf(src, tokens, len, "get() +"));
    try zt.eq(@as(?u32, C.ItemFunction), S.kindOf(src, tokens, len, "add(limit"));
    try zt.eq(@as(?u32, C.ItemConstant), S.kindOf(src, tokens, len, "limit, 2"));
    try zt.eq(@as(?u32, null), S.kindOf(src, tokens, len, "1.0"));
    try zt.eq(@as(?u32, null), S.kindOf(src, tokens, len, "return a"));
    for (1..len) |i| {
        try zt.expect(tokens[i].pos >= tokens[i - 1].end_pos);
    }
}

test "cl_vm_symbol_hints lists inferred types, scope exits and unused names." {
    const vm = C.vm_init();
    defer C.vm_deinit(vm);
    C.vm_set_symbol_info(vm, true);
    var config = C.defaultCompileConfig();
    config.skip_codegen = true;

    const src =
        \\use meta
        \\use math
        \\
        \\fn step(n int):
        \\    suspend
        \\
        \\fn work() -> !int:
        \\    total := 1 + 2
        \\    spare := total * 2
        \\    _kept := 3
        \\    var typed int = 4
        \\    held := &total
        \\    f := fn() -> int:
        \\        return held.*
        \\    scope |s|:
        \\        s.start(step, {1})
        \\        for 0..3 |i|:
        \\            if i == 1:
        \\                break
        \\        return f() + typed
        \\    return 0
        \\
        \\print(math.pi)
    ;
    try zt.eq(C.Success, C.vm_compile(vm, "main", src, config));
    var hints: [*c]const C.Hint = null;
    const len = C.vm_symbol_hints(vm, &hints);
    const S = struct {
        fn find(src_: []const u8, hints_: [*c]const C.Hint, len_: usize, kind: u32, needle: []const u8) ?C.Hint {
            const pos = std.mem.find(u8, src_, needle).?;
            for (hints_[0..len_]) |hint| {
                if (hint.kind == kind and hint.pos == pos) return hint;
            }
            return null;
        }
    };
    // The type of a local without a declared one.
    const total = S.find(src, hints, len, C.HintLocalType, "total :=").?;
    try zt.eqStr("int", C.from_bytes(total.detail));
    try zt.eq(@as(u32, 5), total.end_pos - total.pos);
    try zt.expect(S.find(src, hints, len, C.HintLocalType, "typed int") == null);
    // `return` in the block waits for the fiber. `break` stays in the loop inside the block.
    const exit = S.find(src, hints, len, C.HintScopeExit, "return f()").?;
    try zt.eqStr("return", C.from_bytes(exit.detail));
    try zt.expect(S.find(src, hints, len, C.HintScopeExit, "break") == null);
    try zt.expect(S.find(src, hints, len, C.HintScopeExit, "return 0") == null);
    // Unused: a local, and a module. A use in a lambda counts, and `_` says that it is on purpose.
    try zt.eqStr("spare", C.from_bytes(S.find(src, hints, len, C.HintUnusedLocal, "spare").?.detail));
    try zt.expect(S.find(src, hints, len, C.HintUnusedLocal, "held :=") == null);
    try zt.expect(S.find(src, hints, len, C.HintUnusedLocal, "_kept") == null);
    try zt.expect(S.find(src, hints, len, C.HintUnusedLocal, "total :=") == null);
    const use = S.find(src, hints, len, C.HintUnusedUse, "use meta").?;
    try zt.eqStr("meta", C.from_bytes(use.detail));
    try zt.expect(S.find(src, hints, len, C.HintUnusedUse, "use math") == null);
    for (1..len) |i| {
        try zt.expect(hints[i].pos >= hints[i - 1].pos);
    }

    // A failed compile did not reach every use: nothing is called unused.
    try zt.eq(C.ErrorCompile, C.vm_compile(vm, "main", "use meta\nx := 1\ny := nope\n", config));
    const failed_len = C.vm_symbol_hints(vm, &hints);
    for (hints[0..failed_len]) |hint| {
        try zt.expect(hint.kind != C.HintUnusedLocal and hint.kind != C.HintUnusedUse);
    }
}

test "cl_vm_symbol_hints calls an item of a brace `use` unused on its own." {
    const vm = C.vm_initx(zt.alloc);
    defer C.vm_deinit(vm);
    C.vm_set_symbol_info(vm, true);
    var config = C.defaultCompileConfig();
    config.skip_codegen = true;
    const src: []const u8 =
        \\use { cos, pi, sin } from 'math'
        \\print(cos(1.0))
    ;
    try zt.eq(C.Success, C.vm_compile(vm, "main", src, config));
    var hints: [*c]const C.Hint = null;
    const len = C.vm_symbol_hints(vm, &hints);
    var unused: usize = 0;
    for (hints[0..len]) |hint| {
        if (hint.kind != C.HintUnusedUse) continue;
        unused += 1;
        try zt.eqStr(src[hint.pos..hint.end_pos], C.from_bytes(hint.detail));
        try zt.expect(std.mem.eql(u8, "pi", C.from_bytes(hint.detail)) or std.mem.eql(u8, "sin", C.from_bytes(hint.detail)));
    }
    try zt.eq(@as(usize, 2), unused);
}

test "cl_vm_symbol_hints names the parameters of the function that a call picked." {
    const vm = C.vm_init();
    defer C.vm_deinit(vm);
    C.vm_set_symbol_info(vm, true);
    var config = C.defaultCompileConfig();
    config.skip_codegen = true;

    const src =
        \\type Box:
        \\    w int
        \\
        \\fn (&Box) grow(dw int, dh int) -> int:
        \\    return self.w + dw + dh
        \\
        \\fn area(width int, height int) -> int:
        \\    return width * height
        \\
        \\fn area(radius float, turns float) -> float:
        \\    return radius * turns
        \\
        \\fn one(n int) -> int:
        \\    return n
        \\
        \\fn pick[T Any](first T, second T) -> T:
        \\    return first
        \\
        \\height := 2
        \\old_width := 3
        \\b := Box{w: 1}
        \\print(area(7, height))
        \\print(area(1.5, 2.5))
        \\print(area(old_width, 9))
        \\print(b.grow(4, 5))
        \\print(Box.grow(&b, 6, 8))
        \\print(one(11))
        \\print(pick[int](12, 13))
        \\for 0..2 |i|:
        \\    print(area(i, 14))
    ;
    try zt.eq(C.Success, C.vm_compile(vm, "main", src, config));
    var hints: [*c]const C.Hint = null;
    const len = C.vm_symbol_hints(vm, &hints);
    const S = struct {
        /// The parameter names at the occurrences of `needle`, in order.
        fn names(src_: []const u8, hints_: []const C.Hint, needle: []const u8, buf: []u8) []const u8 {
            const pos = std.mem.find(u8, src_, needle).?;
            var n: usize = 0;
            for (hints_) |hint| {
                if (hint.kind != C.HintParamName or hint.pos < pos or hint.pos >= pos + needle.len) continue;
                const name = C.from_bytes(hint.detail);
                if (n > 0) {
                    buf[n] = ' ';
                    n += 1;
                }
                @memcpy(buf[n..][0..name.len], name);
                n += name.len;
            }
            return buf[0..n];
        }
    };
    var buf: [128]u8 = undefined;
    const all = hints[0..len];
    // The names come from the overload that the arguments picked. A name that the argument already spells is left out.
    try zt.eqStr("width", S.names(src, all, "area(7, height)", &buf));
    try zt.eqStr("radius turns", S.names(src, all, "area(1.5, 2.5)", &buf));
    try zt.eqStr("height", S.names(src, all, "area(old_width, 9)", &buf));
    // A method: not the receiver, whether it is before the `.` or the first argument.
    try zt.eqStr("dw dh", S.names(src, all, "b.grow(4, 5)", &buf));
    try zt.eqStr("dw dh", S.names(src, all, "Box.grow(&b, 6, 8)", &buf));
    // One parameter: nothing to tell apart.
    try zt.eqStr("", S.names(src, all, "one(11)", &buf));
    try zt.eqStr("first second", S.names(src, all, "pick[int](12, 13)", &buf));
    // A call in a loop body is listed once.
    try zt.eqStr("width height", S.names(src, all, "area(i, 14)", &buf));
    // The range is the argument.
    for (all) |hint| {
        if (hint.kind != C.HintParamName) continue;
        if (hint.pos == std.mem.find(u8, src, "1.5").?) try zt.eq(hint.pos + 3, hint.end_pos);
    }
}

test "The symbol queries find nothing when there is no recorded compile." {
    // The queries read the main chunk, which is undefined before the first compile and freed by a reset. A host that
    // asked at such a time used to crash (final review, 2026-11-13).
    const vm = C.vm_init();
    defer C.vm_deinit(vm);
    var config = C.defaultCompileConfig();
    config.skip_codegen = true;

    const S = struct {
        fn expectNothing(vm_: *C.VM) !void {
            var info: C.SymbolInfo = undefined;
            var ranges: [*c]const C.Range = null;
            var items: [*c]const C.Item = null;
            var tokens: [*c]const C.Token = null;
            for ([_]u32{ 0, 3, 100000 }) |pos| {
                try zt.expect(!C.vm_symbol_at(vm_, pos, &info));
                try zt.eq(@as(usize, 0), info.detail.len);
                try zt.eq(@as(usize, 0), C.vm_symbol_refs(vm_, pos, &ranges));
                try zt.expect(ranges == null);
                try zt.eq(@as(usize, 0), C.vm_symbol_refs_to(vm_, C.to_bytes("main"), pos, &ranges));
                try zt.eq(@as(usize, 0), C.vm_members_at(vm_, pos, &items));
                try zt.eq(@as(usize, 0), C.vm_names_at(vm_, pos, &items));
                try zt.expect(items == null);
            }
            try zt.eq(@as(usize, 0), C.vm_symbol_tokens(vm_, &tokens));
        }
    };
    const src = "fn add(a int, b int) -> int:\n    return a + b\nn := add(1, 2)\n";

    // Before any compile, with the recording off and on.
    try S.expectNothing(vm);
    C.vm_set_symbol_info(vm, true);
    try S.expectNothing(vm);

    // After a reset.
    try zt.eq(C.Success, C.vm_compile(vm, "main", src, config));
    var info: C.SymbolInfo = undefined;
    try zt.expect(C.vm_symbol_at(vm, 3, &info));
    C.vm_reset(vm);
    try S.expectNothing(vm);

    // After a compile that failed before it had a main source. The chunk of the previous compile is gone.
    try zt.eq(C.Success, C.vm_compile(vm, "main", src, config));
    var jit = C.defaultCompileConfig();
    jit.backend = C.BackendJIT;
    try zt.eq(C.ErrorCompile, C.vm_compile(vm, "main", src, jit));
    try S.expectNothing(vm);

    // A compile that did not record gives no answers, not even a part of them. The compiler knows the names in
    // declarations either way, but not the locals.
    C.vm_set_symbol_info(vm, false);
    try zt.eq(C.Success, C.vm_compile(vm, "main", src, config));
    try S.expectNothing(vm);
    C.vm_set_symbol_info(vm, true);
    try zt.eq(C.Success, C.vm_compile(vm, "main", src, config));
    try zt.expect(C.vm_symbol_at(vm, 3, &info));
}

test "A method of a template instance whose signature fails is not found half built later." {
    // The function used to be reserved in the module of the instance before its signature was resolved. The next body
    // that called it (with error recovery), or the next eval of a session, then read a function without a signature.
    const src =
        \\type W[T Any]:
        \\    v T
        \\fn (&W[]) bad() -> T.nope:
        \\    return self.v
        \\fn W[]::make(v T) -> T.nope:
        \\    return v
        \\fn a() -> int:
        \\    w := W[int]{v: 1}
        \\    return w.bad()
        \\fn b() -> int:
        \\    w := W[int]{v: 1}
        \\    return w.bad()
        \\fn c() -> int:
        \\    return W[int].make(1)
        \\fn d() -> int:
        \\    return W[int].make(2)
    ;
    {
        const vm = C.vm_init();
        defer C.vm_deinit(vm);
        C.vm_set_error_recovery(vm, true);
        var res: C.EvalResult = undefined;
        var rep: C.Report = undefined;
        try zt.eq(C.ErrorCompile, C.vm_eval(vm, src, &res));
        // Every body that calls `bad` or `make` fails because the signature of the function does not resolve. The
        // error is at the signature and the same for every body, so it is reported once per signature.
        try zt.eq(@as(usize, 2), C.vm_compile_report_count(vm));
        for (0..2) |i| {
            try zt.expect(C.vm_compile_report(vm, i, &rep));
            try zt.eqStr("Cannot find the symbol `nope` in `int`.", C.from_bytes(rep.msg));
        }
    }
    {
        // A session without recovery: each eval that calls the method fails the same way.
        const vm = C.vm_init();
        defer C.vm_deinit(vm);
        var config = C.defaultEvalConfig();
        config.persist_main = true;
        var res: C.EvalResult = undefined;
        try zt.eq(C.Success, C.vm_evalx(vm, "main", "type W[T Any]:\n    v T\nfn (&W[]) bad() -> T.nope:\n    return self.v\nw := W[int]{v: 1}", config, &res));
        for (0..3) |_| {
            try zt.eq(C.ErrorCompile, C.vm_evalx(vm, "main", "x := w.bad()", config, &res));
            var err: C.CompileError = undefined;
            try zt.expect(C.vm_compile_error(vm, &err));
            try zt.eqStr("Cannot find the symbol `nope` in `int`.", C.from_bytes(err.msg));
        }
        try zt.eq(C.Success, C.vm_evalx(vm, "main", "y := w.v", config, &res));
    }
}

test "Source that stops in the middle is a compile error, not a crash." {
    const vm = C.vm_init();
    defer C.vm_deinit(vm);
    var err: C.CompileError = undefined;

    // The parser used to read one byte past the end for a parameter name at the end of the source, and to unwrap a
    // missing expression after `return`.
    try zt.eq(C.ErrorCompile, C.vm_validate(vm, "fn f(a"));
    try zt.expect(C.vm_compile_error(vm, &err));
    try zt.eq(C.ReportParseError, err.kind);
    C.vm_reset(vm);
    try zt.eq(C.ErrorCompile, C.vm_validate(vm, "x := 1\nfn add(a int, b"));
    C.vm_reset(vm);
    try zt.eq(C.ErrorCompile, C.vm_validate(vm, "fn f():\n    return ,a\n"));
    try zt.expect(C.vm_compile_error(vm, &err));
    try zt.eqStr("Expected an expression after `return`.", C.from_bytes(err.msg));

    // To locate the error for a `const` declaration without a type or a value, the end of the declaration used to be
    // read from a type that is not there.
    C.vm_reset(vm);
    try zt.eq(C.ErrorCompile, C.vm_validate(vm, "const a"));
    var rep: C.Report = undefined;
    try zt.expect(C.vm_compile_report(vm, 0, &rep));
    try zt.eq(@as(u32, 7), rep.end_pos);
    C.vm_reset(vm);
    try zt.eq(C.ErrorCompile, C.vm_validate(vm, "x := 1\nconst b = "));
    // A `cstruct` without fields (the end of its last field used to be read), and a function type whose attribute
    // list stops after `#[`.
    C.vm_reset(vm);
    _ = C.vm_validate(vm, "type Foo cstruct");
    {
        var out: C.Bytes = C.NullStr;
        _ = C.c.cl_vm_format(vm, C.to_bytes("type Foo cstruct"), &out);
        if (out.ptr != null) C.vm_freeb(vm, C.from_bytes(out));
    }
    C.vm_reset(vm);
    try zt.eq(C.ErrorCompile, C.vm_validate(vm, "type Callback = #["));

    // A constant that names a function, as `const z = h` on the way to `const z = h()`. The signature of the
    // function used to be read before it was resolved.
    C.vm_reset(vm);
    try zt.eq(C.ErrorCompile, C.vm_validate(vm, "fn h() -> int:\n    return 4\nconst z = h\n"));
    try zt.expect(C.vm_compile_error(vm, &err));
    try zt.expect(std.mem.startsWith(u8, C.from_bytes(err.msg), "A compile-time value of the type "));

    // A lambda that returns a borrow has no signature while its return type is inferred, and the check of the
    // returned borrow used to read the signature. A lambda cannot return a borrow, so it is a compile error once
    // the type is known.
    C.vm_reset(vm);
    try zt.eq(C.ErrorCompile, C.vm_validate(vm, "local_a := 123\nborrow_a := &local_a\nstack_fn := fn() => borrow_a\n"));
    try zt.expect(C.vm_compile_error(vm, &err));
    try zt.expect(std.mem.startsWith(u8, C.from_bytes(err.msg), "A lambda cannot return a borrow"));
}

test "Error summaries are empty when there is no error." {
    // `cl_vm_compile_error_summary` and `cl_thread_panic_summary` used to end the host process when asked
    // without an error, and a script could ask through `cy.VM` (F-52).
    const vm = C.vm_init();
    defer C.vm_deinit(vm);

    const S = struct {
        fn expectEmpty(vm_: *C.VM) !void {
            // The null string can be passed to `cl_vm_freeb` like any other result.
            const compile_summary = C.vm_compile_error_summary(vm_);
            defer C.vm_freeb(vm_, compile_summary);
            try zt.eq(@as(usize, 0), compile_summary.len);

            const panic_summary = C.thread_panic_summary(C.vm_main_thread(vm_));
            defer C.vm_freeb(vm_, panic_summary);
            try zt.eq(@as(usize, 0), panic_summary.len);

            const summary = C.vm_error_summary(vm_);
            defer C.vm_freeb(vm_, summary);
            try zt.eq(@as(usize, 0), summary.len);
        }
    };

    // Before the first eval.
    try S.expectEmpty(vm);

    // After a success.
    var res: C.EvalResult = undefined;
    try zt.eq(C.Success, C.vm_eval(vm, "a := 1", &res));
    try S.expectEmpty(vm);

    // A success after a compile error and after a panic.
    try zt.eq(C.ErrorCompile, C.vm_eval(vm, "print(nope)", &res));
    try zt.eq(C.Success, C.vm_eval(vm, "b := 1", &res));
    try S.expectEmpty(vm);
    try zt.eq(C.ErrorPanic, C.vm_eval(vm, "panic('boom')", &res));
    try zt.eq(C.Success, C.vm_eval(vm, "c := 1", &res));
    try S.expectEmpty(vm);

    // From a script, on a VM that has not failed.
    try zt.eq(C.Success, C.vm_eval(vm,
        \\use cy
        \\vm := cy.VM()
        \\if vm.compile_error_summary().len() != 0: panic('compile summary')
        \\if vm.panic_summary().len() != 0: panic('panic summary')
        \\_ = vm.eval('a := 1')
        \\if vm.compile_error_summary().len() != 0: panic('compile summary after eval')
        \\if vm.panic_summary().len() != 0: panic('panic summary after eval')
    , &res));
}

test "deny_spawn rejects spawn in script chunks." {
    if (is_wasm) return;
    C.setSilent(true);
    defer C.setSilent(false);

    const src =
        \\fn work(a int) -> int:
        \\    return a * 2
        \\f := spawn work(21)
        \\if f.await() != 42: panic('spawn')
        \\
    ;
    {
        const vm = C.vm_init();
        defer C.vm_deinit(vm);
        var config = C.defaultEvalConfig();
        config.deny_spawn = true;
        config.persist_main = true;
        var res: C.EvalResult = undefined;
        try zt.eq(C.Success, C.vm_evalx(vm, "t", "a := 1\n", config, &res));
        try zt.eq(C.ErrorCompile, C.vm_evalx(vm, "t", src, config, &res));
        const summary = C.vm_compile_error_summary(vm);
        defer C.vm_freeb(vm, summary);
        try zt.expect(std.mem.indexOf(u8, summary, "`spawn` is not allowed. The host disabled threads for this script (`deny_spawn`).") != null);
        try zt.expect(std.mem.indexOf(u8, summary, "t:3:6") != null);
        // Inside a function and a generic function too.
        try zt.eq(C.ErrorCompile, C.vm_evalx(vm, "t", "fn w() -> int:\n    return 1\nfn g(x %T) -> T:\n    f := spawn w()\n    return x\ng(1)\n", config, &res));
        try zt.eq(C.ErrorCompile, C.vm_validate(vm, src));
        // Fibers are not threads.
        try zt.eq(C.Success, C.vm_evalx(vm, "t",
            \\fn w(out ^int):
            \\    out.* = 2
            \\out := ^0
            \\fb := fiber w(out)
            \\_ = fb.resume()
            \\if out.* != 2: panic('fiber')
            \\
        , config, &res));
    }
    // The default keeps `spawn`.
    {
        const vm = C.vm_init();
        defer C.vm_deinit(vm);
        var res: C.EvalResult = undefined;
        try zt.eq(C.Success, C.vm_eval(vm, src, &res));
    }
}

fn expect_deny_ffi_error(vm: *C.VM, config: C.EvalConfig, src: []const u8, msg: []const u8) !void {
    var res: C.EvalResult = undefined;
    try zt.eq(C.ErrorCompile, C.vm_evalx(vm, "t", src, config, &res));
    const summary = C.vm_compile_error_summary(vm);
    defer C.vm_freeb(vm, summary);
    if (std.mem.indexOf(u8, summary, msg) == null) {
        std.debug.print("expected `{s}`, got:\n{s}\n", .{ msg, summary });
        return error.TestUnexpectedResult;
    }
}

test "cl_vm_members_at lists the functions of a type that take a value of it first." {
    const vm = C.vm_init();
    defer C.vm_deinit(vm);
    C.vm_set_symbol_info(vm, true);

    const src =
        \\type P:
        \\    x int
        \\
        \\fn P::by_value(p P) -> int:
        \\    return p.x
        \\fn P::by_borrow(p &P, n int) -> int:
        \\    return n
        \\fn P::by_ex_borrow(p &&P) -> int:
        \\    return p.x
        \\fn P::by_owner(p ^P) -> int:
        \\    return p.x
        \\fn P::by_self(p Self) -> int:
        \\    return p.x
        \\fn P::by_any(p %T) -> int:
        \\    return 1
        \\fn P::overloaded(n int) -> int:
        \\    return n
        \\fn P::overloaded(p P, n int) -> int:
        \\    return n
        \\fn P::shared(a, b P) -> int:
        \\    return 1
        \\fn P::templ[T Any](a P, b T) -> int:
        \\    return 1
        \\fn P::none() -> int:
        \\    return 1
        \\fn P::of_int(n int) -> int:
        \\    return n
        \\fn P::of_option(p ?P) -> int:
        \\    return 1
        \\
        \\type Box[T Any]:
        \\    v T
        \\
        \\fn Box[]::by_value(b Box[T]) -> int:
        \\    return 1
        \\fn Box[]::by_borrow(b &Self) -> int:
        \\    return 1
        \\fn Box[]::shared(a, b Box[T]) -> int:
        \\    return 1
        \\fn Box[]::by_owner(b ^Self) -> int:
        \\    return 1
        \\fn Box[]::of_str(s str) -> int:
        \\    return 1
        \\
        \\type Outer:
        \\    p use P
        \\
        \\p := P{x: 1}
        \\b := Box[int]{v: 1}
        \\o := Outer{p: P{x: 1}}
        \\print(p.by_value())
        \\print(b.by_value())
        \\print(o.by_value())
        \\own := ^P{x: 1}
        \\print(own.by_owner())
    ;
    const S = struct {
        fn expect(vm_: *C.VM, pos: usize, comptime listed: []const []const u8, comptime not_listed: []const []const u8) !void {
            var items: [*c]const C.Item = null;
            const len = C.vm_members_at(vm_, @intCast(pos), &items);
            for (listed) |name| {
                if (!has(items[0..len], name)) {
                    std.debug.print("{s} is not listed\n", .{name});
                    return error.NotListed;
                }
            }
            for (not_listed) |name| {
                if (has(items[0..len], name)) {
                    std.debug.print("{s} is listed\n", .{name});
                    return error.Listed;
                }
            }
        }
        fn has(items: []const C.Item, name: []const u8) bool {
            for (items) |item| {
                if (std.mem.eql(u8, C.from_bytes(item.name), name)) return true;
            }
            return false;
        }
        fn after(comptime needle: []const u8) usize {
            return std.mem.find(u8, src, needle).? + needle.len;
        }
    };
    var config = C.defaultCompileConfig();
    config.skip_codegen = true;
    try zt.eq(C.Success, C.vm_compile(vm, "main", src, config));

    const takers = [_][]const u8{ "x", "by_value", "by_borrow", "by_ex_borrow", "by_self", "by_any", "overloaded", "shared" };
    const others = [_][]const u8{ "by_owner", "templ", "none", "of_int", "of_option" };
    try S.expect(vm, S.after("print(p"), &takers, &others);
    // Through an embedded field.
    try S.expect(vm, S.after("print(o"), &takers, &others);
    // `^P` does not become `P` or `&&P`.
    try S.expect(vm, S.after("print(own"), &.{ "x", "by_owner", "by_borrow", "by_any" }, &.{ "by_value", "by_ex_borrow", "by_self", "shared", "none" });
    // Not expanded for `Box[int]`: how the parameter is written tells.
    try S.expect(vm, S.after("print(b"), &.{ "v", "by_value", "by_borrow", "shared" }, &.{ "by_owner", "of_str" });
    // The type has them all.
    try S.expect(vm, S.after("p := P"), &(takers[1..].* ++ others), &.{});
}

test "deny_ffi rejects C FFI in script chunks." {
    // Without the option a script that may only `use math` can declare `#[extern] fn abs(x i32) -> i32` and call a
    // symbol of the host process. It needs no `use c`, because `math` loads `c`. The C runtime has `abs` on every
    // platform, while `getpid` is POSIX only. A call of a `none` of an extern function type is a call to the null
    // address (SIGSEGV in the host).
    if (is_wasm) return;
    C.setSilent(true);
    defer C.setSilent(false);

    const extern_msg = "`#[extern]` is not allowed. The host disabled C FFI for this script (`deny_ffi`).";
    const extern_src = "use math\n#[extern]\nfn abs(x i32) -> i32\nprint(abs(-3))\n";
    {
        const vm = C.vm_init();
        defer C.vm_deinit(vm);
        var config = C.defaultEvalConfig();
        config.deny_ffi = true;
        config.persist_main = true;
        var res: C.EvalResult = undefined;
        try zt.eq(C.Success, C.vm_evalx(vm, "t", "a := 1\n", config, &res));
        try expect_deny_ffi_error(vm, config, extern_src, extern_msg);
        // A generic extern function, an extern global and an extern function type.
        try expect_deny_ffi_error(vm, config, "use math\n#[extern]\nfn f(x %T) -> T\n", extern_msg);
        try expect_deny_ffi_error(vm, config, "use math\n#[extern]\nglobal errno i32\nprint(1)\n", extern_msg);
        try expect_deny_ffi_error(vm, config, "fn g(f #[extern] fn() -> i32) -> i32:\n    return f()\nprint(g(none))\n", extern_msg);
        try expect_deny_ffi_error(vm, config, "type F = #[extern] fn() -> i32\n", extern_msg);
        // `c` binds libraries and adds C source to the compile of the extern functions of `math`.
        const use_c_msg = "The module `c` is not allowed. The host disabled C FFI for this script (`deny_ffi`).";
        try expect_deny_ffi_error(vm, config, "use c\n#c.bind_lib('libfoo.so')\n", use_c_msg);
        try expect_deny_ffi_error(vm, config, "use cc 'c'\n", use_c_msg);
        // `meta.load` reads a file with the host's authority at compile time.
        try expect_deny_ffi_error(vm, config, "use meta\nconst s = meta.load('/etc/hosts')\nprint(s.len())\n",
            "`meta.load` is not allowed. The host disabled C FFI for this script (`deny_ffi`)");
        try expect_deny_ffi_error(vm, config, "use meta\nconst s = meta.load('x.txt')\n",
            "`meta.load` is not allowed. The host disabled C FFI for this script (`deny_ffi`)");
        try zt.eq(C.ErrorCompile, C.vm_validate(vm, extern_src));
        // The extern functions of the standard modules stay: `math.acos` calls the C `acos`. A rejected eval does
        // not break the session.
        try zt.eq(C.Success, C.vm_evalx(vm, "t", "use math\nuse test\ntest.eq(math.acos(1.0), 0.0)\ntest.eq(a, 1)\n", config, &res));
        // A nested VM would get the default loader and none of these options.
        try zt.eq(C.ErrorPanic, C.vm_evalx(vm, "t", "use cy\nres := cy.eval('1 + 1')\n", config, &res));
        const panic_summary = C.thread_panic_summary(C.vm_main_thread(vm));
        defer C.vm_freeb(vm, panic_summary);
        try zt.expect(std.mem.indexOf(u8, panic_summary, "`cy.VM` is not allowed. The host disabled C FFI for this script (`deny_ffi`).") != null);
    }
    // `cl_vm_compile` takes the option too.
    {
        const vm = C.vm_init();
        defer C.vm_deinit(vm);
        var config = C.defaultCompileConfig();
        try zt.eq(C.Success, C.vm_compile(vm, "t", extern_src, config));
        config.deny_ffi = true;
        try zt.eq(C.ErrorCompile, C.vm_compile(vm, "t", extern_src, config));
    }
    // The default keeps C FFI. On Windows the compiler of the extern functions does not find a symbol of the host's
    // C runtime by name ('Missing symbol `abs`.'), so only the compile above shows that the default allows it.
    if (@import("builtin").os.tag != .windows) {
        const vm = C.vm_init();
        defer C.vm_deinit(vm);
        var res: C.EvalResult = undefined;
        try zt.eq(C.Success, C.vm_eval(vm, extern_src, &res));
    }
}

test "A type that a later eval of a session declares again is told apart in an error." {
    // Both types have the same name, so without the hint the error is 'Expected type `P`, found `P`.'
    const vm = C.vm_initx(zt.alloc);
    defer C.vm_deinit(vm);
    C.setSilent(true);
    defer C.setSilent(false);
    var config = C.defaultEvalConfig();
    config.persist_main = true;
    var res: C.EvalResult = undefined;
    try zt.eq(C.Success, C.vm_evalx(vm, "main", "type P:\n    x int\ntype Box[T Any]:\n    v T\nfn sum(p P) -> int:\n    return p.x\nfn all(ps []P) -> int:\n    return ps.len()\nfn maybe(p ?P) -> int:\n    return 1\nfn apply(f fn(P) -> int) -> int:\n    return 1\nfn (&P) `+`(o P) -> int:\n    return 1\ntype Kd enum:\n    case a\ntype Tag[const D Kd]:\n    v int\nfn tag(t Tag[Kd.a]) -> int:\n    return t.v\na := P{x: 1}\nbox := Box[int]{v: 1}", config, &res));
    try zt.eq(C.Success, C.vm_evalx(vm, "main", "type Kd enum:\n    case a\n    case b\ntype P:\n    x int\n    y int\nfn (&P) `+`(o P) -> int:\n    return 1\ntype Box[T Any]:\n    v T\n    w int\nb := P{x: 1, y: 2}", config, &res));

    const again = " is from an earlier input. `P` was declared again since. Declare or make again what has the earlier one.";
    const expected = " The expected `P`" ++ again;
    const value = " The `P` that was found" ++ again;
    const cases = [_][2][]const u8{
        .{ "sum(b)", "Expected argument `P`, found `P`, when calling `fn sum(P) -> int`." ++ expected },
        .{ "all([]P{b})", "Expected argument `[]P`, found `[]P`, when calling `fn all([]P) -> int`." ++ expected },
        .{ "a = b", "Expected type `P`, found `P`." ++ expected },
        .{ "b = a", "Expected type `P`, found `P`." ++ value },
        .{ "xs := []P{b}\nxs[0] = a", "An element of `[]P` must be `P`, found `P`." ++ value },
        .{ "box = Box[int]{v: 1, w: 2}", "Expected type `Box[int]`, found `Box[int]`. The expected `Box` is from an earlier input. `Box` was declared again since. Declare or make again what has the earlier one." },
        .{ "maybe(b)", "Expected argument `?P`, found `P`, when calling `fn maybe(?P) -> int`." ++ expected },
        .{ "fn g(p P) -> int:\n    return p.x\napply(g)", "Expected argument `fn(P) -> int`, found `fn(P) -> int`, when calling `fn apply(fn(P) -> int) -> int`." ++ expected },
        .{ "a + b", "Cannot apply `+` to `P` and `P`. The `P` on the left" ++ again },
        .{ "b + a", "Cannot apply `+` to `P` and `P`. The `P` on the right" ++ again },
        .{ "tag(Tag[Kd.a]{v: 1})", "Expected type `Kd`, found `Kd`. The expected `Kd` is from an earlier input. `Kd` was declared again since. Declare or make again what has the earlier one." },
        // Types that have different names are told apart by them.
        .{ "sum(1)", "Expected argument `P`, found `int`, when calling `fn sum(P) -> int`." },
    };
    for (cases) |case| {
        try zt.eq(C.ErrorCompile, C.vm_evalx(vm, "main", case[0], config, &res));
        var err: C.CompileError = undefined;
        try zt.expect(C.vm_compile_error(vm, &err));
        try zt.eqStr(case[1], C.from_bytes(err.msg));
    }
}

test "A chunk whose code is done keeps no room it does not use." {
    // A session keeps the chunk of every eval until the VM ends. The instruction buffer used to keep the room
    // for 2048 instructions that it was allocated with, and the work stacks of sema and codegen kept theirs.
    const vm = C.vm_initx(zt.alloc);
    defer C.vm_deinit(vm);
    var config = C.defaultEvalConfig();
    config.persist_main = true;
    var res: C.EvalResult = undefined;
    try zt.eq(C.Success, C.vm_evalx(vm, "main", "fn f(n int) -> int:\n  return n * 2\nx := f(3)", config, &res));
    const zvm: *cy.VM = @ptrCast(@alignCast(vm));
    const chunk = zvm.compiler.main_chunk;
    try zt.expect(chunk.buf.ops.items.len > 0);
    try zt.eq(chunk.buf.ops.items.len, chunk.buf.ops.capacity);
    try zt.eq(0, chunk.semaBlocks.capacity);
    try zt.eq(0, chunk.blocks.capacity);
    try zt.eq(0, chunk.varStack.capacity);

    // The function of the earlier eval still runs from its buffer.
    try zt.eq(C.Success, C.vm_evalx(vm, "main", "use test\ntest.eq(10, f(5))\ntest.eq(6, x)", config, &res));
}

test "An instance of a template of a lazy module is checked when it is reached, also with error recovery." {
    // `Box[str].get(int)` does not compile. A script that calls only `get()` makes the overloads of `get` and runs.
    // Error recovery (`cyber check`, the language server) reports the same as the run: nothing, until the script
    // calls `get(int)` (`docs/decisions/project_lazy_instance_bodies.md`).
    const S = struct {
        fn loader(vm_: *C.VM, mod: *C.Sym, uri: C.Bytes, res: [*c]C.LoaderResult) callconv(.c) bool {
            if (std.mem.eql(u8, C.from_bytes(uri), "lazymod")) {
                C.mod_lazy_bodies(mod);
                res[0].src = C.to_bytes(
                    \\type Box[T Any]:
                    \\    v T
                    \\fn (&Box[]) get() -> T:
                    \\    return self.v
                    \\fn (&Box[]) get(n int) -> T:
                    \\    return -self.v
                );
                return true;
            }
            return C.default_loader(vm_, mod, uri, res);
        }
    };
    C.setSilent(true);
    defer C.setSilent(false);

    const ok = "use lazymod\nuse test\nb := lazymod.Box[str]{v: 'a'}\ntest.eq('a', b.get())";
    const bad = "use lazymod\nb := lazymod.Box[str]{v: 'a'}\n_ = b.get(1)";
    var res: C.EvalResult = undefined;
    for ([_]bool{ false, true }) |recover| {
        const vm = C.vm_initx(zt.alloc);
        defer C.vm_deinit(vm);
        C.vm_set_loader(vm, @ptrCast(&S.loader));
        C.vm_set_error_recovery(vm, recover);
        try zt.eq(C.Success, C.vm_eval(vm, ok, &res));
        try zt.eq(C.ErrorCompile, C.vm_eval(vm, bad, &res));
        const summary = C.vm_compile_error_summary(vm);
        defer C.vm_freeb(vm, summary);
        try zt.expect(std.mem.indexOf(u8, summary, "Cannot find the symbol `-` for `str`.") != null);

        // The tests of such a module check every method that a compile makes, here `get(int)` with `get()`.
        const vm2 = C.vm_initx(zt.alloc);
        defer C.vm_deinit(vm2);
        C.vm_set_loader(vm2, @ptrCast(&S.loader));
        C.vm_set_error_recovery(vm2, recover);
        C.vm_set_check_instances(vm2, true);
        try zt.eq(C.ErrorCompile, C.vm_eval(vm2, ok, &res));
        const summary2 = C.vm_compile_error_summary(vm2);
        defer C.vm_freeb(vm2, summary2);
        try zt.expect(std.mem.indexOf(u8, summary2, "Cannot find the symbol `-` for `str`.") != null);
    }
}

test "A builtin module parses the body of a function when the program reaches it." {
    // `ParseOptions.defer_bodies`: the run skips the bodies at the parse, so the syntax errors in `bad*` are reported
    // only by a script that calls one, at the same place as the parse of the whole module with error recovery.
    // `twice` is a default method, indented in its trait, with a statement over two lines and a comment less indented
    // than its body.
    const S = struct {
        fn loader(vm_: *C.VM, mod: *C.Sym, uri: C.Bytes, res: [*c]C.LoaderResult) callconv(.c) bool {
            if (std.mem.eql(u8, C.from_bytes(uri), "defermod")) {
                C.mod_std(mod);
                res[0].src = C.to_bytes(
                    \\fn one() -> int: return 1
                    \\fn bad1() -> int:
                    \\    x := )
                    \\    return x
                    \\
                    \\-- A comment between the declarations.
                    \\type Sized trait:
                    \\    fn size() -> int
                    \\
                    \\    fn twice() -> int:
                    \\        if self.size() > 0:
                    \\            return add(self.size(),
                    \\                self.size())
                    \\
                    \\    -- A comment at the indent of the method.
                    \\        return 0
                    \\
                    \\type T:
                    \\    with Sized
                    \\    n int
                    \\
                    \\fn (&T) size() -> int:
                    \\    return self.n
                    \\
                    \\fn add(a int, b int) -> int:
                    \\    return a + b
                    \\
                    \\fn bad2() -> int:
                    \\    x := 1
                    \\    return x.
                    \\fn bad3() -> int:
                    \\    x := 1
                    \\        return x
                    \\fn bad4():
                    \\    if true:
                    \\fn last() -> int:
                    \\    return 2
                );
                return true;
            }
            if (std.mem.eql(u8, C.from_bytes(uri), "unclosed")) {
                // A bracket that is not closed takes the rest of the module: the parse reports it, as without the
                // skip.
                C.mod_std(mod);
                res[0].src = C.to_bytes(
                    \\fn bad() -> int:
                    \\    return add(1,
                    \\fn add(a int, b int) -> int:
                    \\    return a + b
                );
                return true;
            }
            return C.default_loader(vm_, mod, uri, res);
        }
    };
    C.setSilent(true);
    defer C.setSilent(false);

    const ok = "use defermod\nuse test\ntest.eq(1, defermod.one())\nt := defermod.T{n: 2}\ntest.eq(4, t.twice())\ntest.eq(2, defermod.last())";
    var res: C.EvalResult = undefined;
    var rep: C.Report = undefined;

    // Error recovery parses every body.
    const vm2 = C.vm_initx(zt.alloc);
    defer C.vm_deinit(vm2);
    C.vm_set_loader(vm2, @ptrCast(&S.loader));
    C.vm_set_error_recovery(vm2, true);
    try zt.eq(C.ErrorCompile, C.vm_eval(vm2, ok, &res));
    try zt.eq(4, C.vm_compile_report_count(vm2));
    var whole: [4]C.Report = undefined;
    for (&whole, 0..) |*r, i| try zt.expect(C.vm_compile_report(vm2, i, r));

    const vm = C.vm_initx(zt.alloc);
    defer C.vm_deinit(vm);
    C.vm_set_loader(vm, @ptrCast(&S.loader));
    try zt.eq(C.Success, C.vm_eval(vm, ok, &res));
    var buf: [64]u8 = undefined;
    for (whole, 1..) |exp, n| {
        const bad = try std.fmt.bufPrint(&buf, "use defermod\n_ = defermod.bad{}()", .{n});
        // A second compile that reaches the body reports the error again.
        for (0..2) |_| {
            try zt.eq(C.ErrorCompile, C.vm_eval(vm, bad, &res));
            try zt.expect(C.vm_compile_report(vm, 0, &rep));
            try zt.eq(C.ReportParseError, rep.kind);
            try zt.eqStr(C.from_bytes(exp.msg), C.from_bytes(rep.msg));
            try zt.eq(exp.line, rep.line);
            try zt.eq(exp.col, rep.col);
        }
    }

    try zt.eq(C.ErrorCompile, C.vm_eval(vm, "use unclosed", &res));
    try zt.expect(C.vm_compile_report(vm, 0, &rep));
    try zt.eq(C.ReportParseError, rep.kind);
}

test "A deferred body parses as the parse of its whole module does." {
    // Each standard module of the default loader is parsed with its bodies skipped, as a run does. Every skipped body
    // is parsed and compared with the parse of the whole module: the same statements, at the same places.
    C.setSilent(true);
    defer C.setSilent(false);
    // The uris of the chunks already compared, copied: a chunk goes with its VM.
    var seen: std.StringHashMapUnmanaged(void) = .empty;
    defer {
        var keys = seen.keyIterator();
        while (keys.next()) |k| zt.alloc.free(k.*);
        seen.deinit(zt.alloc);
    }
    var res: C.EvalResult = undefined;
    var buf: [64]u8 = undefined;
    var checked: usize = 0;
    for (cy.compiler.std_module_names()) |name| {
        const vm = C.vm_initx(zt.alloc);
        defer C.vm_deinit(vm);
        // A module that `use`s a module of the CLI (`os`) does not load here, but it is parsed.
        _ = C.vm_eval(vm, try std.fmt.bufPrint(&buf, "use {s}\n", .{name}), &res);
        const zvm: *cy.VM = @ptrCast(@alignCast(vm));
        for (zvm.compiler.chunks.items) |chunk| {
            if (chunk.parser.deferred.count() == 0) continue;
            if (seen.contains(chunk.srcUri)) continue;
            try seen.put(zt.alloc, try zt.alloc.dupe(u8, chunk.srcUri), {});
            checked += try compareDeferred(chunk);
        }
    }
    // `core` alone has hundreds.
    try zt.expect(checked > 500);
}

const BodyInfo = struct { len: usize, first: u32, last_end: u32 };

fn bodyInfo(decl: *cy.ast.FuncDecl) BodyInfo {
    const stmts = decl.stmts.slice();
    return .{ .len = stmts.len, .first = stmts[0].pos(), .last_end = stmts[stmts.len - 1].end() };
}

fn compareDeferred(chunk: *cy.Chunk) !usize {
    var lazy: std.AutoHashMapUnmanaged(u32, BodyInfo) = .empty;
    defer lazy.deinit(zt.alloc);
    var decls: std.ArrayList(*cy.ast.FuncDecl) = .empty;
    defer decls.deinit(zt.alloc);
    var it = chunk.parser.deferred.keyIterator();
    while (it.next()) |decl| try decls.append(zt.alloc, decl.*);
    for (decls.items) |decl| {
        try chunk.parser.parseDeferredBody(decl);
        try zt.expect(!decl.body_deferred);
        try lazy.put(zt.alloc, decl.pos, bodyInfo(decl));
    }

    var p: cy.Parser = undefined;
    try p.init(zt.alloc);
    defer p.deinit();
    const whole = try p.parse(chunk.src, chunk.id, .{});
    try zt.expect(!whole.has_error);
    var matched: usize = 0;
    for (whole.root.?.stmts.slice()) |stmt| try matchDecl(&lazy, stmt, &matched);
    if (matched != lazy.count()) std.debug.print("{s}: {} of {} bodies matched\n", .{ chunk.srcUri, matched, lazy.count() });
    try zt.eq(lazy.count(), matched);
    return matched;
}

fn matchDecl(lazy: *std.AutoHashMapUnmanaged(u32, BodyInfo), node: *cy.ast.Node, matched: *usize) !void {
    switch (node.type()) {
        .funcDecl => {
            const decl = node.cast(.funcDecl);
            const exp = lazy.get(decl.pos) orelse return;
            const got = bodyInfo(decl);
            if (got.len != exp.len or got.first != exp.first or got.last_end != exp.last_end) {
                std.debug.print("body at {}: whole {} {} {}, deferred {} {} {}\n", .{ decl.pos, got.len, got.first, got.last_end, exp.len, exp.first, exp.last_end });
                return error.TestUnexpectedResult;
            }
            matched.* += 1;
        },
        .template => try matchDecl(lazy, node.cast(.template).child_decl, matched),
        .trait_decl => for (node.cast(.trait_decl).funcs.slice()) |f| try matchDecl(lazy, @ptrCast(f), matched),
        else => {},
    }
}

test "cl_vm_type_def_at finds the declaration of a type and cl_vm_implementations_at what implements a trait." {
    const vm = C.vm_init();
    defer C.vm_deinit(vm);
    C.vm_set_symbol_info(vm, true);

    const src =
        \\type Shape trait:
        \\    fn area() -> int
        \\
        \\type Square:
        \\    with Shape
        \\    side int
        \\
        \\fn (&Square) area() -> int:
        \\    return self.side
        \\
        \\fn half(sq &Square, n ?Square) -> int:
        \\    return sq.side / 2
        \\
        \\var shape ^Dyn[Shape] = ^Square{side: 2}
        \\print(shape.area())
        \\
    ;
    var info: C.SymbolInfo = undefined;
    var locs: [*c]const C.Location = null;
    // Before a compile there is nothing to answer with.
    try zt.expect(!C.vm_type_def_at(vm, 0, &info));
    try zt.eq(@as(usize, 0), C.vm_implementations_at(vm, 0, &locs));

    var config = C.defaultCompileConfig();
    config.skip_codegen = true;
    try zt.eq(C.Success, C.vm_compile(vm, "main", src, config));
    const square: u32 = @intCast(std.mem.indexOf(u8, src, "type Square").?);

    // A borrow and an option lead to the type inside.
    try zt.expect(C.vm_type_def_at(vm, @intCast(std.mem.indexOf(u8, src, "sq.side /").?), &info));
    try zt.eqStr("Square", C.from_bytes(info.detail));
    try zt.eqStr("main", C.from_bytes(info.def_uri));
    try zt.eq(square, info.def_pos);
    try zt.expect(C.vm_type_def_at(vm, @intCast(std.mem.indexOf(u8, src, "n ?Square").?), &info));
    try zt.eq(square, info.def_pos);
    // The type of a field that is `int` is declared in a standard module.
    if (C.vm_type_def_at(vm, @intCast(std.mem.indexOf(u8, src, "side / 2").?), &info)) {
        try zt.expect(!std.mem.eql(u8, "main", C.from_bytes(info.def_uri)));
    }
    // Nothing is recorded in the space between two declarations.
    try zt.expect(!C.vm_type_def_at(vm, square - 1, &info));

    // The trait, then a call of its method.
    try zt.eq(@as(usize, 1), C.vm_implementations_at(vm, @intCast(std.mem.indexOf(u8, src, "Shape trait").?), &locs));
    try zt.eqStr("main", C.from_bytes(locs[0].uri));
    try zt.eq(square, locs[0].pos);
    try zt.eq(@as(usize, 1), C.vm_implementations_at(vm, @intCast(std.mem.indexOf(u8, src, "area())").?), &locs));
    try zt.eq(@as(u32, @intCast(std.mem.indexOf(u8, src, "fn (&Square) area").?)), locs[0].pos);
    // A type that is not a trait, and a place without a name.
    try zt.eq(@as(usize, 0), C.vm_implementations_at(vm, square + 5, &locs));
    try zt.expect(locs == null);

    // After a reset the answers are gone with the compile.
    C.vm_reset(vm);
    try zt.expect(!C.vm_type_def_at(vm, 0, &info));
    try zt.eq(@as(usize, 0), C.vm_implementations_at(vm, 0, &locs));
}
