const s = 5
fn f() -> int:
    s := 2
    xs := [s]int(1)
    return xs.len()
_ = f()

--cytest: error
--CompileError: The local `s` hides the top-level `s` here, and its value is not known at compile time.
--
--@MainPath():4:12:
--    xs := [s]int(1)
--           ^
--
