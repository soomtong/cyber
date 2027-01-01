-- A local that keeps a borrow into a list that an option local gives through `?else` cannot be assigned together
-- with that option in one statement: the mark would read the option again after the statement (N-356 review).
type It:
    ns []int
fn mk(n int) -> It:
    return It{ns: {n, n + 1, n + 2, n + 3, n + 4, n + 5, n + 6, n + 7}}
fn first(scope xs &[]It) -> scope &It:
    return &xs[0]
fn main():
    a := []It{mk(1)}
    b := []It{mk(3)}
    d := 5
    var o ?&[]It = &b
    var v &int = &d
    v, o = &first(o ?else &a).ns[0], none
    print(v.*)

--cytest: error
--CompileError: `first(o ?else &a)` keeps a borrow into the elements of a list that `o` reaches, which the same statement changes, so the list cannot be checked after it. Change `o` in another statement.
--
--@MainPath():15:13:
--    v, o = &first(o ?else &a).ns[0], none
--            ^~~~~~~~~~~~~~~~~
--
