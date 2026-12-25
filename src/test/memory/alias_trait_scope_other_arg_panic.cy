-- A local that keeps what a trait method borrows from its `scope` argument marks that place (N-158 review).
type T trait:
    fn a() -> int
    fn i(n int) -> int
    fn p(s str, n int) -> int
    fn its() -> scope [&]str
    fn first() -> scope &str
    fn sel(scope o [&]str) -> scope [&]str
type E:
    with T
    xs []str
fn (&E) a() -> int: return self.xs.len()
fn (&E) i(n int) -> int: return n + self.xs.len()*10
fn (&E) p(s str, n int) -> int: return s.len() + n
fn (scope &E) its() -> scope [&]str: return self.xs.span()
fn (scope &E) first() -> scope &str: return &self.xs[0]
fn (&E) sel(scope o [&]str) -> scope [&]str: return o
fn inc(n &&int) -> int:
    n.* += 1
    return n.*
fn mk(s str) -> ^E: return ^E{xs: {s + 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa'}}
fn swap(d &&^Dyn[T]) -> int:
    d.* = mk('z')
    return 1
fn set(h ^E) -> int:
    h.xs = {'zz', 'y'}
    return 0
type BX:
    d ^Dyn[T]
fn f(d ^Dyn[T], e ^E, h ^E):
    k := d.sel(e.its())
    h.xs = {'zz'}
    print(k[0])
h := mk('q')
f(h, h, h)

--cytest: panic
--panic: Cannot change `h.xs` while a local borrows `e`, which shares its memory, because the borrow would point to freed memory. Change it after the last use of that local.
--
--[trace]
--@MainPath():32:5 f:
--    h.xs = {'zz'}
--    ^
--@MainPath():35:1 main:
--f(h, h, h)
--^
