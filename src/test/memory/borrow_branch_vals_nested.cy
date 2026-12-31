-- The values of a branch expression are those of its own branches, not those of a `?.` chain or a branch expression
-- in its condition or in the condition of an `else if` (N-320).
use test

type It:
    ns []int
type T:
    x int
fn mk(n int) -> It:
    return It{ns: {n, n + 1}}
fn (&T) pick(scope a &It) -> scope &int:
    return &a.ns[0]
fn main():
    xs := [][]It{{mk(1)}, {mk(50)}}
    ys := xs
    ws := xs[0]
    zz := xs[1]
    k := 0
    t := T{x: 1}
    o := ?&T(&t)
    a := &(if ((o?.pick(&ys[0][0])).?.* > 0) &ws else &zz)[0].ns[1]
    test.eq(2, a.*)
    b := &(if (k == 1) &zz else if ((if (k == 0) &ys[0] else &ys[1])[0].ns[0] > 0) &ws else &zz)[0].ns[0]
    test.eq(1, b.*)
    c := &(if (k == 0) (if (k == 0) &ws else &zz) else &zz)[0].ns[0]
    test.eq(1, c.*)

--cytest: pass
