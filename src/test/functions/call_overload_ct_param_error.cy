fn g(%T type, x T) -> int:
    return 1
fn g(a str, b ?int) -> int:
    return 2

g(3, 4)

--cytest: error
--CompileError: Expected type `type`, found `int`.
--
--@MainPath():6:3:
--g(3, 4)
--  ^
--
