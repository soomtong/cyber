-- A local that keeps an element of a list that a branch expression gives (`(if (c) &ys[0] else &ys[1])[0]`) marks the
-- lists of the branches, so changing the element through a copy is caught (N-320).
type It:
    ns []int
fn mk(n int) -> It:
    return It{ns: {n, n + 1}}
fn put(a &&It):
    a.* = mk(100)
fn main():
    xs := [][]It{{mk(1)}, {mk(50)}}
    ys := xs
    k := 0
    v := &(if (k == 0) &ys[0] else &ys[1])[0].ns[0]
    print(v.*)
    put(&&xs[0][0])
    print(v.*)

--cytest: panic
--panic: Cannot change `xs[0][0]` while a local borrows `(if (k == 0) &ys[0] else &ys[1])[0].ns[0]`, which shares its memory, because the borrow would point to freed memory. Change it after the last use of that local.
--
--[trace]
--@MainPath():15:9 main:
--    put(&&xs[0][0])
--        ^
--@MainPath(): main
