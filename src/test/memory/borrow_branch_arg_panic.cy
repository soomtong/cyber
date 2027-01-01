-- A branch expression passed straight as an argument marks, while the call runs, the lists that the branch that ran
-- borrows into (`g(if (b) &xs[i].ns[0] else &d)`, also a span). The path of a branch that did not run is not read
-- (N-234).
type It:
    ns []int
fn mk(n int) -> It:
    return It{ns: {n, n + 1, n + 2, n + 3}}
global gx []It = {}
fn show(r &int):
    print(r.*)
fn g(r &int):
    gx[0] = mk(100)
    print(r.*)
fn gs(s [&]int):
    print(s[1])
fn main():
    xs := []It{mk(1), mk(2)}
    gx = xs
    d := 5
    ds := []int{9, 10}
    i := 9
    show(if (i < 1) &xs[i].ns[0] else &d)
    i = 0
    gs(if (i < 1) xs[i].ns.span() else ds.span())
    g(if (i < 1) &xs[i].ns[0] else &d)

--cytest: panic
--panic: Cannot change `gx[0]` while a call or a loop up the stack borrows `if (i < 1) &xs[i].ns[0] else &d`, which shares its memory, because the borrow would point to freed memory. Change it after that call or loop ends.
--
--[trace]
--@MainPath():12:5 g:
--    gx[0] = mk(100)
--    ^
--@MainPath():25:5 main:
--    g(if (i < 1) &xs[i].ns[0] else &d)
--    ^
--@MainPath(): main
