-- A type with a `@deinit` and no `@copy` is `NoCopy` (N-260). A value behind a borrow cannot move, so its copy is an
-- error.
type R:
    n int
fn (&R) @deinit():
    pass

fn f(p &R) -> R:
    return p.*

--cytest: error
--CompileError: Cannot copy `R`: the type has a `@deinit` and no `@copy`. Move the value with `move`, or give the type a `@copy`.
--
--@MainPath():9:12:
--    return p.*
--           ^~~
--
