-- A `scope` method can not return a borrow of the object behind a `^Dyn[T]` field (N-160).
type Fst trait:
    fn items() -> scope [&]str
type H:
    with Fst
    xs []str
fn (scope &H) items() -> scope [&]str:
    return self.xs.span()
fn mk(c str) -> ^H:
    return ^H{xs: {c.repeat(30), c.repeat(20)}}
type Box:
    d ^Dyn[Fst]
fn (scope &Box) its() -> scope [&]str:
    return self.d.items()
print(^Box{d: mk('a')}.its()[0])

--cytest: error
--CompileError: Cannot return a borrow of a place behind `self.d`. A `scope` function can only return borrows of places in `self` or behind the reference that `self` is or points to, because the caller checks only those. Return the reference (`^T`) instead.
--
--@MainPath():14:5:
--    return self.d.items()
--    ^~~~~~~~~~~~~~~~~~~~~
--
