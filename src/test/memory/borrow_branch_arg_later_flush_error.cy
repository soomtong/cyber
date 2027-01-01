-- A later argument that calls is found also when a borrow after it moves it into a hidden local (N-234, security
-- review).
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
    gi3(if (k == 1) &xs[0].ns[0] else &d, clob(), &xs[1].ns[0])

--cytest: error
--CompileError: `if (k == 1) &xs[0].ns[0] else &d` borrows into the elements of a list from a branch expression, but a later argument of this call could change the place before the call gets the borrow. Compute that argument in a statement before this one.
--
--@MainPath():24:9:
--    gi3(if (k == 1) &xs[0].ns[0] else &d, clob(), &xs[1].ns[0])
--        ^~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~
--
