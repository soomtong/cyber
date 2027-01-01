-- A branch expression of lists as the `scope` argument lent to another borrow argument (`sts(&&bp, if (k == 0) &b
-- else &b2)`) marks the list of the branch that ran while the local behind that argument is used (N-357 review).
type It:
    ns []int
fn mk(n int) -> It:
    return It{ns: {n, n + 1, n + 2, n + 3, n + 4, n + 5, n + 6, n + 7}}
type D:
    its []It
fn md() -> D:
    return D{its: {mk(1), mk(2)}}
fn first(scope xs &[]It) -> scope &It:
    return &xs[0]
type Bp:
    p &int
global gb []It = {}
fn sts(dst &&Bp, scope xs &[]It) -> int:
    dst.p = &xs[0].ns[0]
    return 1
fn main():
    d := 3
    b := []It{mk(3)}
    b2 := []It{mk(4)}
    gb = b
    bp := Bp{p: &d}
    k := 0
    _ = sts(&&bp, if (k == 0) &b else &b2)
    gb[0] = mk(100)
    junk := []int{7777, 7777, 7777, 7777, 7777, 7777, 7777, 7777}
    print(bp.p.*)

--cytest: panic
--panic: Cannot change `gb[0]` while a local borrows `if (k == 0) &b else &b2`, which shares its memory, because the borrow would point to freed memory. Change it after the last use of that local.
--
--[trace]
--@MainPath():27:5 main:
--    gb[0] = mk(100)
--    ^
--@MainPath(): main
