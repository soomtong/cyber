-- A borrow of the object of a `^Dyn[T]` that a `scope` function takes by value can not be kept, like one that a
-- method of it returns (N-158 review).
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
fn go(scope d ^Dyn[T]) -> scope [&]str: return d.its()
fn fst(scope d ^Dyn[T]) -> scope &str: return d.first()
fn f(d ^Dyn[T], h ^E):
    k := go(d)
    h.xs = {'zz'}
    print(k[0])
h := mk('q')
f(h, h)

--cytest: error
--CompileError: A `scope` call borrows the object of `d`, which it takes as a trait object. The borrow that it returns cannot be kept by a local, or by a call that can change the object. Read the value in the same expression, or take the concrete type.
--
--@MainPath():34:13:
--    k := go(d)
--            ^
--
