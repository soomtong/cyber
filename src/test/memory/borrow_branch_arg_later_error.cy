-- A branch expression passed as an argument is computed before a later argument that runs code, which could change the
-- place before the call gets the borrow (N-234, review).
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
fn main():
    xs := []It{mk(1), mk(2)}
    gx = xs
    d := 5
    k := 1
    gi(if (k == 1) &xs[0].ns[0] else &d, clob())


--cytest: error
--CompileError: `if (k == 1) &xs[0].ns[0] else &d` borrows into the elements of a list from a branch expression, but a later argument of this call could change the place before the call gets the borrow. Compute that argument in a statement before this one.
--
--@MainPath():31:8:
--    gi(if (k == 1) &xs[0].ns[0] else &d, clob())
--       ^~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~
--
