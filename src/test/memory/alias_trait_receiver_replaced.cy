-- The loop holds the object of the receiver, which a later part of the iterable replaces (N-43).
type Fst trait:
    fn items() -> scope [&]str
type H:
    with Fst
    xs []str
fn (scope &H) items() -> scope [&]str:
    return self.xs.span()
fn mk(c str) -> ^H:
    return ^H{xs: {c.repeat(30), c.repeat(20)}}
type R trait:
    fn rows() -> scope [&][]str
type HR:
    with R
    rs [][]str
fn (scope &HR) rows() -> scope [&][]str: return self.rs.span()
fn swap(p &&^Dyn[R]) -> int:
    p.* = ^HR{rs: {{'n'}}}
    return 0
fn f():
    var d ^Dyn[R] = ^HR{rs: {{'a'.repeat(30), 'b'.repeat(30)}}}
    for d.rows()[swap(&&d)].span() |x|:
        print(x)
f()

--cytest: pass
--aaaaaaaaaaaaaaaaaaaaaaaaaaaaaa
--bbbbbbbbbbbbbbbbbbbbbbbbbbbbbb
