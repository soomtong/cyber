-- A member whose own member was moved cannot be moved whole: the moved part would be destructed again (N-254).
type R:
    n int
fn (&R) @deinit():
    pass
type I:
    a R
    b R
type W:
    inner I

fn f(w W) -> int:
    x := move w.inner.a
    y := move w.inner
    return x.n + y.b.n

--cytest: error
--CompileError: Cannot move a partially moved value.
--
--@MainPath():14:15:
--    y := move w.inner
--              ^~~~~~~
--
