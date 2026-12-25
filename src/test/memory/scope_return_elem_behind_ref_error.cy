-- An element of a span that borrows behind another reference (N-165).
type E:
    xs []str
fn (scope &E) its() -> scope [&]str: return self.xs.span()
fn (scope &E) res() -> scope ![&]str: return self.xs.span()
type W:
    p &str
type WS:
    p [&]str
fn mk(s str) -> ^E: return ^E{xs: {s + 'aaaaaaaaaaaaaaaaaaaaaaaa', s + 'bbbbbbbbbbbbbbbbbbbbbbbb'}}
type BX:
    h ^E
fn (scope &BX) m() -> scope &str: return &self.h.its()[0]
b := BX{h: mk('q')}
print(b.m().*)

--cytest: error
--CompileError: Cannot return a borrow of a place behind `self.h`. A `scope` function can only return borrows of places in `self` or behind the reference that `self` is or points to, because the caller checks only those. Return the reference (`^T`) instead.
--
--@MainPath():13:35:
--fn (scope &BX) m() -> scope &str: return &self.h.its()[0]
--                                  ^~~~~~~~~~~~~~~~~~~~~~~
--
