-- A local that keeps an element of a list in the result of a call that returns a borrow into an element at a computed
-- index (`&same(&ys[k + 0][0]).ns[1]`) borrows that element too, so changing it is caught (N-318).
type It:
    ns []int
fn mk(n int) -> It:
    return It{ns: {n, n + 1, n + 2, n + 3, n + 4, n + 5, n + 6, n + 7}}
fn put(a &&It):
    a.* = mk(100)
fn same(scope a &It) -> scope &It:
    return a
fn main():
    xs := [][]It{{mk(1)}, {mk(50)}}
    ys := xs
    k := 0
    u := &same(&ys[k + 0][0]).ns[1]
    print(u.*)
    put(&&xs[0][0])
    print(u.*)

--cytest: panic
--panic: Cannot change `xs[0][0]` while a local borrows `ys[k + 0][0]`, which shares its memory, because the borrow would point to freed memory. Change it after the last use of that local.
--
--[trace]
--@MainPath():17:9 main:
--    put(&&xs[0][0])
--        ^
--@MainPath(): main
