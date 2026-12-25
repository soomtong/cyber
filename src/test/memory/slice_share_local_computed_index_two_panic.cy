-- A literal with two borrows at computed indexes marks the inner list of each (N-222).
type It:
    s str
type W:
    n int
    p &It
type W2:
    a &It
    b &It
fn mk(s str) -> It:
    return It{s: s.concat('!')}
fn put(a &&It):
    a.* = mk('new')
fn one() -> int:
    return 1
fn main():
    xs := [][]It{{mk('a')}, {mk('b')}}
    ys := xs
    k := 0
    v := W2{a: &ys[k + 0][0], b: &ys[k + 1][0]}
    put(&&xs[1][0])
    print(v.b.s)

--cytest: panic
--panic: Cannot change `xs[1][0]` while a local borrows `ys[k + 1][0]`, which shares its memory, because the borrow would point to freed memory. Change it after the last use of that local.
--
--[trace]
--@MainPath():21:9 main:
--    put(&&xs[1][0])
--        ^
--@MainPath(): main
