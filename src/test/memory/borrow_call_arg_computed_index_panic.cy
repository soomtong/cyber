-- A call that returns a borrow into an element at a computed index stays in place when a local keeps the borrow, so
-- the index is held and the later change is caught (N-223 review: holding the call lost the index).
type It:
    ns []int
type W1:
    a &int
type W2:
    a &int
    n int
type W3:
    a &int
    b &It
fn mk(n int) -> It:
    return It{ns: {n, n + 1, n + 2, n + 3, n + 4, n + 5, n + 6, n + 7}}
fn put(a &&It):
    a.* = mk(100)
fn inner(scope a &It) -> scope &int:
    return &a.ns[0]
fn pick2(scope a &int, b &It) -> scope &int:
    return a
fn pick3(scope a &int, n int) -> scope &int:
    return a

fn main():
    xs := [][]It{{mk(1)}, {mk(50)}}
    ys := xs
    k := 0
    c := ?int(none)
    o := mk(9)
    v := W2{a: inner(&ys[k + 0][0]), n: c ?else 1}
    k = 1
    put(&&xs[0][0])
    junk := []int{7777, 7777, 7777, 7777, 7777, 7777, 7777, 7777}
    print(v.a.*)
    print(junk.len())

--cytest: panic
--panic: Cannot change `xs[0][0]` while a local borrows `ys[k + 0][0]`, which shares its memory, because the borrow would point to freed memory. Change it after the last use of that local.
--
--[trace]
--@MainPath():32:9 main:
--    put(&&xs[0][0])
--        ^
--@MainPath(): main
