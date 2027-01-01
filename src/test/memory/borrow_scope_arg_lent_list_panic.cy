-- A function can store a borrow into its `scope` argument behind another borrow argument (`dst.p = &xs[0].ns[0]`).
-- The local behind that argument keeps the lists of the `scope` argument marked (N-357 review).
type It:
    ns []int
fn mk(n int) -> It:
    return It{ns: {n, n + 1, n + 2, n + 3, n + 4, n + 5, n + 6, n + 7}}
type Bp:
    p &int
global gb []It = {}
fn sts(dst &&Bp, scope xs &[]It) -> int:
    dst.p = &xs[0].ns[0]
    return 1
fn main():
    d := 3
    b := []It{mk(3)}
    gb = b
    bp := Bp{p: &d}
    _ = sts(&&bp, &b)
    gb[0] = mk(100)
    junk := []int{7777, 7777, 7777, 7777, 7777, 7777, 7777, 7777}
    print(bp.p.*)

--cytest: panic
--panic: Cannot change `gb[0]` while a local borrows `b`, which shares its memory, because the borrow would point to freed memory. Change it after the last use of that local.
--
--[trace]
--@MainPath():19:5 main:
--    gb[0] = mk(100)
--    ^
--@MainPath(): main
