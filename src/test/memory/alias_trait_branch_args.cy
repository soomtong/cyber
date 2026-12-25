-- A trait call in a branch of an argument, whose locals are declared after the held receiver (N-158). A `scope`
-- function that takes a `^Dyn[T]` by value returns a borrow of its object.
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
fn if1(d ^Dyn[T], c bool):
    print(d.i(if (c) d.a() else 2))
fn if3(d ^Dyn[T], c bool):
    print(d.p('k', if (c) d.a() else 2))
fn if4(d ^Dyn[T], c bool):
    print(d.p('%{if (c) d.a() else 1}', 1))
fn if5(d ^Dyn[T], c bool):
    print(d.i(1 + (if (c) d.a() else 2)))
fn if6(d ^Dyn[T], c bool):
    q := []^Dyn[T]{d}
    print(q[0].i(if (c) d.a() else 2))
fn if7(d ^Dyn[T], c bool):
    n := 1
    print(n + (if (c) d.i(inc(&&n)) else 2))
    print(n)
fn if8(d ^Dyn[T], c bool):
    n := 1
    print(n + (if (c) 'x'.repeat(inc(&&n)).len() else 2))
fn if9(d ^Dyn[T], c bool):
    e := d
    print(e.i(if (c) swap(&&e) else 2))
    print(e.a())
fn if10(d ^Dyn[T], c bool):
    print(d.i(d.i(if (c) d.i(if (c) d.a() else 1) else 2)))
fn if11(d ^Dyn[T], c bool):
    b := BX{d: d}
    print(b.d.i(if (c) swap(&&b.d) else 2))
fn if14(d ^Dyn[T], c bool):
    print(d.p(if (c) d.its()[0] else 'x', 1))
fn many(d ^Dyn[T], c bool):
    xs := {d.a(), d.a(), d.a(), d.a(), d.a(), d.a(), d.a(), d.a(), d.a(), d.a(), d.a(), d.a(), d.a(), d.a(), d.a(), d.a(), d.a(), d.a(), d.a(), d.a(), d.a(), d.a(), d.a(), d.a(), d.a(), d.a(), d.a(), d.a(), d.a(), d.a(), d.a(), d.a(), d.a(), d.a(), d.a(), d.a(), d.a(), d.a(), d.a(), d.a(), d.a(), d.a(), d.a(), d.a(), d.a(), d.a(), d.a(), d.a(), d.a(), d.a(), d.a(), d.a(), d.a(), d.a(), d.a(), d.a(), d.a(), d.a(), d.a(), d.a(), d.a(), d.a(), d.a(), d.a(), d.a(), d.a(), d.a(), d.a(), d.a(), d.a(), d.a(), d.a(), d.a(), d.a(), d.a(), d.a(), d.a(), d.a(), d.a(), d.a()}
    print(xs.len())
fn go2(d ^Dyn[T], c bool):
    print(go(d)[0].len())
    for go(d) |x|: print(x.len())
fn fst(d ^Dyn[T], c bool):
    print(fst(d).len())
if1(mk('q'), true)
if3(mk('q'), true)
if4(mk('q'), true)
if5(mk('q'), true)
if6(mk('q'), true)
if7(mk('q'), true)
if8(mk('q'), true)
if9(mk('q'), true)
if10(mk('q'), true)
if11(mk('q'), true)
if14(mk('q'), true)
many(mk('q'), true)
go2(mk('q'), true)
fst(mk('q'), true)

--cytest: pass
--11
--2
--2
--12
--11
--13
--2
--3
--11
--1
--31
--11
--34
--80
--33
--33
--33
