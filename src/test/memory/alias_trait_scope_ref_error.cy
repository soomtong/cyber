-- A local can not keep what a `scope` function borrows from a borrow of a `^Dyn[T]` (N-160 review).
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
fn f(b BX, d ^Dyn[T], h ^E):
    k := viar(&d)
    h.xs = {'zz'}
    print(k[0])
h := mk('q')
f(BX{d: h, h: h}, h, h)

--cytest: error
--CompileError: A `scope` call borrows the object of `d`, which it takes as a trait object. The borrow that it returns cannot be kept by a local, or by a call that can change the object. Read the value in the same expression, or take the concrete type.
--
--@MainPath():20:15:
--    k := viar(&d)
--              ^~
--
