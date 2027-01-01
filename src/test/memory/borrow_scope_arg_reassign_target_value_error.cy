-- A value that holds borrows assigned as a whole (`v = V{p: &c, r: &first(v.p).ns[0]}`) changes the field that the
-- borrow goes through (N-356 review).
type It:
    ns []int
fn mk(n int) -> It:
    return It{ns: {n, n + 1, n + 2, n + 3, n + 4, n + 5, n + 6, n + 7}}
fn first(scope xs &[]It) -> scope &It:
    return &xs[0]
type H:
    p &[]It
    q &int
    n int
type HL:
    items []It
    n int
    q &int
global gb []It = {}
type V:
    p &[]It
    r &int
fn main():
    b := []It{mk(3)}
    gb = b
    c := []It{mk(5)}
    d := 5
    var v V = V{p: &b, r: &d}
    v = V{p: &c, r: &first(v.p).ns[0]}
    gb[0] = mk(100)
    junk := []int{7777, 7777, 7777, 7777, 7777, 7777, 7777, 7777}
    print(v.r.*)

--cytest: error
--CompileError: `v` keeps a borrow into the elements of a list that `v` reaches, which the same statement changes, so the list cannot be checked after it. Change `v` in another statement.
--
--@MainPath():27:30:
--    v = V{p: &c, r: &first(v.p).ns[0]}
--                             ^
--
