-- A borrow that the option side of `?else` stored behind another argument stays marked also when the default side
-- ran (N-357 review).
type It:
    ns []int
fn mk(n int) -> It:
    return It{ns: {n, n + 1, n + 2, n + 3, n + 4, n + 5, n + 6, n + 7}}
type Bp:
    p &int
fn stp(dst &&Bp, scope xs &[]It, n int) -> scope ?&[]It:
    dst.p = &xs[0].ns[0]
    if n > 5:
        return none
    return xs
global gb []It = {}
fn main():
    a := []It{mk(1)}
    b := []It{mk(3)}
    gb = b
    d := 5
    bp := Bp{p: &d}
    n := 9
    w := stp(&&bp, &b, n) ?else &a
    gb[0] = mk(100)
    junk := []int{7777, 7777, 7777, 7777, 7777, 7777, 7777, 7777}
    print(bp.p.*)
    print(w[0].ns[0])

--cytest: panic
--panic: Cannot change `gb[0]` while a local borrows `b`, which shares its memory, because the borrow would point to freed memory. Change it after the last use of that local.
--
--[trace]
--@MainPath():23:5 main:
--    gb[0] = mk(100)
--    ^
--@MainPath(): main
