-- A local that keeps a place in the result of a call that returns a borrow into an element at a computed index
-- (`&inner(&ys[k + 0][0]).*`) borrows that element, so changing it is caught (N-318).
type It:
    ns []int
type W:
    a &int
fn mk(n int) -> It:
    return It{ns: {n, n + 1, n + 2, n + 3, n + 4, n + 5, n + 6, n + 7}}
fn put(a &&It):
    a.* = mk(100)
fn inner(scope a &It) -> scope &int:
    return &a.ns[0]
fn pr(i int) -> int:
    return i
fn main():
    xs := [][]It{{mk(1)}, {mk(50)}}
    ys := xs
    k := 0
    v := W{a: &inner(&ys[pr(0)][0]).*}
    print(v.a.*)
    put(&&xs[0][0])
    print(v.a.*)

--cytest: panic
--panic: Cannot change `xs[0][0]` while a local borrows `ys[pr(0)][0]`, which shares its memory, because the borrow would point to freed memory. Change it after the last use of that local.
--
--[trace]
--@MainPath():21:9 main:
--    put(&&xs[0][0])
--        ^
--@MainPath(): main
