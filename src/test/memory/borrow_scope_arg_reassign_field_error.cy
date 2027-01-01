-- A statement that keeps a borrow through a field of a local cannot assign that field too
-- (`v, h.p = &first(h.p).ns[0], &c`): the mark would read the other list (N-356 review).
type It:
    ns []int
fn mk(n int) -> It:
    return It{ns: {n, n + 1, n + 2, n + 3, n + 4, n + 5, n + 6, n + 7}}
fn first(scope xs &[]It) -> scope &It:
    return &xs[0]
type H:
    p &[]It
global gb []It = {}
fn main():
    b := []It{mk(3)}
    gb = b
    c := []It{mk(5)}
    var h H = H{p: &b}
    d := 5
    var v &int = &d
    v, h.p = &first(h.p).ns[0], &c
    gb[0] = mk(100)
    print(v.*)

--cytest: error
--CompileError: `p` keeps a borrow into the elements of a list that `h` reaches, which the same statement changes, so the list cannot be checked after it. Change `h` in another statement.
--
--@MainPath():19:23:
--    v, h.p = &first(h.p).ns[0], &c
--                      ^
--
