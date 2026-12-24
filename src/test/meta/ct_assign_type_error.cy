-- The value of the right side is freed with the error.
fn g() -> int:
    x := 1
    x = 'abc'
    return x

const A = g()

--cytest: error
--CompileError: Expected type `int`, found `EvalStr`.
--
--@MainPath():4:9:
--    x = 'abc'
--        ^~~~~
--@MainPath():7:11:
--const A = g()
--          ^~~
--
