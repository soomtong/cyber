-- Nor one of the object of a local `^Dyn[T]` (N-160).
type Fst trait:
    fn items() -> scope [&]str
type H:
    with Fst
    xs []str
fn (scope &H) items() -> scope [&]str:
    return self.xs.span()
fn mk(c str) -> ^H:
    return ^H{xs: {c.repeat(30), c.repeat(20)}}
fn (scope &H) other() -> scope [&]str:
    var d ^Dyn[Fst] = mk('z')
    return d.items()
print(mk('a').other()[0])

--cytest: error
--CompileError: Cannot return a borrow of a place behind `d`. A `scope` function can only return borrows of places in `self` or behind the reference that `self` is or points to, because the caller checks only those. Return the reference (`^T`) instead.
--
--@MainPath():13:5:
--    return d.items()
--    ^~~~~~~~~~~~~~~~
--
