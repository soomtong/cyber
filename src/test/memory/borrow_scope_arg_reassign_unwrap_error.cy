-- A statement that keeps a borrow through a field in the payload of an option field cannot assign that field too
-- (`v, ho.o.?.p = &first(ho.o.?.p).ns[0], &c`, N-356 review).
type It:
    ns []int
fn mk(n int) -> It:
    return It{ns: {n, n + 1, n + 2, n + 3, n + 4, n + 5, n + 6, n + 7}}
fn first(scope xs &[]It) -> scope &It:
    return &xs[0]
type H:
    p &[]It
type O:
    o ?H
global gb []It = {}
fn main():
    b := []It{mk(3)}
    gb = b
    c := []It{mk(5)}
    var ho O = O{o: H{p: &b}}
    d := 5
    var v &int = &d
    v, ho.o.?.p = &first(ho.o.?.p).ns[0], &c
    gb[0] = mk(100)
    print(v.*)

--cytest: error
--CompileError: `p` keeps a borrow into the elements of a list that `ho` reaches, which the same statement changes, so the list cannot be checked after it. Change `ho` in another statement.
--
--@MainPath():21:33:
--    v, ho.o.?.p = &first(ho.o.?.p).ns[0], &c
--                                ^
--
