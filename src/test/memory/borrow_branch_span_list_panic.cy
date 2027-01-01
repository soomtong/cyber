-- A span that a branch gives of the elements of a list (`ys[0].span()`) marks that list, so changing an element through
-- a copy panics while a local keeps a borrow of it (N-323).
type It:
    ns []int
fn mk(n int) -> It:
    return It{ns: {n, n + 1}}
fn put(a &&It):
    a.* = mk(100)
fn main():
    xs := [][]It{{mk(1)}}
    ys := xs
    zs := [][]It{{mk(7)}}
    k := 0
    v := &(if (k == 0) ys[0].span() else zs[0].span())[0].ns[0]
    print(v.*)
    put(&&xs[0][0])
    print(v.*)

--cytest: panic
--panic: Cannot change `xs[0][0]` while a local borrows `(if (k == 0) ys[0].span() else zs[0].span())[0].ns[0]`, which shares its memory, because the borrow would point to freed memory. Change it after the last use of that local.
--
--[trace]
--@MainPath():16:9 main:
--    put(&&xs[0][0])
--        ^
--@MainPath(): main
