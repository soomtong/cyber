-- A local that keeps the borrow that a call, read through a field of its result, returns into an element at a computed index borrows
-- that element, so changing it is caught (N-318).
type It:
    ns []int
type W:
    a &int
type Tr trait:
    fn at(scope a &It) -> scope &int
type Imp:
    with Tr
    n int
fn (&Imp) at(scope a &It) -> scope &int:
    return &a.ns[0]
fn mk(n int) -> It:
    return It{ns: {n, n + 1, n + 2, n + 3, n + 4, n + 5, n + 6, n + 7}}
fn put(a &&It):
    a.* = mk(100)
fn inner(scope a &It) -> scope &int:
    return &a.ns[0]
fn mkw(scope a &int) -> scope W:
    return W{a: a}
fn main():
    xs := [][]It{{mk(1)}, {mk(50)}}
    ys := xs
    k := 0
    var tr ^Dyn[Tr] = ^Imp{n: 1}
    v := mkw(inner(&ys[k + 0][0])).a
    print(v.*)
    put(&&xs[0][0])
    print(v.*)

--cytest: panic
--panic: Cannot change `xs[0][0]` while a local borrows `ys[k + 0][0]`, which shares its memory, because the borrow would point to freed memory. Change it after the last use of that local.
--
--[trace]
--@MainPath():29:9 main:
--    put(&&xs[0][0])
--        ^
--@MainPath(): main
