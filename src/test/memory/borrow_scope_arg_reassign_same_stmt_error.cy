-- A local that keeps a borrow through a `scope` call of a local cannot be assigned together with that local in one
-- statement (`v, p = &first(p).ns[0], &c`, N-356 review): the mark would read the other list.
type It:
    ns []int
fn mk(n int) -> It:
    return It{ns: {n, n + 1, n + 2, n + 3, n + 4, n + 5, n + 6, n + 7}}
fn first(scope xs &[]It) -> scope &It:
    return &xs[0]
global gb []It = {}
fn main():
    b := []It{mk(3)}
    gb = b
    c := []It{mk(5)}
    var p &[]It = &b
    d := 5
    var v &int = &d
    v, p = &first(p).ns[0], &c
    gb[0] = mk(100)
    print(v.*)

--cytest: error
--CompileError: `v` keeps a borrow into the elements of a list that `p` reaches, which the same statement changes, so the list cannot be checked after it. Change `p` in another statement.
--
--@MainPath():17:19:
--    v, p = &first(p).ns[0], &c
--                  ^
--
