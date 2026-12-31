-- The compile-time parameter does not read the constant that the local hides.
const s = 5
fn g(%N int, x int) -> int:
    return N
fn f() -> int:
    s := 'abcd'
    return g(s, 3)
_ = f()

--cytest: error
--CompileError: The local `s` hides the top-level `s` here, and its value is not known at compile time.
--
--@MainPath():7:14:
--    return g(s, 3)
--             ^
--
