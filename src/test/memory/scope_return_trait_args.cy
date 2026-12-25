-- What `scope` functions borrow from their own `^Dyn[T]` parameter can be returned, and read in an expression
-- (N-160 review).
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
fn w(scope d &^Dyn[T]) -> scope [&]str: return viar(d)
fn w2(scope d &^Dyn[T]) -> scope [&]str: return d.*.sel(d)
fn w3(scope d ^Dyn[T]) -> scope [&]str: return go(d)
fn w4(scope h ^E) -> scope [&]str: return go(h)
fn f(d ^Dyn[T], h ^E):
    print(viar(&d)[0].len())
    for viar(&d) |x|: print(x.len())
    print(w(&d)[0].len() + w2(&d)[0].len() + w3(d)[0].len() + w4(h)[0].len())
    print(d.sel(&d)[0].len())
h := mk('q')
f(h, h)

--cytest: pass
--33
--33
--132
--33
