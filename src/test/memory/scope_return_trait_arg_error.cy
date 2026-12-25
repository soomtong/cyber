-- A `scope` function can not return what another one borrows from a `^Dyn[T]` field given by value (N-160 review).
type T trait:
    fn its() -> scope [&]str
    fn sel(scope o &^Dyn[T]) -> scope [&]str
type E:
    with T
    xs []str
fn (scope &E) its() -> scope [&]str: return self.xs.span()
fn (&E) sel(scope o &^Dyn[T]) -> scope [&]str: return o.*.its()
fn mk(s str) -> ^E: return ^E{xs: {s + 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa'}}
fn go(scope d ^Dyn[T]) -> scope [&]str: return d.its()
fn viar(scope d &^Dyn[T]) -> scope [&]str: return d.*.its()
fn use2(s [&]str, h ^E) -> str:
    h.xs = {'zz', 'y'}
    return s[0]
type BX:
    d ^Dyn[T]
    h ^E
fn (scope &BX) m() -> scope [&]str: return go(self.d)
fn f(b BX, d ^Dyn[T], h ^E):
    k := b.m()
    h.xs = {'zz'}
    print(k[0])
h := mk('q')
f(BX{d: h, h: h}, h, h)

--cytest: error
--CompileError: Cannot return a borrow of a place behind `self.d`. A `scope` function can only return borrows of places in `self` or behind the reference that `self` is or points to, because the caller checks only those. Return the reference (`^T`) instead.
--
--@MainPath():19:37:
--fn (scope &BX) m() -> scope [&]str: return go(self.d)
--                                    ^~~~~~~~~~~~~~~~~
--
