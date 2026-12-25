-- An element of a span in a local, which borrows behind another reference (N-165).
type T trait:
    fn its() -> scope [&]str
type E:
    with T
    xs []str
fn (scope &E) its() -> scope [&]str: return self.xs.span()
fn mk(s str) -> ^E: return ^E{xs: {s + 'aaaaaaaaaaaaaaaaaaaaaaaa', s + 'bbbbbbbbbbbbbbbbbbbbbbbb'}}
type BX:
    h ^E
fn (scope &BX) m() -> scope &str:
    k := self.h.its()
    return &k[0]
b := BX{h: mk('q')}
print(b.m().*)

--cytest: error
--CompileError: Cannot return a borrow of a place behind `k`. A `scope` function can only return borrows of places in `self` or behind the reference that `self` is or points to, because the caller checks only those. Return the reference (`^T`) instead.
--
--@MainPath():13:5:
--    return &k[0]
--    ^~~~~~~~~~~~
--
