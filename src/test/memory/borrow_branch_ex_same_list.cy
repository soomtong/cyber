-- The places of two branches in the same list are marked once for an exclusive borrow (`ys` of
-- `if (c) &&ys[0][0] else &&ys[1][0]`), so the borrow does not conflict with itself.
use test

type It:
    ns []int
fn mk(n int) -> It:
    return It{ns: {n, n + 1}}
fn main():
    xs := [][]It{{mk(1)}, {mk(50)}}
    ys := xs
    k := 0
    v := &&(if (k == 0) &&ys[0] else &&ys[1])[0].ns[0]
    v.* = 9
    test.eq(9, ys[0][0].ns[0])
    w := if (k == 0) &&ys[0][0].ns[1] else &&ys[1][0].ns[1]
    w.* = 8
    test.eq(8, ys[0][0].ns[1])

--cytest: pass
