-- A branch expression inside a literal passed to a call marks the lists of the branch that ran while the call runs
-- (N-356).
type It:
    ns []int
fn mk(n int) -> It:
    return It{ns: {n, n + 1, n + 2, n + 3, n + 4, n + 5, n + 6, n + 7}}
global gx []It = {}
fn g(r &int):
    gx[0] = mk(100)
    junk := []int{7777, 7777, 7777, 7777, 7777, 7777, 7777, 7777}
    print(r.*)
fn g2(r &int, q &int):
    gx[0] = mk(100)
    junk := []int{7777, 7777, 7777, 7777, 7777, 7777, 7777, 7777}
    print(r.* + q.*)
fn gs(s [&]int):
    gx[0] = mk(100)
    junk := []int{7777, 7777, 7777, 7777, 7777, 7777, 7777, 7777}
    print(s[1])
fn clob() -> int:
    gx[0] = mk(100)
    junk := []int{7777, 7777, 7777, 7777, 7777, 7777, 7777, 7777}
    return 1
fn gi(r &int, n int):
    print(r.* + n)
type V:
    r &int
fn gv(v V):
    gx[0] = mk(100)
    junk := []int{7777, 7777, 7777, 7777, 7777, 7777, 7777, 7777}
    print(v.r.*)
fn main():
    xs := []It{mk(1), mk(2)}
    gx = xs
    d := 5
    k := 1
    gv(V{r: if (k == 1) &xs[0].ns[0] else &d})


--cytest: panic
--panic: Cannot change `gx[0]` while a call or a loop up the stack borrows `V{r: if (k == 1) &xs[0].ns[0] else &d}`, which shares its memory, because the borrow would point to freed memory. Change it after that call or loop ends.
--
--[trace]
--@MainPath():29:5 gv:
--    gx[0] = mk(100)
--    ^
--@MainPath():37:5 main:
--    gv(V{r: if (k == 1) &xs[0].ns[0] else &d})
--    ^
--@MainPath(): main
