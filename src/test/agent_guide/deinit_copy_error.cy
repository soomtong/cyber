-- docs/agent-guide.md: a type with a `@deinit` and no `@copy` is `NoCopy`, and a value behind a borrow cannot move.
type R:
    id int
fn (&R) @deinit():
    pass

fn dup(p &R) -> R:
    return p.*

--cytest: error
--CompileError: Cannot copy `R`: the type has a `@deinit` and no `@copy`. Move the value with `move`, or give the type a `@copy`.
--
--@MainPath():8:12:
--    return p.*
--           ^~~
--
