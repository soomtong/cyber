use test

-- A branch borrow at a computed index that the end of the statement can mark again, or that the local does not keep,
-- is not the error of N-319.
type It:
    ns []int
fn mk(n int) -> It:
    return It{ns: {n, n + 1}}
type T:
    x int
fn (&T) pick(scope a &It) -> scope &int:
    return &a.ns[0]
fn main():
    xs := [][]It{{mk(1)}, {mk(50)}}
    ys := xs
    zs := []It{mk(7), mk(9)}
    k := 0
    j := 0
    -- The outermost list is read again.
    a := if (k == 0) &zs[k + 0].ns[0] else &zs[0].ns[1]
    -- The computed index is the last one, or a constant leads to it.
    b := if (k == 0) &ys[0][k + 0].ns[0] else &ys[1][0].ns[0]
    -- A branch expression in the condition or in an index is not kept.
    c := if ((if (k == 0) &ys[k + 0][0] else &ys[k + 1][0]).ns[0] > 0) &zs[0].ns[0] else &zs[0].ns[1]
    d := if (k == 0) &zs[0].ns[0] else &zs[0].ns[(if (j == 0) &ys[k + 0][0] else &ys[k + 1][0]).ns[0]]
    n := (if (k == 0) &ys[k + 0][0] else &ys[k + 1][0]).ns[0]
    -- The hidden locals of two branch expressions can share an IR id.
    e := if (k == 0) &zs[(if (j == 0) &ys[k + 0][0] else &ys[k + 1][0]).ns[0] - 1].ns[0] else (if (j == 0) &zs[0].ns[0] else &zs[0].ns[1])
    -- The body of a `?.` chain is a branch of its own.
    t := T{x: 1}
    o := ?&T(&t)
    f := if ((o?.pick(&ys[k + 0][0])).?.* > 0) &zs[0].ns[0] else &zs[0].ns[1]
    test.eq(7, a.*)
    test.eq(1, b.*)
    test.eq(7, c.*)
    test.eq(7, d.*)
    test.eq(1, n)
    test.eq(7, e.*)
    test.eq(7, f.*)

--cytest: pass
