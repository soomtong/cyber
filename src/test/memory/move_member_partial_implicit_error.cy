-- A `NoCopy` member moves without `move`, and a member whose own member moved that way cannot be moved whole (N-254).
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
    x := w.inner.a
    y := w.inner
    return x.n + y.b.n

--cytest: error
--CompileError: Cannot move a partially moved value.
--
--@MainPath():14:10:
--    y := w.inner
--         ^~~~~~~
--
