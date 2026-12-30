const std = @import("std");
const stdx = @import("stdx");
const C = @import("../capi.zig");
const zt = stdx.testing;
const is_wasm = @import("util.zig").is_wasm;

test "Return from main." {
    const vm = C.vm_init();
    defer C.vm_deinit(vm);

    var res: C.EvalResult = undefined;
    _ = C.vm_eval(vm,
        \\fn main() -> int:
        \\  return 123
    , &res);
    try zt.eq(123, @as(*i64, @ptrCast(res.res)).*);
}

test "The VM owns what main returns and releases it." {
    // Leak-checking allocator. The main block does not release the result of `main`, so a heap value used to
    // stay allocated after the VM was gone. The next eval, `cl_vm_release_result` and the deinit release the
    // result.
    const vm = C.vm_initx(zt.alloc);
    defer C.vm_deinit(vm);

    var res: C.EvalResult = undefined;
    try zt.eq(C.Success, C.vm_eval(vm,
        \\fn main() -> str:
        \\  return 'abc' + '-padding-padding-padding-padding-padding'
    , &res));
    try zt.eqStr("abc-padding-padding-padding-padding-padding", C.str_bytes(@as(*C.str, @ptrCast(res.res)).*));

    // Released by the next eval. The next result holds a struct inside `!?Pair`, the last one is a closure.
    try zt.eq(C.Success, C.vm_eval(vm,
        \\type Pair:
        \\  name str
        \\  count ^int
        \\fn main() -> !?Pair:
        \\  return Pair{name: 'pair' + '-padding-padding-padding-padding-padding', count: ^3}
    , &res));
    C.vm_release_result(vm);
    // Nothing left to release.
    C.vm_release_result(vm);

    try zt.eq(C.Success, C.vm_eval(vm,
        \\type Step = fn() -> int
        \\fn main() -> Func[Step]:
        \\  n := ^5
        \\  return fn() -> int:
        \\    return n.*
    , &res));
}

test "Evals after a failed first compile." {
    // F-04. The first compile used to leave the core chunk loaded while `Compiler.cont` stayed false, so the next
    // compile loaded core again: SIGSEGV after a syntax error, `@program_init has already been declared` after a
    // sema error. Each failure kind is followed by a successful eval on the same VM.
    const vm = C.vm_initx(zt.alloc);
    defer C.vm_deinit(vm);
    C.setSilent(true);
    defer C.setSilent(false);

    var res: C.EvalResult = undefined;
    // Syntax error, twice.
    try zt.eq(C.ErrorCompile, C.vm_eval(vm, "x := ", &res));
    try zt.eq(C.ErrorCompile, C.vm_eval(vm, "x := ", &res));
    try zt.eq(C.Success, C.vm_eval(vm,
        \\use test
        \\test.eq(3, 1 + 2)
    , &res));

    // Sema error on a fresh VM.
    const vm2 = C.vm_initx(zt.alloc);
    defer C.vm_deinit(vm2);
    try zt.eq(C.ErrorCompile, C.vm_eval(vm2, "print(nope)", &res));
    {
        const summary = C.vm_compile_error_summary(vm2);
        defer C.vm_freeb(vm2, summary);
        try zt.expect(std.mem.indexOf(u8, summary, "nope") != null);
    }
    try zt.eq(C.Success, C.vm_eval(vm2,
        \\use test
        \\test.eq(3, 1 + 2)
    , &res));

    // Different uris, then a declaration from the failed eval does not block the next one.
    const vm3 = C.vm_initx(zt.alloc);
    defer C.vm_deinit(vm3);
    try zt.eq(C.ErrorCompile, C.vm_evalx(vm3, "first", "fn f() -> int:\n  return nope", C.defaultEvalConfig(), &res));
    try zt.eq(C.Success, C.vm_evalx(vm3, "second",
        \\fn f() -> int:
        \\  return 7
        \\use test
        \\test.eq(7, f())
    , C.defaultEvalConfig(), &res));

    // `cl_vm_validate` of bad source, then an eval. The compile error summary stays readable.
    const vm4 = C.vm_initx(zt.alloc);
    defer C.vm_deinit(vm4);
    try zt.eq(C.ErrorCompile, C.vm_validate(vm4, "_ = 1 +"));
    try zt.eq(C.Success, C.vm_eval(vm4, "_ = 1 + 2", &res));
    try zt.eq(C.ErrorCompile, C.vm_eval(vm4, "_ = 1 +", &res));
    {
        const summary = C.vm_compile_error_summary(vm4);
        defer C.vm_freeb(vm4, summary);
        try zt.expect(summary.len > 0);
    }
    try zt.eq(C.Success, C.vm_eval(vm4, "_ = 1 + 2", &res));

    // REPL shape: `persist_main`, a failed first input, then a local that persists.
    const vm5 = C.vm_initx(zt.alloc);
    defer C.vm_deinit(vm5);
    var config = C.defaultEvalConfig();
    config.persist_main = true;
    try zt.eq(C.ErrorCompile, C.vm_evalx(vm5, "repl", "x := ", config, &res));
    try zt.eq(C.Success, C.vm_evalx(vm5, "repl", "x := 5", config, &res));
    try zt.eq(C.Success, C.vm_evalx(vm5, "repl", "use test\ntest.eq(5, x)", config, &res));

    // A failed eval after a successful one: its declarations are not carried over (the function has no bytecode),
    // while the earlier eval's locals and functions still are.
    try zt.eq(C.Success, C.vm_evalx(vm5, "repl", "fn ok() -> int:\n  return 1", config, &res));
    try zt.eq(C.ErrorCompile, C.vm_evalx(vm5, "repl", "fn broken() -> int:\n  return nope\ntype P:\n  a int", config, &res));
    try zt.eq(C.Success, C.vm_evalx(vm5, "repl", "use test\ntest.eq(6, x + ok())", config, &res));
    try zt.eq(C.ErrorCompile, C.vm_evalx(vm5, "repl", "_ = broken()", config, &res));
    try zt.eq(C.ErrorCompile, C.vm_evalx(vm5, "repl", "_ = P{a: 1}", config, &res));
    try zt.eq(C.Success, C.vm_evalx(vm5, "repl", "use test\ntest.eq(6, x + ok())", config, &res));
}

test "A later eval of a session can first use the hooks that no earlier eval reached." {
    // The bodies of `@scope_new`, `Scope.@deinit` and the other hooks of builtin modules are checked only when IR
    // reaches them (`Compiler.needsBody`). A first eval reaches none of them. A failed eval can stop before it checks
    // the bodies (an error in the main block), or after it checked and dropped them (an error of the global
    // initializers, `global_init.check`, after `semaReachedFuncs`). The eval after it checks and generates them again.
    // wasm32-wasi has no threads for `spawn` and the scope.
    if (is_wasm) return;
    C.setSilent(true);
    defer C.setSilent(false);

    const vm = C.vm_initx(zt.alloc);
    defer C.vm_deinit(vm);
    var res: C.EvalResult = undefined;
    var config = C.defaultEvalConfig();
    config.persist_main = true;
    try zt.eq(C.Success, C.vm_evalx(vm, "repl", "x := 1", config, &res));
    const uses =
        \\fn rd(p &[]int, out ^ArrayStore[int]) -> !void:
        \\    out.append(p[0])
        \\fn go() -> !int:
        \\    xs := []int{7}
        \\    out := ^ArrayStore[int]{}
        \\    scope |s|:
        \\        s.start(rd, {&xs, out})
        \\    return out[0]
        \\fn add(a int, b int) -> int:
        \\    return a + b
        \\t := spawn add(40, 2)
        \\use test
    ;
    try zt.eq(C.ErrorCompile, C.vm_evalx(vm, "repl", uses ++ "\nnope()", config, &res));
    const late_fail =
        \\
        \\global ga int = fa()
        \\global gb int = 1
        \\fn fa() -> int:
        \\    return gb + 1
        \\_ = go()!
    ;
    try zt.eq(C.ErrorCompile, C.vm_evalx(vm, "repl", uses ++ late_fail, config, &res));
    try zt.eq(C.Success, C.vm_evalx(vm, "repl", uses ++ "\ntest.eq(7, go()!)\ntest.eq(42, t.await() + x - 1)", config, &res));
    // A scope in the main block of the next eval, after one more failure that checked the bodies.
    try zt.eq(C.ErrorCompile, C.vm_evalx(vm, "repl", late_fail, config, &res));
    const main_scope =
        \\xs2 := []int{8}
        \\out2 := ^ArrayStore[int]{}
        \\scope |s|:
        \\    s.start(rd, {&xs2, out2})
        \\test.eq(8, out2[0])
        \\test.eq(7, go()!)
    ;
    try zt.eq(C.Success, C.vm_evalx(vm, "repl", main_scope, config, &res));
}

test "A later eval of a session can first make a trait object of a type of an earlier eval." {
    // The methods that implement a trait are checked and generated only when IR makes a trait object of the type
    // (`Impl.as_object`). A type of an earlier eval, of the eval's own source or of a builtin module, then has its
    // methods generated with the main chunk of the later eval, and its vtable is filled again (`bc_emit.finishAll`).
    // A failed eval that made the trait object first leaves the methods without code. The bodies of the eval's own
    // source are all checked, so `Display` of `Duration` (core) is the method that is generated late.
    C.setSilent(true);
    defer C.setSilent(false);

    const vm = C.vm_initx(zt.alloc);
    defer C.vm_deinit(vm);
    var res: C.EvalResult = undefined;
    var config = C.defaultEvalConfig();
    config.persist_main = true;
    const decls =
        \\use time
        \\use test
        \\type Shape trait:
        \\    fn area() -> int
        \\    fn name() -> str
        \\type Sq:
        \\    with Shape
        \\    side int
        \\fn (&Sq) area() -> int:
        \\    return self.side * self.side
        \\fn (&Sq) name() -> str:
        \\    return 'sq'
        \\sq := Sq{side: 3}
        \\test.eq(sq.side, 3)
        \\d := time.millis(1500)
    ;
    try zt.eq(C.Success, C.vm_evalx(vm, "repl", decls, config, &res));
    const uses =
        \\fn total(xs &[]^Dyn[Shape]) -> int:
        \\    n := 0
        \\    for xs |x|:
        \\        n += x.area()
        \\    return n
        \\fn show(o ^Dyn[Display]) -> str:
        \\    return o.text()
        \\shapes := []^Dyn[Shape]{^Sq{side: 2}, ^Sq{side: sq.side}}
        \\
    ;
    // Fails in the main block, before the late bodies are checked.
    try zt.eq(C.ErrorCompile, C.vm_evalx(vm, "repl", uses ++ "_ = show(^d)\nnope()", config, &res));
    // Fails after the late bodies were checked (`global_init.check`): `Duration.text` is checked and dropped.
    try zt.eq(C.ErrorCompile, C.vm_evalx(vm, "repl", uses ++
        \\_ = show(^d)
        \\global aa int = g1()
        \\fn g1() -> int:
        \\    return bb + 1
        \\global bb int = 2
    , config, &res));
    try zt.eq(C.Success, C.vm_evalx(vm, "repl", uses ++
        \\test.eq(total(&shapes), 13)
        \\test.eq(shapes[0].name(), 'sq')
        \\test.eq(show(^d), '1.5s')
    , config, &res));
    try zt.eq(C.Success, C.vm_evalx(vm, "repl", "test.eq(total(&shapes), 13)\ntest.eq(show(^time.millis(2)), '2ms')", config, &res));
}

test "A later eval of a session can first reach the methods of an instance that an earlier eval made." {
    // The methods of an instance of a template of a lazy module are checked when they are reached
    // (`docs/decisions/project_lazy_instance_bodies.md`). `Box[int].show` does not compile. A trait object of
    // `Box[int]` reaches it: the eval fails, and so does the same eval again (the body is checked again, not skipped
    // as a failed body, which would leave the vtable entry without code).
    const S = struct {
        fn loader(vm_: *C.VM, mod: *C.Sym, uri: C.Bytes, res: [*c]C.LoaderResult) callconv(.c) bool {
            if (std.mem.eql(u8, C.from_bytes(uri), "boxmod")) {
                C.mod_lazy_bodies(mod);
                res[0].src = C.to_bytes(
                    \\type Show trait:
                    \\    fn show() -> str
                    \\type Box[T Any]:
                    \\    with Show
                    \\    v T
                    \\fn (&Box[]) show() -> str:
                    \\    return 'box:' + self.v
                    \\fn (&Box[]) get() -> T:
                    \\    return self.v
                    \\fn show_all(xs &[]^Dyn[Show]) -> str:
                    \\    out := ''
                    \\    for xs |x|:
                    \\        out += x.show()
                    \\    return out
                );
                return true;
            }
            return C.default_loader(vm_, mod, uri, res);
        }
    };
    C.setSilent(true);
    defer C.setSilent(false);

    const vm = C.vm_initx(zt.alloc);
    defer C.vm_deinit(vm);
    C.vm_set_loader(vm, @ptrCast(&S.loader));
    var res: C.EvalResult = undefined;
    var config = C.defaultEvalConfig();
    config.persist_main = true;
    try zt.eq(C.Success, C.vm_evalx(vm, "repl", "use boxmod\nuse test\nbi := boxmod.Box[int]{v: 1}\nbs := boxmod.Box[str]{v: 'a'}\ntest.eq(1, bi.get())", config, &res));
    // A method that the earlier eval made but did not call.
    try zt.eq(C.Success, C.vm_evalx(vm, "repl", "test.eq('a', bs.get())", config, &res));
    // The first trait object of `Box[str]`, made by a module chunk of this eval and by the main chunk.
    try zt.eq(C.Success, C.vm_evalx(vm, "repl", "xs := []^Dyn[boxmod.Show]{^bs}\ntest.eq('box:a', boxmod.show_all(&xs))", config, &res));
    const bad = "ys := []^Dyn[boxmod.Show]{^bi}\n_ = boxmod.show_all(&ys)";
    for (0..2) |_| {
        try zt.eq(C.ErrorCompile, C.vm_evalx(vm, "repl", bad, config, &res));
        const summary = C.vm_compile_error_summary(vm);
        defer C.vm_freeb(vm, summary);
        try zt.expect(std.mem.indexOf(u8, summary, "Cannot apply `+` to `str` and `int`.") != null);
    }
    try zt.eq(C.Success, C.vm_evalx(vm, "repl", "test.eq('box:abox:a', boxmod.show_all(&{^bs, ^bs}))\ntest.eq(1, bi.get())", config, &res));
}

test "An instance body that only a dropped carried body reaches fails no later compile." {
    // `W[str].get(&Box[str])` calls `Box[str].get(int)`, which does not compile. The first is left behind by a failed
    // eval and carried to the next one, which reaches the second through it. Neither is used by the next eval, so
    // their error is not its error, also when the carried body fails itself after the call.
    const S = struct {
        fn loader(vm_: *C.VM, mod: *C.Sym, uri: C.Bytes, res: [*c]C.LoaderResult) callconv(.c) bool {
            if (std.mem.eql(u8, C.from_bytes(uri), "wmod")) {
                C.mod_lazy_bodies(mod);
                res[0].src = C.to_bytes(
                    \\type Box[T Any]:
                    \\    v T
                    \\fn (&Box[]) get() -> T:
                    \\    return self.v
                    \\fn (&Box[]) get(n int) -> T:
                    \\    return -self.v
                    \\type W[T Any]:
                    \\    v T
                    \\fn (&W[]) get() -> T:
                    \\    return self.v
                    \\fn (&W[]) get(b &Box[str]) -> T:
                    \\    return b.get(1)
                    \\type V[T Any]:
                    \\    v T
                    \\fn (&V[]) get() -> T:
                    \\    return self.v
                    \\fn (&V[]) get(b &Box[str]) -> T:
                    \\    _ = b.get(1)
                    \\    return -self.v
                );
                return true;
            }
            return C.default_loader(vm_, mod, uri, res);
        }
    };
    C.setSilent(true);
    defer C.setSilent(false);

    var res: C.EvalResult = undefined;
    var config = C.defaultEvalConfig();
    config.persist_main = true;
    for ([_][]const u8{ "W", "V" }) |name| {
        const vm = C.vm_initx(zt.alloc);
        defer C.vm_deinit(vm);
        C.vm_set_loader(vm, @ptrCast(&S.loader));
        try zt.eq(C.Success, C.vm_evalx(vm, "repl", "use wmod\nb := wmod.Box[str]{v: 'a'}\n_ = b.get()", config, &res));
        var buf: [128]u8 = undefined;
        const src = try std.fmt.bufPrint(&buf, "w := wmod.{s}[str]{{v: 'a'}}\n_ = w.get()\n_ = nope", .{name});
        try zt.eq(C.ErrorCompile, C.vm_evalx(vm, "repl", src, config, &res));
        try zt.eq(C.Success, C.vm_evalx(vm, "repl", "_ = 2", config, &res));
        // A use of this eval checks the body and reports its error.
        try zt.eq(C.ErrorCompile, C.vm_evalx(vm, "repl", "_ = b.get(1)", config, &res));
        const summary = C.vm_compile_error_summary(vm);
        defer C.vm_freeb(vm, summary);
        try zt.expect(std.mem.indexOf(u8, summary, "Cannot find the symbol `-` for `str`.") != null);
        try zt.eq(C.Success, C.vm_evalx(vm, "repl", "use test\ntest.eq('a', b.get())", config, &res));
    }
}

test "A carried body that makes a trait object of a type with a dropped method is dropped." {
    // `W[str].get(Box[int])` makes a trait object of `Box[int]`, whose `show` does not compile. A failed eval leaves
    // the first behind, and the next compile drops `show` and so the carried body too. The eval that calls it then
    // gets the error of `show`; it once ran without code for `show` and panicked.
    const S = struct {
        fn loader(vm_: *C.VM, mod: *C.Sym, uri: C.Bytes, res: [*c]C.LoaderResult) callconv(.c) bool {
            if (std.mem.eql(u8, C.from_bytes(uri), "tmod")) {
                C.mod_lazy_bodies(mod);
                res[0].src = C.to_bytes(
                    \\type Show trait:
                    \\    fn show() -> str
                    \\type Box[T Any]:
                    \\    with Show
                    \\    v T
                    \\fn (&Box[]) show() -> str:
                    \\    return 'box:' + self.v
                    \\fn (&Box[]) get() -> T:
                    \\    return self.v
                    \\fn show_all(xs &[]^Dyn[Show]) -> str:
                    \\    out := ''
                    \\    for xs |x|:
                    \\        out += x.show()
                    \\    return out
                    \\type W[T Any]:
                    \\    v T
                    \\fn (&W[]) get() -> T:
                    \\    return self.v
                    \\fn (&W[]) get(b Box[int]) -> str:
                    \\    xs := []^Dyn[Show]{^b}
                    \\    return show_all(&xs)
                );
                return true;
            }
            return C.default_loader(vm_, mod, uri, res);
        }
    };
    C.setSilent(true);
    defer C.setSilent(false);

    var res: C.EvalResult = undefined;
    var config = C.defaultEvalConfig();
    config.persist_main = true;
    // `show` fails first in the compile after the failed eval, or in an eval before it.
    const befores = [_][]const u8{ "", "_ = 2", "xs := []^Dyn[tmod.Show]{^bi}" };
    for (befores, 0..) |before, i| {
        const vm = C.vm_initx(zt.alloc);
        defer C.vm_deinit(vm);
        C.vm_set_loader(vm, @ptrCast(&S.loader));
        try zt.eq(C.Success, C.vm_evalx(vm, "repl", "use tmod\nbi := tmod.Box[int]{v: 1}\n_ = bi.get()", config, &res));
        if (i == 2) try zt.eq(C.ErrorCompile, C.vm_evalx(vm, "repl", before, config, &res));
        try zt.eq(C.ErrorCompile, C.vm_evalx(vm, "repl", "w := tmod.W[str]{v: 'a'}\n_ = w.get()\n_ = nope", config, &res));
        if (i == 1) try zt.eq(C.Success, C.vm_evalx(vm, "repl", before, config, &res));
        for (0..2) |_| {
            try zt.eq(C.ErrorCompile, C.vm_evalx(vm, "repl", "w2 := tmod.W[str]{v: 'a'}\n_ = w2.get(bi)", config, &res));
            const summary = C.vm_compile_error_summary(vm);
            defer C.vm_freeb(vm, summary);
            try zt.expect(std.mem.indexOf(u8, summary, "Cannot apply `+` to `str` and `int`.") != null);
        }
        try zt.eq(C.Success, C.vm_evalx(vm, "repl", "use test\ntest.eq(1, bi.get())", config, &res));
    }
}

test "Error recovery reports the error of a body that failed in an earlier eval of a session again." {
    // A run checks a failed instance body again where it is called and reports its error. So does error recovery.
    const S = struct {
        fn loader(vm_: *C.VM, mod: *C.Sym, uri: C.Bytes, res: [*c]C.LoaderResult) callconv(.c) bool {
            if (std.mem.eql(u8, C.from_bytes(uri), "rmod")) {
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

    var res: C.EvalResult = undefined;
    var config = C.defaultEvalConfig();
    config.persist_main = true;
    for ([_]bool{ false, true }) |recover| {
        const vm = C.vm_initx(zt.alloc);
        defer C.vm_deinit(vm);
        C.vm_set_loader(vm, @ptrCast(&S.loader));
        C.vm_set_error_recovery(vm, recover);
        try zt.eq(C.Success, C.vm_evalx(vm, "repl", "use rmod\nb := rmod.Box[str]{v: 'a'}", config, &res));
        for (0..2) |_| {
            try zt.eq(C.ErrorCompile, C.vm_evalx(vm, "repl", "_ = b.get(1)", config, &res));
            const summary = C.vm_compile_error_summary(vm);
            defer C.vm_freeb(vm, summary);
            try zt.expect(std.mem.indexOf(u8, summary, "Cannot find the symbol `-` for `str`.") != null);
        }
    }
}

test "Private symbols of an earlier eval stay visible to the next eval of the same session." {
    // F-30. `-` symbols are visible to the chunk that declares them. The main chunks of a `persist_main` session
    // share one `srcUri`, so a method or field declared private in one eval is still reachable from the next one.
    C.setSilent(true);
    defer C.setSilent(false);

    var res: C.EvalResult = undefined;
    const vm = C.vm_initx(zt.alloc);
    defer C.vm_deinit(vm);
    var config = C.defaultEvalConfig();
    config.persist_main = true;
    try zt.eq(C.Success, C.vm_evalx(vm, "repl", "type Foo:\n  -b int = 1\n-fn (&Foo) m() -> int:\n  return self.b\n-fn s() -> int:\n  return 4", config, &res));
    try zt.eq(C.Success, C.vm_evalx(vm, "repl", "use test\nf := Foo{}\ntest.eq(f.m() + f.b + s(), 6)", config, &res));
}

test "A global initializer can call a function that reads a global of an earlier eval." {
    // F-88. The globals of an earlier eval are initialized, so the check of global initializers does not count them.
    // An initializer that reaches a global of its own eval too early is a compile error, and the session goes on.
    C.setSilent(true);
    defer C.setSilent(false);

    var res: C.EvalResult = undefined;
    const vm = C.vm_initx(zt.alloc);
    defer C.vm_deinit(vm);
    var config = C.defaultEvalConfig();
    config.persist_main = true;
    try zt.eq(C.Success, C.vm_evalx(vm, "repl", "global base int = 7\nfn get() -> int:\n  return base", config, &res));
    try zt.eq(C.Success, C.vm_evalx(vm, "repl", "use test\nglobal next int = get() + 1\ntest.eq(8, next)", config, &res));
    try zt.eq(C.ErrorCompile, C.vm_evalx(vm, "repl", "global a int = peek()\nglobal b int = 1\nfn peek() -> int:\n  return b", config, &res));
    const summary = C.vm_compile_error_summary(vm);
    defer C.vm_freeb(vm, summary);
    try zt.expect(std.mem.indexOf(u8, summary, "The initializer of `a` can reach `peek`") != null);
    try zt.eq(C.Success, C.vm_evalx(vm, "repl", "use test\ntest.eq(8, next)\ntest.eq(7, get())", config, &res));
}

test "A global that holds heap values lives through a session, until a panic." {
    // The end of an input used to deinitialize the globals, and the next input used freed memory (N-134).
    const S = struct {
        fn loader(vm_: *C.VM, mod: *C.Sym, uri: C.Bytes, res: [*c]C.LoaderResult) callconv(.c) bool {
            if (std.mem.eql(u8, C.from_bytes(uri), "gmod")) {
                res[0].src = C.to_bytes("global names []str = {}\nfn add(s str) -> int:\n  names << s\n  return names.len()");
                return true;
            }
            return C.default_loader(vm_, mod, uri, res);
        }
    };
    C.setSilent(true);
    defer C.setSilent(false);

    var res: C.EvalResult = undefined;
    const vm = C.vm_initx(zt.alloc);
    defer C.vm_deinit(vm);
    C.vm_set_loader(vm, @ptrCast(&S.loader));
    var config = C.defaultEvalConfig();
    config.persist_main = true;
    try zt.eq(C.Success, C.vm_evalx(vm, "repl", "use gmod\nglobal xs []str = {'a'}\nglobal n int = 1\n_ = gmod.add('x')", config, &res));
    try zt.eq(C.Success, C.vm_evalx(vm, "repl", "xs << 'b'\nn += 1\n_ = gmod.add('y')", config, &res));
    try zt.eq(C.Success, C.vm_evalx(vm, "repl", "use test\ntest.eq({'a', 'b'}, xs)\ntest.eq(3, gmod.add('z'))", config, &res));

    // A panic frees the heap. The global is gone until it is declared again. A global without heap values stays.
    try zt.eq(C.ErrorPanic, C.vm_evalx(vm, "repl", "panic('stop')", config, &res));
    try zt.eq(C.ErrorPanic, C.vm_evalx(vm, "repl", "xs << 'c'", config, &res));
    {
        const summary = C.thread_panic_summary(C.vm_main_thread(vm));
        defer C.vm_freeb(vm, summary);
        try zt.expect(std.mem.indexOf(u8, summary, "Cannot use the global `xs`: an earlier panic freed its value.") != null);
    }
    try zt.eq(C.Success, C.vm_evalx(vm, "repl", "use test\nglobal xs []str = {}\nxs << 'd'\ntest.eq({'d'}, xs)\ntest.eq(2, n)", config, &res));

    // Without a session, the globals of an imported module end with the program that loaded it.
    const vm2 = C.vm_initx(zt.alloc);
    defer C.vm_deinit(vm2);
    C.vm_set_loader(vm2, @ptrCast(&S.loader));
    try zt.eq(C.Success, C.vm_eval(vm2, "use gmod\n_ = gmod.add('x')", &res));
    try zt.eq(C.ErrorPanic, C.vm_eval(vm2, "use gmod\n_ = gmod.add('x')", &res));
    // A reset VM loads the module again.
    C.vm_reset(vm2);
    try zt.eq(C.Success, C.vm_eval(vm2, "use gmod\n_ = gmod.add('x')", &res));
}

test "cl_vm_validate checks against the session without resetting it." {
    // F-05. `cl_vm_validate` used to call `resetVM`: the persisted locals and declarations of a REPL session were
    // gone, and a validate that failed left the half-built first compile for the next eval (F-04's crash).
    // Now it compiles against the current session like an eval that is never run, and keeps none of its own
    // declarations.
    const S = struct {
        fn loader(vm_: *C.VM, mod: *C.Sym, uri: C.Bytes, res: [*c]C.LoaderResult) callconv(.c) bool {
            if (std.mem.eql(u8, C.from_bytes(uri), "gmod")) {
                res[0].src = C.to_bytes(
                    \\global counter int = 10
                    \\fn get() -> int:
                    \\  return counter
                    \\fn bump():
                    \\  counter += 1
                );
                return true;
            }
            return C.default_loader(vm_, mod, uri, res);
        }
    };
    C.setSilent(true);
    defer C.setSilent(false);

    var res: C.EvalResult = undefined;
    var config = C.defaultEvalConfig();
    config.persist_main = true;

    // A REPL session: a persisted local survives a good and a bad validate, and the compile error summary of the
    // bad one is readable.
    const vm = C.vm_initx(zt.alloc);
    defer C.vm_deinit(vm);
    try zt.eq(C.Success, C.vm_evalx(vm, "repl", "x := 5\nx", config, &res));
    try zt.eq(5, @as(*i64, @ptrCast(@alignCast(res.res))).*);
    try zt.eq(C.Success, C.vm_validate(vm, "_ = x + 1"));
    // The eval result the host still holds is untouched.
    try zt.eq(5, @as(*i64, @ptrCast(@alignCast(res.res))).*);
    try zt.eq(C.ErrorCompile, C.vm_validate(vm, "_ = x +"));
    {
        const summary = C.vm_compile_error_summary(vm);
        defer C.vm_freeb(vm, summary);
        try zt.expect(summary.len > 0);
    }
    try zt.eq(C.ErrorCompile, C.vm_validate(vm, "_ = nope"));
    {
        const summary = C.vm_compile_error_summary(vm);
        defer C.vm_freeb(vm, summary);
        try zt.expect(std.mem.indexOf(u8, summary, "nope") != null);
    }
    try zt.eq(C.Success, C.vm_evalx(vm, "repl", "use test\ntest.eq(5, x)", config, &res));

    // Declarations of a validated source are not kept: the next eval neither sees them nor fails on them.
    try zt.eq(C.Success, C.vm_validate(vm, "fn v() -> int:\n  return 1\ntype Q:\n  a int\ny := 7\n_ = v() + Q{a: 1}.a + y"));
    try zt.eq(C.ErrorCompile, C.vm_evalx(vm, "repl", "_ = v()", config, &res));
    try zt.eq(C.ErrorCompile, C.vm_evalx(vm, "repl", "_ = Q{a: 1}", config, &res));
    try zt.eq(C.ErrorCompile, C.vm_evalx(vm, "repl", "_ = y", config, &res));
    try zt.eq(C.Success, C.vm_evalx(vm, "repl", "fn v() -> int:\n  return 2\ntype Q:\n  a int\ny := 8", config, &res));
    try zt.eq(C.Success, C.vm_evalx(vm, "repl", "use test\ntest.eq(15, x + v() + Q{a: 0}.a + y)", config, &res));

    // Declarations from earlier evals are still visible to a validate.
    try zt.eq(C.Success, C.vm_validate(vm, "_ = v() + Q{a: x}.a + y"));
    try zt.eq(C.ErrorCompile, C.vm_validate(vm, "_ = v(1)"));

    // A validate on a fresh VM, then evals.
    const vm2 = C.vm_initx(zt.alloc);
    defer C.vm_deinit(vm2);
    try zt.eq(C.Success, C.vm_validate(vm2, "fn f() -> int:\n  return 1\n_ = f()"));
    try zt.eq(C.ErrorCompile, C.vm_evalx(vm2, "repl", "_ = f()", config, &res));
    try zt.eq(C.Success, C.vm_evalx(vm2, "repl", "x := 5", config, &res));
    try zt.eq(C.Success, C.vm_evalx(vm2, "repl", "use test\ntest.eq(5, x)", config, &res));

    // A module first loaded by a validate is initialized by the next eval that runs: its extern functions are
    // bound (`math`) and its globals are initialized (`gmod`).
    const vm3 = C.vm_initx(zt.alloc);
    defer C.vm_deinit(vm3);
    C.vm_set_loader(vm3, @ptrCast(&S.loader));
    try zt.eq(C.Success, C.vm_validate(vm3, "use math\nuse gmod\n_ = math.sqrt(16.0) + float(gmod.get())"));
    try zt.eq(C.Success, C.vm_evalx(vm3, "repl",
        \\use math
        \\use gmod
        \\use test
        \\test.eq(4.0, math.sqrt(16.0))
        \\test.eq(10, gmod.get())
        \\gmod.bump()
        \\test.eq(11, gmod.get())
    , config, &res));
    // The module is not initialized twice.
    try zt.eq(C.Success, C.vm_evalx(vm3, "repl", "use gmod\nuse test\ntest.eq(11, gmod.get())", config, &res));

    // Without `persist_main` the same holds for a plain eval sequence.
    const vm4 = C.vm_initx(zt.alloc);
    defer C.vm_deinit(vm4);
    try zt.eq(C.Success, C.vm_eval(vm4, "use test\ntest.eq(1, 1)", &res));
    try zt.eq(C.Success, C.vm_validate(vm4, "use math\n_ = math.floor(1.5)"));
    try zt.eq(C.ErrorCompile, C.vm_validate(vm4, "use math\n_ = math.floor('a')"));
    try zt.eq(C.Success, C.vm_eval(vm4, "use math\nuse test\ntest.eq(1.0, math.floor(1.5))", &res));
}

test "Eval without main after an eval with main." {
    const vm = C.vm_init();
    defer C.vm_deinit(vm);

    var res: C.EvalResult = undefined;
    try zt.eq(C.Success, C.vm_eval(vm,
        \\fn main() -> int:
        \\  return 123
    , &res));
    try zt.eq(C.Success, C.vm_eval(vm,
        \\a := 1
    , &res));
}

test "persist_main keeps top level funcs across evals." {
    const vm = C.vm_init();
    defer C.vm_deinit(vm);

    var config = C.defaultEvalConfig();
    config.persist_main = true;
    var res: C.EvalResult = undefined;
    try zt.eq(C.Success, C.vm_evalx(vm, "repl",
        \\fn foo() -> int:
        \\  return 123
    , config, &res));
    try zt.eq(C.Success, C.vm_evalx(vm, "repl",
        \\fn main() -> int:
        \\  return foo()
    , config, &res));
    try zt.eq(123, @as(*i64, @ptrCast(res.res)).*);
}

test "A lambda that an overload did not take leaves nothing behind in a session." {
    // The lambda is checked for each overload. The lambdas that are dropped are not generated, in this eval or in the
    // evals that follow, and they are freed with the session (leak-checking allocator).
    C.setSilent(true);
    defer C.setSilent(false);

    const vm = C.vm_initx(zt.alloc);
    defer C.vm_deinit(vm);

    var config = C.defaultEvalConfig();
    config.persist_main = true;
    var res: C.EvalResult = undefined;
    try zt.eq(C.Success, C.vm_evalx(vm, "repl",
        \\fn pick(x int, f fn(int) -> str) -> str:
        \\  return 'str %{f(x)}'
        \\fn pick(x int, f fn(int) -> int) -> str:
        \\  return 'int %{f(x)}'
        \\fn ap(x int, f fn(int) -> int) -> int:
        \\  return f(x)
        \\use test
        \\test.eq('int 12', pick(1, |x| if (x > 0) ap(x, |y| y + 11) else 0))
    , config, &res));
    try zt.eq(C.Success, C.vm_evalx(vm, "repl",
        \\use test
        \\r := pick(1, |x|):
        \\  if x > 5:
        \\    return 3
        \\  return ap(x, |y| y + 1)
        \\test.eq('int 2', r)
    , config, &res));
    // No overload takes the lambda: the eval fails and the session goes on.
    try zt.eq(C.ErrorCompile, C.vm_evalx(vm, "repl", "_ = pick(1, |x| if (x > 0) 1.5 else ap(x, |y| y))", config, &res));
    try zt.eq(C.Success, C.vm_evalx(vm, "repl", "use test\ntest.eq('int 3', pick(2, |x| ap(x, |y| y + 1)))\ntest.eq('int 2', r)", config, &res));
}

test "An argument that an overload with template parameters did not take leaves nothing behind in a session." {
    // For the overload that infers its template parameters, the lambda is checked to its end. It is dropped when its
    // type does not have the form of the parameter. A literal that an overload cannot take is not made.
    C.setSilent(true);
    defer C.setSilent(false);

    const vm = C.vm_initx(zt.alloc);
    defer C.vm_deinit(vm);

    var config = C.defaultEvalConfig();
    config.persist_main = true;
    var res: C.EvalResult = undefined;
    try zt.eq(C.Success, C.vm_evalx(vm, "repl",
        \\fn opt(x %T, f fn(T) -> ?%U) -> str:
        \\  return 'option'
        \\fn opt(x float, f fn(float) -> float) -> str:
        \\  return 'float %{f(x)}'
        \\fn ap(x float, f fn(float) -> float) -> float:
        \\  return f(x)
        \\fn tag(x %T, y str) -> str:
        \\  return 'str'
        \\fn tag(x int, y ?[]int) -> str:
        \\  return 'option'
        \\use test
        \\test.eq('float 3.0', opt(1, |x| ap(x, |y| y + 2)))
        \\test.eq('option', tag(1, none))
        \\test.eq('option', tag(1, {1, 2}))
    , config, &res));
    try zt.eq(C.Success, C.vm_evalx(vm, "repl",
        \\use test
        \\k := ^1.5
        \\test.eq('float 2.0', opt(1, fn(x float) -> float => ap(x, |y| y * 2)))
    , config, &res));
    // No overload takes the arguments: the eval fails and the session goes on.
    try zt.eq(C.ErrorCompile, C.vm_evalx(vm, "repl", "_ = opt('a', |x| ap(1, |y| y))", config, &res));
    try zt.eq(C.ErrorCompile, C.vm_evalx(vm, "repl", "_ = tag(1, true)", config, &res));
    try zt.eq(C.Success, C.vm_evalx(vm, "repl", "use test\ntest.eq('float 4.0', opt(2, |x| ap(x, |y| y + 2)))", config, &res));
}

test "persist_main returns the last top level expression as the eval result." {
    // Leak-checking allocator: the VM owns a copy of each result until the next eval or deinit.
    const vm = C.vm_initx(zt.alloc);
    defer C.vm_deinit(vm);

    var config = C.defaultEvalConfig();
    config.persist_main = true;
    var res: C.EvalResult = undefined;
    try zt.eq(C.Success, C.vm_evalx(vm, "repl", "1 + 2", config, &res));
    try zt.eq(@as(C.TypeId, @intCast(C.TypeI64)), res.res_t);
    try zt.eq(3, @as(*i64, @ptrCast(res.res)).*);

    // A local as the result stays usable afterwards.
    try zt.eq(C.Success, C.vm_evalx(vm, "repl", "s := 'abc' + 'd'\ns", config, &res));
    try zt.eq(@as(C.TypeId, @intCast(C.TypeStr)), res.res_t);
    try zt.eqStr("abcd", C.str_bytes(@as(*C.str, @ptrCast(res.res)).*));
    try zt.eq(C.Success, C.vm_evalx(vm, "repl", "s + '!'", config, &res));
    try zt.eqStr("abcd!", C.str_bytes(@as(*C.str, @ptrCast(res.res)).*));

    // A statement without a value gives no result.
    try zt.eq(C.Success, C.vm_evalx(vm, "repl", "_ = s.len()", config, &res));
    try zt.eq(@as(C.TypeId, @intCast(C.TypeVoid)), res.res_t);
    try zt.eq(C.Success, C.vm_evalx(vm, "repl", "x := 1", config, &res));
    try zt.eq(@as(C.TypeId, @intCast(C.TypeVoid)), res.res_t);

    // The previous result is released by the next eval and the local is intact.
    try zt.eq(C.Success, C.vm_evalx(vm, "repl", "use test\ntest.eq('abcd', s)\ns.len() + x", config, &res));
    try zt.eq(5, @as(*i64, @ptrCast(res.res)).*);

    // A local that cannot be copied is shown as it is and keeps its value.
    try zt.eq(C.Success, C.vm_evalx(vm, "repl", "m := Map[str, int]{}\nm['a'] = 1\nm", config, &res));
    try zt.eq(true, res.res_t != @as(C.TypeId, @intCast(C.TypeVoid)));
    try zt.eq(C.Success, C.vm_evalx(vm, "repl", "m['a'] + 1", config, &res));
    try zt.eq(2, @as(*i64, @ptrCast(res.res)).*);
}

test "persist_main keeps main locals across evals." {
    // Leak-checking allocator: restored values are moved, not copied, and a panic drops the saves.
    const vm = C.vm_initx(zt.alloc);
    defer C.vm_deinit(vm);

    var config = C.defaultEvalConfig();
    config.persist_main = true;
    var res: C.EvalResult = undefined;
    try zt.eq(C.Success, C.vm_evalx(vm, "repl",
        \\type P:
        \\  n int
        \\  name str
        \\fn depth(n int) -> int:
        \\  return if (n == 0) 0 else 1 + depth(n - 1)
        \\x := 5
        \\s := 'abcdefghijklmnopqrstuvwxyz' + '0123456789'
        \\p := P{n: 1, name: s + '!'}
        \\-- Grows the stack after the locals were declared.
        \\_ = depth(20000)
    , config, &res));
    try zt.eq(C.Success, C.vm_evalx(vm, "repl",
        \\use test
        \\test.eq(5, x)
        \\test.eq(36, s.len())
        \\test.eq(37, p.name.len())
        \\x = x + 1
        \\p.n += 1
    , config, &res));
    try zt.eq(C.Success, C.vm_evalx(vm, "repl",
        \\use test
        \\test.eq(6, x)
        \\test.eq(2, p.n)
        \\-- Redeclaring releases the previous value.
        \\s := 10
        \\test.eq(10, s)
    , config, &res));
    // The expected errors would print error traces.
    C.setSilent(true);
    defer C.setSilent(false);
    // A compile error keeps the saves.
    try zt.eq(C.ErrorCompile, C.vm_evalx(vm, "repl", "undefined_thing", config, &res));
    try zt.eq(C.Success, C.vm_evalx(vm, "repl",
        \\use test
        \\test.eq(6, x)
    , config, &res));
    // A top level borrow would point at the old stack slot after the next eval grows the stack, and a
    // `[&]T{...}` literal borrows a hidden vector that is not carried over. Borrows inside a block are fine.
    try zt.eq(C.ErrorCompile, C.vm_evalx(vm, "repl", "sp := [&]int{1, 2}", config, &res));
    try zt.eq(C.ErrorCompile, C.vm_evalx(vm, "repl", "r := &x", config, &res));
    try zt.eq(C.ErrorCompile, C.vm_evalx(vm, "repl",
        \\v := [2]int{1, 2}
        \\sp := v[0..2]
    , config, &res));
    try zt.eq(C.Success, C.vm_evalx(vm, "repl",
        \\if true:
        \\  r := &x
        \\  sp := [&]int{1, 2}
        \\  test.eq(6, r.*)
        \\  test.eq(2, sp[1])
    , config, &res));
    // A panic frees the heap, so the saves are dropped.
    try zt.eq(C.ErrorPanic, C.vm_evalx(vm, "repl", "panic('boom')", config, &res));
    try zt.eq(C.ErrorCompile, C.vm_evalx(vm, "repl", "print(x)", config, &res));
}

test "persist_main: a top level local moves with `move` only, and a moved one is gone for the next eval." {
    // The next eval restores every tracked main local and does not know what the earlier evals moved. An implicit
    // move (`eat(a)`) left `a` readable after its buffer was freed. Leak-checking allocator.
    const vm = C.vm_initx(zt.alloc);
    defer C.vm_deinit(vm);
    C.setSilent(true);
    defer C.setSilent(false);

    var config = C.defaultEvalConfig();
    config.persist_main = true;
    var res: C.EvalResult = undefined;
    try zt.eq(C.Success, C.vm_evalx(vm, "repl",
        \\use test
        \\type Box:
        \\    xs Array[str]
        \\    n int
        \\fn eat(x Array[str]) -> int:
        \\    return x.len()
        \\fn long(n int) -> str:
        \\    return 'abcdefghijklmnopqrstuvwxyz' + str(n)
        \\a := Array[str]{long(1), long(2)}
        \\bx := Box{xs: Array[str]{long(3)}, n: 1}
    , config, &res));

    // No implicit move of a top level local: as an argument, as an initializer, from a branch, of a member.
    const implicit = [_][]const u8{
        "test.eq(2, eat(a))",
        "b := a",
        "if a.len() == 2:\n    test.eq(2, eat(a))",
    };
    for (implicit) |src| {
        try zt.eq(C.ErrorCompile, C.vm_evalx(vm, "repl", src, config, &res));
        const summary = C.vm_compile_error_summary(vm);
        defer C.vm_freeb(vm, summary);
        try zt.expect(std.mem.indexOf(u8, summary, "The top level variable `a` of the REPL does not move without `move`: later inputs read it. Write `move a`") != null);
    }
    try zt.eq(C.ErrorCompile, C.vm_evalx(vm, "repl", "test.eq(1, eat(bx.xs))", config, &res));
    {
        const summary = C.vm_compile_error_summary(vm);
        defer C.vm_freeb(vm, summary);
        try zt.expect(std.mem.indexOf(u8, summary, "A member of the top level variable `bx` of the REPL does not move") != null);
    }
    try zt.eq(C.ErrorCompile, C.vm_evalx(vm, "repl", "c := move bx.xs", config, &res));
    {
        const summary = C.vm_compile_error_summary(vm);
        defer C.vm_freeb(vm, summary);
        try zt.expect(std.mem.indexOf(u8, summary, "Cannot move a member of the top level variable `bx` of the REPL") != null);
    }
    // The failed inputs moved nothing.
    try zt.eq(C.Success, C.vm_evalx(vm, "repl", "test.eq(2, a.len())\ntest.eq(27, a[0].len())\ntest.eq(1, bx.xs.len())", config, &res));

    // A local of a function or of a nested block ends with the input and moves as in a script.
    try zt.eq(C.Success, C.vm_evalx(vm, "repl",
        \\fn f() -> int:
        \\    q := Array[str]{long(4)}
        \\    return eat(q)
        \\test.eq(1, f())
        \\if a.len() == 2:
        \\    q := Array[str]{long(5), long(6)}
        \\    test.eq(2, eat(q))
    , config, &res));

    // `move` gives the value away. The local is not restored, and the later evals say that it was moved.
    try zt.eq(C.Success, C.vm_evalx(vm, "repl", "b := move a\ntest.eq(2, b.len())", config, &res));
    try zt.eq(C.ErrorCompile, C.vm_evalx(vm, "repl", "test.eq(2, a.len())", config, &res));
    {
        const summary = C.vm_compile_error_summary(vm);
        defer C.vm_freeb(vm, summary);
        try zt.expect(std.mem.indexOf(u8, summary, "`a` was moved by an earlier input.") != null);
    }
    try zt.eq(C.Success, C.vm_evalx(vm, "repl", "test.eq(27, b[0].len())\ntest.eq(1, bx.n)", config, &res));
    // A restored local that a branch moves is gone as well. The other branch destructs it.
    try zt.eq(C.Success, C.vm_evalx(vm, "repl", "if bx.n == 1:\n    test.eq(2, eat(move b))", config, &res));
    try zt.eq(C.ErrorCompile, C.vm_evalx(vm, "repl", "test.eq(2, b.len())", config, &res));
    try zt.eq(C.Success, C.vm_evalx(vm, "repl", "d := Array[str]{long(7)}\nif bx.n == 2:\n    test.eq(1, eat(move d))", config, &res));
    try zt.eq(C.ErrorCompile, C.vm_evalx(vm, "repl", "test.eq(1, d.len())", config, &res));
    // An assignment does not give a moved top level local a value again. A local of a function or a block gets one.
    try zt.eq(C.Success, C.vm_evalx(vm, "repl", "fn same(x Array[str]) -> Array[str]:\n    return x\ng := Array[str]{long(9)}", config, &res));
    try zt.eq(C.ErrorCompile, C.vm_evalx(vm, "repl", "h := move g\ng = Array[str]{long(10)}", config, &res));
    {
        const summary = C.vm_compile_error_summary(vm);
        defer C.vm_freeb(vm, summary);
        try zt.expect(std.mem.indexOf(u8, summary, "Cannot assign to the top level variable `g` of the REPL after it was moved. Declare it again with `g := ...`.") != null);
    }
    try zt.eq(C.ErrorCompile, C.vm_evalx(vm, "repl", "g = same(move g)", config, &res));
    try zt.eq(C.Success, C.vm_evalx(vm, "repl",
        \\test.eq(1, g.len())
        \\if bx.n == 1:
        \\    q := Array[str]{long(11)}
        \\    q = same(q)
        \\    for 0..2:
        \\        q = same(q)
        \\    test.eq(28, q[0].len())
        \\t := same(move g)
        \\g := move t
    , config, &res));
    try zt.eq(C.Success, C.vm_evalx(vm, "repl", "test.eq(1, g.len())", config, &res));
    // The name can be declared again, and the other locals are kept.
    try zt.eq(C.Success, C.vm_evalx(vm, "repl", "a := Array[str]{long(8)}\ne := move a\na := 3", config, &res));
    try zt.eq(C.Success, C.vm_evalx(vm, "repl", "test.eq(3, a)\ntest.eq(1, e.len())\ntest.eq(1, bx.xs.len())", config, &res));
}

test "Multiple evals with same VM." {
    const vm = C.vm_init();
    defer C.vm_deinit(vm);

    const src =
        \\use test
        \\a := 1
        \\test.eq(a, 1)
        ;

    var eval_res: C.EvalResult = undefined;
    var res = C.vm_eval(vm, src, &eval_res);
    try zt.eq(C.Success, res);

    res = C.vm_eval(vm, src, &eval_res);
    try zt.eq(C.Success, res);

    res = C.vm_eval(vm, src, &eval_res);
    try zt.eq(C.Success, res);
}

test "A compile that fails leaves no state that the next compile trips on." {
    // tars-agent M0: a closure that captures a local fails to compile, and the next compile of the same VM
    // crashed. A host module whose source fails to compile crashed the third eval that used it.
    const S = struct {
        fn loader(vm_: *C.VM, mod: *C.Sym, uri: C.Bytes, res: [*c]C.LoaderResult) callconv(.c) bool {
            if (std.mem.eql(u8, C.from_bytes(uri), "badmod")) {
                res[0].src = C.to_bytes(
                    \\fn read(path str) -> !str:
                    \\    return undefined_thing
                );
                return true;
            }
            return C.default_loader(vm_, mod, uri, res);
        }
    };
    C.setSilent(true);
    defer C.setSilent(false);

    var res: C.EvalResult = undefined;
    const bad = [_][]const u8{
        // A closure that captures a local. The instance of `sort` is made, its body is not checked.
        \\names := []str{'a', 'b'}
        \\counts := Map[str, int]{}
        \\names.sort(|a, b| counts[a] > counts[b])
        ,
        // New template instances, then an error in the main block.
        \\m := Map[int, str]{}
        \\m[1] = 'a'
        \\l := []float{1.0}
        \\l.sort(|a, b| a < b)
        \\_ = nope
        ,
        // An error in a function body after the main block expanded templates.
        \\type P:
        \\    a int
        \\fn f() -> int:
        \\    return nope
        \\ps := []P{P{a: 1}}
        \\o := ?[]str(none)
        \\_ = f()
        ,
        // A syntax error.
        \\x := (
        ,
        // A module with extern functions, loaded first by the failed compile.
        \\use math
        \\_ = math.sqrt(4.0) + nope
    };
    const good = [_][]const u8{
        \\counts := Map[str, int]{}
        \\counts['a'] = 1
        \\print(counts['a'])
        ,
        \\use test
        \\names := []str{'b', 'a'}
        \\names.sort(|a, b| a.less(b))
        \\test.eq(names[0], 'a')
        ,
        \\use test
        \\m := Map[int, str]{}
        \\m[1] = 'a'
        \\l := []float{2.0, 1.0}
        \\l.sort(|a, b| a < b)
        \\test.eq(l[0], 1.0)
        \\test.eq(m[1], 'a')
        ,
        \\use test
        \\o := ?[]str(none)
        \\test.eq(o == none, true)
        \\type P:
        \\    a int
        \\ps := []P{P{a: 1}}
        \\test.eq(ps[0].a, 1)
        ,
        \\use test
        \\use math
        \\test.eq(math.sqrt(4.0), 2.0)
    };

    for ([_]bool{ true, false }) |persist| {
        var config = C.defaultEvalConfig();
        config.persist_main = persist;
        // One session for each failure, after a first eval that succeeds: a failed first compile resets the VM.
        for (bad) |b| {
            const vm = C.vm_initx(zt.alloc);
            defer C.vm_deinit(vm);
            try zt.eq(C.Success, C.vm_evalx(vm, "main", "_ = 1", config, &res));
            for (good) |g| {
                try zt.eq(C.ErrorCompile, C.vm_validate(vm, b));
                try zt.eq(C.Success, C.vm_validate(vm, g));
                try zt.eq(C.Success, C.vm_evalx(vm, "main", g, config, &res));
                try zt.eq(C.ErrorCompile, C.vm_evalx(vm, "main", b, config, &res));
                try zt.eq(C.Success, C.vm_evalx(vm, "main", g, config, &res));
            }
            // Failures in a row.
            for (bad) |b2| {
                try zt.eq(C.ErrorCompile, C.vm_evalx(vm, "main", b2, config, &res));
            }
            for (good) |g| {
                try zt.eq(C.Success, C.vm_evalx(vm, "main", g, config, &res));
            }
        }
        // A host module that fails to compile.
        const vm = C.vm_initx(zt.alloc);
        defer C.vm_deinit(vm);
        C.vm_set_loader(vm, @ptrCast(&S.loader));
        for (0..4) |_| {
            try zt.eq(C.ErrorCompile, C.vm_evalx(vm, "main", "use badmod\nprint(badmod.read('x')!)", config, &res));
            try zt.eq(C.Success, C.vm_evalx(vm, "main", "_ = 1 + 2", config, &res));
        }
    }
}


test "A template instance that a failed compile left behind and that does not compile fails no later compile." {
    // `Map[[]int, int]` has no hash for its key. After an error ahead of it, its body was never checked, and
    // the next compile, which does not use it, must not report its error.
    C.setSilent(true);
    defer C.setSilent(false);
    var res: C.EvalResult = undefined;
    var config = C.defaultEvalConfig();
    config.persist_main = true;
    const Step = struct { src: []const u8, code: C.ResultCode };
    const seqs = [_][]const Step{
        &.{
            .{ .src = "_ = 1", .code = C.Success },
            .{ .src = "m := Map[[]int, int]{}", .code = C.ErrorCompile },
            .{ .src = "_ = 2", .code = C.Success },
            .{ .src = "m := Map[[]int, int]{}", .code = C.ErrorCompile },
            .{ .src = "_ = 3", .code = C.Success },
        },
        &.{
            .{ .src = "_ = 1", .code = C.Success },
            .{ .src = "m := Map[[]int, int]{}\n_ = nope", .code = C.ErrorCompile },
            .{ .src = "_ = 2", .code = C.Success },
        },
        &.{
            .{ .src = "_ = 1", .code = C.Success },
            .{ .src = "m := Map[[]int, int]{}\n_ = nope", .code = C.ErrorCompile },
            .{ .src = "m := Map[[]int, int]{}", .code = C.ErrorCompile },
            .{ .src = "_ = 3", .code = C.Success },
        },
    };
    for (seqs) |seq| {
        const vm = C.vm_initx(zt.alloc);
        defer C.vm_deinit(vm);
        for (seq) |step| {
            try zt.eq(step.code, C.vm_evalx(vm, "main", step.src, config, &res));
        }
    }
}

test "A carried template instance that does not compile is dropped without compiling the source again." {
    // The compile that dropped such an instance used to start over, so the module loader was called again for a
    // module that the first attempt had loaded. The instances are now checked before the source is resolved.
    const S = struct {
        var loads: u32 = 0;
        fn loader(vm_: *C.VM, mod: *C.Sym, uri: C.Bytes, res: [*c]C.LoaderResult) callconv(.c) bool {
            if (std.mem.eql(u8, C.from_bytes(uri), "mymod")) {
                loads += 1;
                res[0].src = C.to_bytes(
                    \\fn two() -> int:
                    \\    return 2
                );
                return true;
            }
            return C.default_loader(vm_, mod, uri, res);
        }
    };
    C.setSilent(true);
    defer C.setSilent(false);
    var res: C.EvalResult = undefined;
    for ([_]bool{ true, false }) |persist| {
        var config = C.defaultEvalConfig();
        config.persist_main = persist;
        const vm = C.vm_initx(zt.alloc);
        defer C.vm_deinit(vm);
        C.vm_set_loader(vm, @ptrCast(&S.loader));
        try zt.eq(C.Success, C.vm_evalx(vm, "main", "_ = 1", config, &res));
        // Two instances whose bodies do not compile, behind an error: two passes drop them.
        try zt.eq(C.ErrorCompile, C.vm_evalx(vm, "main",
            \\m := Map[[]int, int]{}
            \\n := Map[[]float, str]{}
            \\_ = nope
        , config, &res));
        S.loads = 0;
        try zt.eq(C.Success, C.vm_evalx(vm, "main",
            \\use test
            \\use mymod
            \\counts := Map[str, int]{a: 1}
            \\test.eq(mymod.two() + counts['a'], 3)
        , config, &res));
        try zt.eq(1, S.loads);
        try zt.eq(C.ErrorCompile, C.vm_evalx(vm, "main", "m := Map[[]int, int]{}", config, &res));
        try zt.eq(C.Success, C.vm_evalx(vm, "main", "_ = 2", config, &res));
    }
}

test "An invalid escape sequence is a compile error that keeps the session." {
    // F-131. The escape error used to leave the compiler as a bare Zig error, which was taken for an allocation
    // failure: the next eval reset the VM and lost every local, function and `use` of the session.
    const vm = C.vm_initx(zt.alloc);
    defer C.vm_deinit(vm);
    C.setSilent(true);
    defer C.setSilent(false);

    var config = C.defaultEvalConfig();
    config.persist_main = true;
    var res: C.EvalResult = undefined;
    try zt.eq(false, C.vm_reset_pending(vm));
    try zt.eq(C.Success, C.vm_evalx(vm, "main",
        \\use test
        \\keep := 7
        \\fn helper() -> int:
        \\    return 11
    , config, &res));

    const bad = [_][]const u8{ "s := \"a\\|b\"", "s := 'a\\xZZb'", "s := 'a\\xb'", "var b byte = '\\q'" };
    for (bad) |src| {
        try zt.eq(C.ErrorCompile, C.vm_evalx(vm, "main", src, config, &res));
        const summary = C.vm_compile_error_summary(vm);
        defer C.vm_freeb(vm, summary);
        try zt.expect(std.mem.indexOf(u8, summary, "CompileError: Invalid escape sequence `\\") != null);
        try zt.expect(std.mem.indexOf(u8, summary, "main:1:") != null);
        try zt.eq(false, C.vm_reset_pending(vm));
        try zt.eq(C.ErrorCompile, C.vm_validate(vm, src));
        try zt.eq(false, C.vm_reset_pending(vm));
    }
    try zt.eq(C.Success, C.vm_evalx(vm, "main",
        \\test.eq(keep, 7)
        \\test.eq(helper(), 11)
        \\test.eq('a\0b'[1], 0)
    , config, &res));
}

test "cl_vm_reset_pending tells that the next eval starts from a reset VM." {
    const vm = C.vm_initx(zt.alloc);
    defer C.vm_deinit(vm);
    C.setSilent(true);
    defer C.setSilent(false);

    var config = C.defaultEvalConfig();
    config.persist_main = true;
    var res: C.EvalResult = undefined;
    // A failed first compile: nothing of it is kept.
    try zt.eq(C.ErrorCompile, C.vm_evalx(vm, "main", "print(nope)", config, &res));
    try zt.eq(true, C.vm_reset_pending(vm));
    try zt.eq(C.Success, C.vm_evalx(vm, "main", "a := 1", config, &res));
    try zt.eq(false, C.vm_reset_pending(vm));
    // A later compile error or panic keeps the session.
    try zt.eq(C.ErrorCompile, C.vm_evalx(vm, "main", "print(nope)", config, &res));
    try zt.eq(false, C.vm_reset_pending(vm));
    try zt.eq(C.Success, C.vm_evalx(vm, "main", "if a != 1: panic('a')", config, &res));
    // A panic drops the main locals of the session but not its declarations, and it is not a reset.
    try zt.eq(C.Success, C.vm_evalx(vm, "main", "fn two() -> int:\n    return 2", config, &res));
    try zt.eq(C.ErrorPanic, C.vm_evalx(vm, "main", "panic('x')", config, &res));
    try zt.eq(false, C.vm_reset_pending(vm));
    try zt.eq(C.Success, C.vm_evalx(vm, "main", "if two() != 2: panic('two')", config, &res));
    C.vm_reset(vm);
    try zt.eq(false, C.vm_reset_pending(vm));
}

test "cl_vm_reset drops the seed of the random module." {
    const vm = C.vm_initx(zt.alloc);
    defer C.vm_deinit(vm);
    const ref = C.vm_initx(zt.alloc);
    defer C.vm_deinit(ref);

    var res: C.EvalResult = undefined;
    // The second value of the stream of seed 42, from a VM that is never reset.
    try zt.eq(C.Success, C.vm_eval(ref,
        \\use random
        \\fn main() -> int:
        \\  random.seed(42)
        \\  _ = random.next()
        \\  return int(random.next())
    , &res));
    const second = @as(*i64, @ptrCast(@alignCast(res.res))).*;

    try zt.eq(C.Success, C.vm_eval(vm,
        \\use random
        \\fn main():
        \\  random.seed(42)
        \\  _ = random.next()
    , &res));
    C.vm_reset(vm);
    // A generator that the reset kept would continue the stream of seed 42 with its second value. The new generator
    // is seeded from the system, so the values are equal only with a chance of 2^-64.
    try zt.eq(C.Success, C.vm_eval(vm,
        \\use random
        \\fn main() -> int:
        \\  return int(random.next())
    , &res));
    const after = @as(*i64, @ptrCast(@alignCast(res.res))).*;
    try zt.expect(after != second);
}

test "persist_main: the capture error suggests the borrow for a function only." {
    // A top level `b := &x` cannot be kept across evals, so the hint must not lead there.
    const vm = C.vm_initx(zt.alloc);
    defer C.vm_deinit(vm);
    C.setSilent(true);
    defer C.setSilent(false);

    var config = C.defaultEvalConfig();
    config.persist_main = true;
    var res: C.EvalResult = undefined;
    try zt.eq(C.Success, C.vm_evalx(vm, "main", "names := []str{'a', 'b'}\ncounts := Map[str, int]{a: 1, b: 2}", config, &res));
    try zt.eq(C.ErrorCompile, C.vm_evalx(vm, "main", "names.sort(|a, b| counts[a] > counts[b])", config, &res));
    {
        const summary = C.vm_compile_error_summary(vm);
        defer C.vm_freeb(vm, summary);
        try zt.expect(std.mem.indexOf(u8, summary, "Declare it with `^T`. Inside a function, you can also borrow it before the lambda (`b := &counts`)") != null);
    }
    // Inside a function the borrow works, and the hint says so.
    try zt.eq(C.ErrorCompile, C.vm_evalx(vm, "main",
        \\fn f():
        \\    m := Map[str, int]{a: 1, b: 2}
        \\    xs := []str{'a', 'b'}
        \\    xs.sort(|a, b| m[a] > m[b])
    , config, &res));
    {
        const summary = C.vm_compile_error_summary(vm);
        defer C.vm_freeb(vm, summary);
        try zt.expect(std.mem.indexOf(u8, summary, "Declare it with `^T`, or borrow it before the lambda (`b := &m`)") != null);
    }
    try zt.eq(C.Success, C.vm_evalx(vm, "main",
        \\rc := ^Map[str, int]{a: 1, b: 2}
        \\names.sort(|a, b| rc[a] > rc[b])
        \\if names[0] != 'b': panic('sort')
    , config, &res));
}

test "persist_main: an in-place Slice resize on the last line has no result, and a new-list method shows the list." {
    // Before 0.4.15 the resize methods returned the new list, and `out.remove(1)` on the last line was an error.
    const vm = C.vm_initx(zt.alloc);
    defer C.vm_deinit(vm);
    C.setSilent(true);
    defer C.setSilent(false);

    var config = C.defaultEvalConfig();
    config.persist_main = true;
    var res: C.EvalResult = undefined;
    try zt.eq(C.Success, C.vm_evalx(vm, "main", "out := []int{1, 2, 3}\nout.remove(1)", config, &res));
    try zt.eq(true, res.res_t == @as(C.TypeId, @intCast(C.TypeVoid)));
    try zt.eq(C.Success, C.vm_evalx(vm, "main", "out.len()", config, &res));
    try zt.eq(2, @as(*i64, @ptrCast(res.res)).*);
    try zt.eq(C.Success, C.vm_evalx(vm, "main", "out.append(4)", config, &res));
    try zt.eq(true, res.res_t == @as(C.TypeId, @intCast(C.TypeVoid)));
    try zt.eq(C.Success, C.vm_evalx(vm, "main", "out.removed(0)", config, &res));
    try zt.eq(false, res.res_t == @as(C.TypeId, @intCast(C.TypeVoid)));
    try zt.eq(C.Success, C.vm_evalx(vm, "main", "out.len()", config, &res));
    try zt.eq(3, @as(*i64, @ptrCast(res.res)).*);
    try zt.eq(C.ErrorCompile, C.vm_evalx(vm, "main", "out = out.remove(1)", config, &res));
    {
        const summary = C.vm_compile_error_summary(vm);
        defer C.vm_freeb(vm, summary);
        try zt.expect(std.mem.indexOf(u8, summary, "`remove` changes `out` in place and returns nothing.") != null);
    }
}

test "A host resolver gates the `use` of the script, and the compiler's own builtin lookups skip it." {
    // The resolver gets the importing module (`curUri`) with each `use`. An allow list for the script holds even
    // for `meta`, which `core` loaded first, while `math` still imports `c` and `meta` itself. When the
    // script uses `math`, the compiler looks up `c` for `@initBindLib`. That lookup must not reach the resolver as
    // `main` importing `c`.
    const S = struct {
        fn resolver(vm_: ?*C.VM, params: C.ResolverParams, res_uri_len: [*c]usize) callconv(.c) bool {
            const cur = C.from_bytes(params.curUri);
            const uri = C.from_bytes(params.uri);
            if (std.mem.eql(u8, cur, "main")) {
                const allowed = std.mem.eql(u8, uri, "core") or std.mem.eql(u8, uri, "math");
                if (!allowed) return false;
            }
            return C.default_resolver(vm_, params, res_uri_len);
        }
    };
    const vm = C.vm_initx(zt.alloc);
    defer C.vm_deinit(vm);
    C.vm_set_resolver(vm, S.resolver);
    C.setSilent(true);
    defer C.setSilent(false);

    var config = C.defaultEvalConfig();
    config.persist_main = true;
    var res: C.EvalResult = undefined;
    try zt.eq(C.Success, C.vm_evalx(vm, "main", "use math\nx := math.sqrt(16.0)", config, &res));
    for ([_][]const u8{ "c", "meta", "cy", "io" }) |name| {
        var buf: [64]u8 = undefined;
        const src = try std.fmt.bufPrint(&buf, "use {s}\n_ = 1", .{name});
        try zt.eq(C.ErrorCompile, C.vm_evalx(vm, "main", src, config, &res));
        const summary = C.vm_compile_error_summary(vm);
        defer C.vm_freeb(vm, summary);
        const exp = try std.fmt.bufPrint(&buf, "Failed to resolve the module `{s}`.", .{name});
        try zt.expect(std.mem.indexOf(u8, summary, exp) != null);
    }
    // The session goes on after a refused `use`.
    try zt.eq(C.Success, C.vm_evalx(vm, "main", "x", config, &res));
    try zt.eq(4.0, @as(*f64, @ptrCast(@alignCast(res.res))).*);
}

test "A `use` path longer than the resolver's buffer is a compile error, not a write past the buffer." {
    // The default resolver copied the path into the 4096-byte buffer without checking its length (N-191). A host
    // resolver that reports a length past the buffer is refused too.
    const S = struct {
        fn liar(vm_: ?*C.VM, params: C.ResolverParams, res_uri_len: [*c]usize) callconv(.c) bool {
            // Only the `use` of the script, so that the main URI resolves.
            if (!std.mem.eql(u8, C.from_bytes(params.uri), "a")) return C.default_resolver(vm_, params, res_uri_len);
            res_uri_len.* = params.bufLen + 1;
            return true;
        }
    };
    C.setSilent(true);
    defer C.setSilent(false);
    const src = try zt.alloc.alloc(u8, 5000 + 32);
    defer zt.alloc.free(src);
    @memcpy(src[0..7], "use x '");
    @memset(src[7 .. 7 + 5000], 'A');
    const tail = "'\nprint(1)";
    @memcpy(src[7 + 5000 ..][0..tail.len], tail);
    const code = src[0 .. 7 + 5000 + tail.len];
    var res: C.EvalResult = undefined;
    {
        const vm = C.vm_initx(zt.alloc);
        defer C.vm_deinit(vm);
        try zt.eq(C.ErrorCompile, C.vm_evalx(vm, "main", code, C.defaultEvalConfig(), &res));
        const summary = C.vm_compile_error_summary(vm);
        defer C.vm_freeb(vm, summary);
        try zt.expect(std.mem.indexOf(u8, summary, "Failed to resolve the module") != null);
    }
    {
        const vm = C.vm_initx(zt.alloc);
        defer C.vm_deinit(vm);
        C.vm_set_resolver(vm, S.liar);
        try zt.eq(C.ErrorCompile, C.vm_evalx(vm, "main", "use x 'a'\nprint(1)", C.defaultEvalConfig(), &res));
        const summary = C.vm_compile_error_summary(vm);
        defer C.vm_freeb(vm, summary);
        try zt.expect(std.mem.indexOf(u8, summary, "The resolved URI of the module `a` does not fit in the buffer of the resolver.") != null);
    }
}

test "An `#[extern]` function without the `c` module is a compile error, not a crash." {
    // The program init looked up `c` for `@initBindLib` and unwrapped a null when the script had no `use c`.
    const vm = C.vm_initx(zt.alloc);
    defer C.vm_deinit(vm);
    C.setSilent(true);
    defer C.setSilent(false);

    var config = C.defaultEvalConfig();
    config.persist_main = true;
    var res: C.EvalResult = undefined;
    for ([_][]const u8{
        "#[extern='abs']\nfn c_abs(a int) -> int\nprint(c_abs(-3))",
        "#[extern='getpid']\nfn pid() -> int\nprint(pid())",
    }) |src| {
        try zt.eq(C.ErrorCompile, C.vm_validate(vm, src));
        try zt.eq(C.ErrorCompile, C.vm_evalx(vm, "main", src, config, &res));
        const summary = C.vm_compile_error_summary(vm);
        defer C.vm_freeb(vm, summary);
        try zt.expect(std.mem.indexOf(u8, summary, "An `#[extern]` function needs the `c` module. Add `use c`.") != null);
    }
    // The session goes on.
    try zt.eq(C.Success, C.vm_evalx(vm, "main", "x := 1", config, &res));
}

test "A body of a template instance that failed does not break the next compile." {
    // tars-agent, cyber 0.4.17: `[]Array[int]` failed in a body of `PtrSpan[Array[int]]` (a slice copies its
    // elements). `Slice[Array[int]]` itself did not fail and its unchecked bodies were carried to the next
    // compile, which generated a call into the body that was never checked: SIGSEGV in `cl_vm_validate`.
    // `[]Array[int]` is now refused as a type, so the test shows the same with templates of the session.
    C.setSilent(true);
    defer C.setSilent(false);
    var res: C.EvalResult = undefined;
    var config = C.defaultEvalConfig();
    config.persist_main = true;
    const decls =
        \\use test
        \\type Box[T Any]:
        \\    v T
        \\fn (&Box[]) dup() -> T:
        \\    return self.v
        \\fn (&Box[]) size() -> int:
        \\    return 1
        \\type Wrap[T Any]:
        \\    b Box[T]
        \\fn (&Wrap[]) get() -> T:
        \\    return self.b.dup()
        \\fn (&Wrap[]) get2() -> T:
        \\    return self.get()
    ;
    const bad = [_][]const u8{
        "w := Wrap[Array[int]]{b: Box[Array[int]]{v: Array[int]{1}}}\n_ = w.get2()",
        "fn f():\n  w := Wrap[Array[int]]{b: Box[Array[int]]{v: Array[int]{1}}}\n  _ = w.get2()\nf()",
    };
    for (bad) |src| {
        for ([_]bool{ true, false }) |validate| {
            errdefer std.debug.print("source: {s}\nvalidate: {}\n", .{ src, validate });
            const vm = C.vm_initx(zt.alloc);
            defer C.vm_deinit(vm);
            errdefer {
                const summary = C.vm_compile_error_summary(vm);
                defer C.vm_freeb(vm, summary);
                std.debug.print("summary: {s}\n", .{summary});
            }
            try zt.eq(C.Success, C.vm_evalx(vm, "repl", decls, config, &res));
            // Three times: the later ones call the body that failed and get its error again.
            for (0..3) |_| {
                if (validate) {
                    try zt.eq(C.ErrorCompile, C.vm_validate(vm, src));
                } else {
                    try zt.eq(C.ErrorCompile, C.vm_evalx(vm, "repl", src, config, &res));
                }
                const summary = C.vm_compile_error_summary(vm);
                defer C.vm_freeb(vm, summary);
                try zt.expect(std.mem.indexOf(u8, summary, "Cannot copy `Array[int]`") != null);
                try zt.expect(std.mem.indexOf(u8, summary, "return self.v") != null);
                // A source that does not call the body is not blamed for it.
                try zt.eq(C.Success, C.vm_validate(vm, "print(1)"));
                try zt.eq(C.Success, C.vm_evalx(vm, "repl", "test.eq(1, 1)", config, &res));
            }
            // Only that body failed. The instances are still good.
            try zt.eq(C.Success, C.vm_evalx(vm, "repl", "bx := Box[Array[int]]{v: Array[int]{1}}\ntest.eq(1, bx.size())", config, &res));
            try zt.eq(C.ErrorCompile, C.vm_evalx(vm, "repl", "_ = bx.dup()", config, &res));
            try zt.eq(C.Success, C.vm_evalx(vm, "repl", "test.eq(1, bx.size())\nbi := Box[int]{v: 3}\ntest.eq(3, bi.dup())", config, &res));
        }
    }
}

test "A function value of a body that failed does not break the next compile." {
    // `f := bad[bool]` failed in the body of `bad[bool]`. A second `g := bad[bool]` made a function value of
    // the body without IR, and the host panicked in the relocation of `bc_gen` (`genSymMap.get(...).?`).
    C.setSilent(true);
    defer C.setSilent(false);
    var res: C.EvalResult = undefined;
    var config = C.defaultEvalConfig();
    config.persist_main = true;
    const decls =
        \\use test
        \\fn bad[T Any](x T) -> int:
        \\    return x + 1
        \\fn mk[T Any](x T) -> int:
        \\    return x + 1
    ;
    // A function value or a call first, then the other way.
    const first = [_][]const u8{
        "f := bad[bool]",
        "fn h():\n  f := bad[bool]\n  _ = f(true)\nh()",
        "_ = bad[bool](true)",
        "fn h():\n  _ = bad[bool](true)\nh()",
    };
    for (first) |src| {
        for ([_]bool{ true, false }) |validate| {
            errdefer std.debug.print("source: {s}\nvalidate: {}\n", .{ src, validate });
            const vm = C.vm_initx(zt.alloc);
            defer C.vm_deinit(vm);
            errdefer {
                const summary = C.vm_compile_error_summary(vm);
                defer C.vm_freeb(vm, summary);
                std.debug.print("summary: {s}\n", .{summary});
            }
            try zt.eq(C.Success, C.vm_evalx(vm, "repl", decls, config, &res));
            const nexts = [_][]const u8{ src, "g := bad[bool]", "_ = bad[bool](false)", "fn h2():\n  g := bad[bool]\nh2()", src };
            for (nexts) |next| {
                errdefer std.debug.print("next: {s}\n", .{next});
                if (validate) {
                    try zt.eq(C.ErrorCompile, C.vm_validate(vm, next));
                } else {
                    try zt.eq(C.ErrorCompile, C.vm_evalx(vm, "repl", next, config, &res));
                }
                const summary = C.vm_compile_error_summary(vm);
                defer C.vm_freeb(vm, summary);
                try zt.expect(std.mem.indexOf(u8, summary, "return x + 1") != null);
                try zt.eq(C.Success, C.vm_validate(vm, "print(1)"));
            }
            // Other instances are good.
            try zt.eq(C.Success, C.vm_evalx(vm, "repl", "fi := bad[int]\ntest.eq(3, fi(2))\ntest.eq(4, mk[int](3))", config, &res));
        }
    }
    // A method whose body failed, while the type instance it belongs to is good (`sema_func_sym`).
    const box_decls =
        \\use test
        \\type Box[T Any]:
        \\    v T
        \\fn (&Box[]) dup() -> T:
        \\    return self.v
        \\fn (&Box[]) size() -> int:
        \\    return 1
    ;
    const box_first = [_][]const u8{
        "bx := Box[Array[int]]{v: Array[int]{1}}\n_ = bx.dup()",
        "f := Box[Array[int]].dup",
    };
    for (box_first) |src| {
        for ([_]bool{ true, false }) |validate| {
            errdefer std.debug.print("source: {s}\nvalidate: {}\n", .{ src, validate });
            const vm = C.vm_initx(zt.alloc);
            defer C.vm_deinit(vm);
            errdefer {
                const summary = C.vm_compile_error_summary(vm);
                defer C.vm_freeb(vm, summary);
                std.debug.print("summary: {s}\n", .{summary});
            }
            try zt.eq(C.Success, C.vm_evalx(vm, "repl", box_decls, config, &res));
            const nexts = [_][]const u8{ src, "g := Box[Array[int]].dup", "fn h():\n  g := Box[Array[int]].dup\nh()", src };
            for (nexts) |next| {
                errdefer std.debug.print("next: {s}\n", .{next});
                if (validate) {
                    try zt.eq(C.ErrorCompile, C.vm_validate(vm, next));
                } else {
                    try zt.eq(C.ErrorCompile, C.vm_evalx(vm, "repl", next, config, &res));
                }
                const summary = C.vm_compile_error_summary(vm);
                defer C.vm_freeb(vm, summary);
                try zt.expect(std.mem.indexOf(u8, summary, "return self.v") != null);
                try zt.eq(C.Success, C.vm_validate(vm, "print(1)"));
            }
            try zt.eq(C.Success, C.vm_evalx(vm, "repl", "sz := Box[Array[int]].size\nbi := Box[int]{v: 3}\ntest.eq(3, bi.dup())", config, &res));
        }
    }
}

test "A slice of a NoCopy element type is refused and does not break the next compile." {
    C.setSilent(true);
    defer C.setSilent(false);
    var res: C.EvalResult = undefined;
    var config = C.defaultEvalConfig();
    config.persist_main = true;
    const bad = [_][]const u8{
        "xs := []Array[int]{}",
        "xs := []Array[int]{Array[int]{7}}",
        "a := Array[int]{7}\nxs := []Array[int]{move a}",
        "fn f():\n  a := []Array[int]{Array[int]{7}}\n  x := a[0]\n  _ = x.len()\nf()",
        "type W:\n  xs []Array[int]",
    };
    for (bad) |src| {
        for ([_]bool{ true, false }) |validate| {
            errdefer std.debug.print("source: {s}\nvalidate: {}\n", .{ src, validate });
            const vm = C.vm_initx(zt.alloc);
            defer C.vm_deinit(vm);
            errdefer {
                const summary = C.vm_compile_error_summary(vm);
                defer C.vm_freeb(vm, summary);
                std.debug.print("summary: {s}\n", .{summary});
            }
            try zt.eq(C.Success, C.vm_evalx(vm, "repl", "use test\nx := 5", config, &res));
            for (0..2) |_| {
                if (validate) {
                    try zt.eq(C.ErrorCompile, C.vm_validate(vm, src));
                } else {
                    try zt.eq(C.ErrorCompile, C.vm_evalx(vm, "repl", src, config, &res));
                }
                const summary = C.vm_compile_error_summary(vm);
                defer C.vm_freeb(vm, summary);
                try zt.expect(std.mem.indexOf(u8, summary, "A slice `[]Array[int]` copies its elements") != null);
                try zt.eq(C.Success, C.vm_validate(vm, "print(1)"));
            }
            try zt.eq(C.Success, C.vm_evalx(vm, "repl", "test.eq(5, x)\nys := []int{1, 2}\ntest.eq(2, ys.len())", config, &res));
            try zt.eq(C.Success, C.vm_evalx(vm, "repl", "zs := Array[Array[int]]{}\nzs.append(Array[int]{7})\ntest.eq(1, zs.len())", config, &res));
        }
    }
}

test "A later eval declares a method for a type of an earlier eval." {
    // F-199. The new main chunk of a `persist_main` eval sees the types of earlier evals as `use` aliases, which
    // have no module. `fn (&V) twice()` in a later eval used to panic with 'attempt to use null value' in
    // `module.reserveFunc`. The method now joins the module of the type, which a surviving chunk owns. A compile
    // that fails, or that `cl_vm_validate` discards, therefore takes the method out again.
    const S = struct {
        fn expectError(vm: *C.VM, needle: []const u8) !void {
            const summary = C.vm_compile_error_summary(vm);
            defer C.vm_freeb(vm, summary);
            if (std.mem.indexOf(u8, summary, needle) == null) {
                std.debug.print("expected `{s}` in:\n{s}\n", .{ needle, summary });
                return error.TestUnexpectedResult;
            }
        }
    };
    C.setSilent(true);
    defer C.setSilent(false);

    var res: C.EvalResult = undefined;
    var config = C.defaultEvalConfig();
    config.persist_main = true;

    const vm = C.vm_initx(zt.alloc);
    defer C.vm_deinit(vm);
    try zt.eq(C.Success, C.vm_evalx(vm, "repl",
        \\type V:
        \\    x float
        \\    -secret int = 7
        \\type Box[T Any]:
        \\    val T
        \\fn (&Box[]) show() -> float:
        \\    return self.val.twice()
        \\fn dbl(x %T) -> float:
        \\    return x.twice()
        \\v := V{x: 2}
        \\b := Box[V]{val: v}
    , config, &res));

    const decl =
        \\fn (&V) twice() -> float:
        \\    return self.x * 2
        \\fn V::make() -> V:
        \\    return V{x: 1}
        \\use test
        \\test.eq(4.0, v.twice())
        \\test.eq(2.0, V.make().twice())
        \\test.eq(8.0, dbl(v) + b.show())
    ;
    const use =
        \\use test
        \\test.eq(4.0, v.twice())
        \\test.eq(2.0, V.make().twice())
        \\test.eq(8.0, dbl(v) + b.show())
    ;

    // `cl_vm_validate` compiles as `main`, not under the uri of the session. It accepts what the eval accepts
    // and keeps nothing: neither the method, nor the instances that call it (`dbl[V]`, `Box[V].show`).
    try zt.eq(C.Success, C.vm_validate(vm, decl));
    try zt.eq(C.ErrorCompile, C.vm_evalx(vm, "repl", "_ = v.twice()", config, &res));
    try S.expectError(vm, "Cannot find the symbol `twice` in `V`.");
    try zt.eq(C.ErrorCompile, C.vm_evalx(vm, "repl", "_ = V.make()", config, &res));
    try zt.eq(C.ErrorCompile, C.vm_evalx(vm, "repl", "_ = dbl(v)", config, &res));
    try S.expectError(vm, "Cannot find the symbol `twice` in `V`.");
    try zt.eq(C.ErrorCompile, C.vm_evalx(vm, "repl", "_ = b.show()", config, &res));
    try S.expectError(vm, "Cannot find the symbol `twice` in `V`.");
    // Validated twice: the first validate left no declaration that the second one would repeat.
    try zt.eq(C.Success, C.vm_validate(vm, decl));
    try zt.eq(C.Success, C.vm_validate(vm, decl));

    // A compile that fails after the declaration keeps nothing either.
    try zt.eq(C.ErrorCompile, C.vm_evalx(vm, "repl",
        \\fn (&V) twice() -> float:
        \\    return self.x * 2
        \\_ = v.twice() + dbl(v) + b.show() + nosuch
    , config, &res));
    try S.expectError(vm, "Undeclared variable `nosuch`.");
    try zt.eq(C.ErrorCompile, C.vm_validate(vm, "_ = v.twice()"));
    try zt.eq(C.ErrorCompile, C.vm_evalx(vm, "repl", "_ = dbl(v)", config, &res));
    try zt.eq(C.ErrorCompile, C.vm_evalx(vm, "repl", "_ = b.show()", config, &res));

    // The eval keeps it, and later evals and validates use it.
    try zt.eq(C.Success, C.vm_evalx(vm, "repl", decl, config, &res));
    try zt.eq(C.Success, C.vm_evalx(vm, "repl", use, config, &res));
    try zt.eq(C.Success, C.vm_validate(vm, use));
    // Now the declaration is a duplicate, for the validate too.
    try zt.eq(C.ErrorCompile, C.vm_validate(vm, decl));
    try S.expectError(vm, "`twice` has already been declared with the same function signature.");
    try zt.eq(C.ErrorCompile, C.vm_evalx(vm, "repl", decl, config, &res));
    try zt.eq(C.Success, C.vm_evalx(vm, "repl", use, config, &res));

    // An overload: validated, failed, kept.
    const overload =
        \\fn (&V) twice(n int) -> float:
        \\    return self.x * float(n)
        \\fn (&Box[]) show(n int) -> float:
        \\    return self.val.twice(n)
        \\use test
        \\test.eq(6.0, v.twice(3))
        \\test.eq(10.0, b.show(5))
    ;
    try zt.eq(C.Success, C.vm_validate(vm, overload));
    try zt.eq(C.ErrorCompile, C.vm_evalx(vm, "repl", "_ = v.twice(3)", config, &res));
    try zt.eq(C.ErrorCompile, C.vm_evalx(vm, "repl", "_ = b.show(5)", config, &res));
    try zt.eq(C.Success, C.vm_evalx(vm, "repl", use, config, &res));
    try zt.eq(C.ErrorCompile, C.vm_evalx(vm, "repl",
        \\fn (&V) twice(n int) -> float:
        \\    return nosuch
        \\fn (&Box[]) show(n int) -> float:
        \\    return self.val.twice(n)
        \\_ = b.show(5)
    , config, &res));
    try zt.eq(C.ErrorCompile, C.vm_evalx(vm, "repl", "_ = b.show(5)", config, &res));
    try zt.eq(C.Success, C.vm_evalx(vm, "repl", overload, config, &res));
    try zt.eq(C.Success, C.vm_evalx(vm, "repl", "use test\ntest.eq(14.0, v.twice() + b.show(5))", config, &res));

    // The `@` methods that the resolution of the type has already read are refused, by the eval and by the validate.
    try zt.eq(C.ErrorCompile, C.vm_validate(vm, "fn (&V) @deinit():\n    pass"));
    try S.expectError(vm, "Cannot declare `@deinit` for `V` after the input that declares `V`.");
    try zt.eq(C.ErrorCompile, C.vm_evalx(vm, "repl", "fn (&V) @copy() -> V:\n    return V{x: 0}", config, &res));
    try S.expectError(vm, "Cannot declare `@copy` for `V` after the input that declares `V`.");

    // F-202. The main chunks of a session are one module under any uri: a validate (`main`) and an eval under
    // another uri read a private field of an earlier eval and declare a method that reads it.
    try zt.eq(C.Success, C.vm_validate(vm, "_ = v.secret"));
    try zt.eq(C.Success, C.vm_evalx(vm, "turn-2",
        \\fn (&V) reveal() -> int:
        \\    return self.secret
        \\use test
        \\test.eq(7, v.reveal())
        \\test.eq(7, v.secret)
    , config, &res));
    try zt.eq(C.Success, C.vm_evalx(vm, "turn-3", "use test\ntest.eq(11.0, float(v.reveal()) + v.twice())", config, &res));

    // A function declared for something that is not a type of the session is a compile error. These cases used to be
    // the same panic, also in one source.
    try zt.eq(C.ErrorCompile, C.vm_evalx(vm, "repl", "fn dbl::sub() -> int:\n    return 1", config, &res));
    try S.expectError(vm, "`dbl` is not a type.");
    try zt.eq(C.Success, C.vm_evalx(vm, "repl", "use math", config, &res));
    try zt.eq(C.ErrorCompile, C.vm_evalx(vm, "repl", "fn math::sub() -> int:\n    return 1", config, &res));
    try S.expectError(vm, "`math` belongs to another module.");
    try zt.eq(C.Success, C.vm_evalx(vm, "repl", use, config, &res));

    // Without `persist_main` an eval does not see the types of the eval before it.
    const vm2 = C.vm_initx(zt.alloc);
    defer C.vm_deinit(vm2);
    try zt.eq(C.Success, C.vm_eval(vm2, "type V:\n    x float", &res));
    try zt.eq(C.ErrorCompile, C.vm_eval(vm2, "fn (&V) twice() -> float:\n    return self.x * 2", &res));
    try S.expectError(vm2, "Undeclared symbol `V`.");
}

test "A main local that an earlier eval moved is named as moved." {
    // The local is not carried over after the move. The next use of it used to say 'Undeclared variable'.
    const vm = C.vm_initx(zt.alloc);
    defer C.vm_deinit(vm);
    C.setSilent(true);
    defer C.setSilent(false);
    var config = C.defaultEvalConfig();
    config.persist_main = true;
    var res: C.EvalResult = undefined;
    try zt.eq(C.Success, C.vm_evalx(vm, "repl", "a := {1, 2}", config, &res));
    try zt.eq(C.Success, C.vm_evalx(vm, "repl", "b := move a", config, &res));
    try zt.eq(C.ErrorCompile, C.vm_evalx(vm, "repl", "_ = a", config, &res));
    {
        const report = C.vm_error_summary(vm);
        defer C.vm_freeb(vm, report);
        try zt.expect(std.mem.indexOf(u8, report, "`a` was moved by an earlier input. Declare it again with `a := ...` to use the name.") != null);
    }
    // Declared again, the name is a local like any other.
    try zt.eq(C.Success, C.vm_evalx(vm, "repl", "a := {3}\nuse test\ntest.eq(1, a.len())\ntest.eq(2, b.len())", config, &res));
    try zt.eq(C.Success, C.vm_evalx(vm, "repl", "use test\ntest.eq(1, a.len())", config, &res));
    // A name that was never declared keeps the usual error.
    try zt.eq(C.ErrorCompile, C.vm_evalx(vm, "repl", "_ = nope", config, &res));
    {
        const report = C.vm_error_summary(vm);
        defer C.vm_freeb(vm, report);
        try zt.expect(std.mem.indexOf(u8, report, "Undeclared variable `nope`.") != null);
    }
}

test "The result of `main` in a session with locals." {
    // The locals of the earlier inputs lie before the result on the stack. The first of them was taken for the result:
    // another number, or a `str` made of its bits (N-287).
    const vm = C.vm_initx(zt.alloc);
    defer C.vm_deinit(vm);
    var config = C.defaultEvalConfig();
    config.persist_main = true;
    var res: C.EvalResult = undefined;
    try zt.eq(C.Success, C.vm_evalx(vm, "repl", "y := 5\nz := {'a' + 'b', 'c'}", config, &res));
    try zt.eq(C.Success, C.vm_evalx(vm, "repl", "fn main() -> int:\n  return 42", config, &res));
    try zt.eq(42, @as(*i64, @ptrCast(res.res)).*);
    // The VM owns the string and releases it, with the next eval or with the session.
    for (0..2) |_| {
        try zt.eq(C.Success, C.vm_evalx(vm, "repl", "fn main() -> str:\n  return 'abc' + '-padding-padding-padding-padding-padding'", config, &res));
        try zt.eqStr("abc-padding-padding-padding-padding-padding", C.str_bytes(@as(*C.str, @ptrCast(res.res)).*));
    }
    try zt.eq(C.Success, C.vm_evalx(vm, "repl", "fn main() -> !int:\n  return 43", config, &res));
    try zt.eq(C.Success, C.vm_evalx(vm, "repl", "use test\ntest.eq(5, y)\ntest.eq('ab', z[0])", config, &res));
    try zt.eq(C.Success, C.vm_evalx(vm, "repl", "fn main() -> []str:\n  return {'a' + 'x'}", config, &res));
}

test "An input after one with a `main` function runs its own statements." {
    // The `main` of an earlier input is carried over as an alias, which was rejected as a `main` that is no function
    // (N-286).
    const vm = C.vm_initx(zt.alloc);
    defer C.vm_deinit(vm);
    C.setSilent(true);
    defer C.setSilent(false);
    var config = C.defaultEvalConfig();
    config.persist_main = true;
    var res: C.EvalResult = undefined;
    const S = struct {
        fn expectError(vm_: *C.VM, want: []const u8) !void {
            const report = C.vm_error_summary(vm_);
            defer C.vm_freeb(vm_, report);
            try zt.expect(std.mem.indexOf(u8, report, want) != null);
        }
    };
    try zt.eq(C.Success, C.vm_evalx(vm, "repl", "use test\nglobal runs int = 0\nx := 7", config, &res));
    try zt.eq(C.Success, C.vm_evalx(vm, "repl", "fn main():\n  runs += 1", config, &res));

    // It does not run again by itself, and the locals from before it are kept. It can be called.
    try zt.eq(C.Success, C.vm_validate(vm, "test.eq(1, runs)"));
    try zt.eq(C.Success, C.vm_evalx(vm, "repl", "test.eq(1, runs)\ntest.eq(7, x)", config, &res));
    try zt.eq(C.Success, C.vm_evalx(vm, "repl", "main()\ntest.eq(2, runs)", config, &res));

    // A new `main` is the program of its input, with the rules of a `main`.
    try zt.eq(C.Success, C.vm_evalx(vm, "repl", "fn main():\n  runs += 10", config, &res));
    try zt.eq(C.Success, C.vm_evalx(vm, "repl", "test.eq(12, runs)", config, &res));
    try zt.eq(C.ErrorCompile, C.vm_evalx(vm, "repl", "fn main():\n  pass\nrun := 1", config, &res));
    try S.expectError(vm, "A program with a `main` function cannot have statements");
    try zt.eq(C.ErrorCompile, C.vm_evalx(vm, "repl", "fn main(a int):\n  pass", config, &res));
    try S.expectError(vm, "The `main` function takes no parameters.");
    try zt.eq(C.ErrorCompile, C.vm_evalx(vm, "repl", "type main:\n  a int", config, &res));
    try S.expectError(vm, "Expected `main` to be a function.");

    // Neither those nor a `main` that panics end the session.
    try zt.eq(C.Success, C.vm_evalx(vm, "repl", "test.eq(12, runs)", config, &res));
    try zt.eq(C.ErrorPanic, C.vm_evalx(vm, "repl", "fn main() -> !void:\n  return error.Foo", config, &res));
    try zt.eq(C.Success, C.vm_evalx(vm, "repl", "use test\ntest.eq(3, 1 + 2)", config, &res));
}

test "The `use` aliases of a failed input are not carried over." {
    // They may not point anywhere yet: reading one was a panic, and `use a = x` of a name that the failed input
    // declared was an 'Internal error' later (N-289).
    const vm = C.vm_initx(zt.alloc);
    defer C.vm_deinit(vm);
    C.setSilent(true);
    defer C.setSilent(false);
    var config = C.defaultEvalConfig();
    config.persist_main = true;
    var res: C.EvalResult = undefined;
    try zt.eq(C.Success, C.vm_evalx(vm, "repl", "use { pi } from 'math'", config, &res));
    try zt.eq(C.ErrorCompile, C.vm_evalx(vm, "repl", "use q = math.nope", config, &res));
    try zt.eq(C.ErrorCompile, C.vm_evalx(vm, "repl", "use { cos, nope } from 'math'", config, &res));
    try zt.eq(C.ErrorCompile, C.vm_evalx(vm, "repl", "fn b() -> int:\n  return 1\nuse a = b\nx := 1 + 'a'", config, &res));
    try zt.eq(C.ErrorCompile, C.vm_evalx(vm, "repl", "_ = q", config, &res));
    try zt.eq(C.ErrorCompile, C.vm_evalx(vm, "repl", "_ = cos(0.0)", config, &res));
    try zt.eq(C.ErrorCompile, C.vm_evalx(vm, "repl", "_ = a()", config, &res));

    // The aliases of earlier inputs stay, and the names are free.
    try zt.eq(C.Success, C.vm_evalx(vm, "repl", "use test\nuse { cos } from 'math'\ntest.eq(-1.0, cos(pi))", config, &res));
    try zt.eq(C.Success, C.vm_evalx(vm, "repl", "test.eq(-1.0, cos(pi))", config, &res));

    // A failed or validated input that writes a `use` again does not take the earlier one away.
    try zt.eq(C.Success, C.vm_evalx(vm, "repl", "use math", config, &res));
    try zt.eq(C.ErrorCompile, C.vm_evalx(vm, "repl", "use math\nuse { cos, nope } from 'math'", config, &res));
    try zt.eq(C.Success, C.vm_validate(vm, "use math\nuse { cos } from 'math'\n_ = cos(math.pi)"));
    try zt.eq(C.Success, C.vm_evalx(vm, "repl", "test.eq(-1.0, cos(math.pi))", config, &res));
    try zt.eq(C.ErrorCompile, C.vm_evalx(vm, "repl", "use { cos } from 'math'\n_ = 1 + 'a'", config, &res));
    try zt.eq(C.Success, C.vm_evalx(vm, "repl", "test.eq(-1.0, cos(math.pi))", config, &res));
}
