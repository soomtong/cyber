fn f(a &int) -> int:
    return a.*

fn run() -> !void:
    n := 1
    scope |s|:
        _ = s.spawn(f, {&n})

run()!

--cytest: error
--CompileError: Cannot borrow a value across threads. The parameter type is `&int`. Take the value instead.
--
--@MainPath():7:13:
--        _ = s.spawn(f, {&n})
--            ^~~~~~~~~~~~~~~~
--