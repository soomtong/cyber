const s = 5
fn f() -> int:
    s := 3
    const X = s
    return X
_ = f()

--cytest: error
--CompileError: The constant `X` is known at compile time, so it cannot read the local `s`. Declare it with `X := ...`.
--
--@MainPath():4:15:
--    const X = s
--              ^
--
