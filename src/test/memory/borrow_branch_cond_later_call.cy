-- A borrow in the condition of a branch expression is not kept by the local that keeps the value, so a later call in
-- the condition does not count against it (N-322).
use test

type It:
    ns []int
type T:
    x int
fn mk(n int) -> It:
    return It{ns: {n, n + 1}}
fn (&T) pick(scope a &It) -> scope &int:
    return &a.ns[0]
fn cnt3(a ?&int) -> int:
    return 1
fn cnt(a &int) -> int:
    return a.*
fn main():
    xs := [][]It{{mk(1)}, {mk(50)}}
    ys := xs
    zs := [][]It{{mk(7)}}
    j := 0
    k := 0
    t := T{x: 1}
    o := ?&T(&t)
    a := if (cnt3(o?.pick(&ys[0][0])) > 0) &zs[0][0].ns[0] else &zs[0][0].ns[1]
    test.eq(7, a.*)
    b := if (cnt(&(if (j == 0) &ys[0][0] else &ys[1][0]).ns[0]) > 0) &zs[0][0].ns[1] else &zs[0][0].ns[0]
    test.eq(8, b.*)
    c := if (cnt3(o?.pick(&ys[k + 0][0])) > 0) &zs[0][0].ns[0] else &zs[0][0].ns[1]
    test.eq(7, c.*)

--cytest: pass
