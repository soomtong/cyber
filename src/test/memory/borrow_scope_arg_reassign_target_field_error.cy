-- The local that keeps the borrow is exempt only for an assignment of all of it when it is a borrow (`cur =
-- &cur.kids[0]`): `h.q, h.p = &first(h.p).ns[0], &c` changes the field that the borrow goes through (N-356 review).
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
fn main():
    b := []It{mk(3)}
    gb = b
    c := []It{mk(5)}
    d := 5
    var h H = H{p: &b, q: &d, n: 0}
    h.q, h.p = &first(h.p).ns[0], &c
    gb[0] = mk(100)
    junk := []int{7777, 7777, 7777, 7777, 7777, 7777, 7777, 7777}
    print(h.q.*)

--cytest: error
--CompileError: `h` keeps a borrow into the elements of a list that `h` reaches, which the same statement changes, so the list cannot be checked after it. Change `h` in another statement.
--
--@MainPath():24:25:
--    h.q, h.p = &first(h.p).ns[0], &c
--                        ^
--
