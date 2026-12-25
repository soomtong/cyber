-- The payload of a result that borrows behind another reference (N-161, N-165).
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
fn (scope &BX) m() -> scope ![&]str: return self.h.res()!
print((BX{h: mk('q')}).m()![0])

--cytest: error
--CompileError: Cannot return a borrow of a place behind `self.h`. A `scope` function can only return borrows of places in `self` or behind the reference that `self` is or points to, because the caller checks only those. Return the reference (`^T`) instead.
--
--@MainPath():13:38:
--fn (scope &BX) m() -> scope ![&]str: return self.h.res()!
--                                     ^~~~~~~~~~~~~~~~~~~~
--
