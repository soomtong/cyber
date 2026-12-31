-- A local that keeps an element of a list that a branch borrows whole (`(if (c) &ws else &zz)[0]`) marks the lists of
-- the branches (N-320).
type It:
    ns []int
fn mk(n int) -> It:
    return It{ns: {n, n + 1}}
fn put(a &&It):
    a.* = mk(100)
fn main():
    xs := [][]It{{mk(1)}, {mk(50)}}
    ws := xs[0]
    zz := xs[1]
    k := 0
    v := &(if (k == 0) &ws else &zz)[0].ns[0]
    print(v.*)
    put(&&xs[0][0])
    print(v.*)

--cytest: panic
--panic: Cannot change `xs[0][0]` while a local borrows `(if (k == 0) &ws else &zz)[0].ns[0]`, which shares its memory, because the borrow would point to freed memory. Change it after the last use of that local.
--
--[trace]
--@MainPath():16:9 main:
--    put(&&xs[0][0])
--        ^
--@MainPath(): main
