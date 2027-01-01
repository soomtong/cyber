-- A branch that borrows into an element that a `scope` call lends marks the whole list that the call takes, which the
-- callee changes through a copy (N-234, security review).
type It:
    ns []int
fn mk(n int) -> It:
    return It{ns: {n, n + 1, n + 2, n + 3, n + 4, n + 5, n + 6, n + 7}}
global gx []It = {}
fn clob() -> int:
    gx[0] = mk(100)
    return 1
fn gi3(r &int, n int, q &int):
    print(r.* + n + q.*)
fn items(scope rs &[]It) -> scope [&]It:
    return rs.span()
fn g(r &int):
    gx[0] = mk(100)
    junk := []int{7777, 7777, 7777, 7777, 7777, 7777, 7777, 7777}
    print(r.*)
fn main():
    xs := []It{mk(1), mk(2)}
    gx = xs
    d := 5
    k := 1
    k = 0
    g(if (k == 0) &items(&xs)[0].ns[0] else &d)

--cytest: panic
--panic: Cannot change `gx[0]` while a call or a loop up the stack borrows `if (k == 0) &items(&xs)[0].ns[0] else &d`, which shares its memory, because the borrow would point to freed memory. Change it after that call or loop ends.
--
--[trace]
--@MainPath():16:5 g:
--    gx[0] = mk(100)
--    ^
--@MainPath():25:5 main:
--    g(if (k == 0) &items(&xs)[0].ns[0] else &d)
--    ^
--@MainPath(): main
