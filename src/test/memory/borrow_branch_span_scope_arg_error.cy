-- A span that a branch gives from a list at a computed index can be kept as it is, but not given to a `scope` call
-- whose result a local keeps (`first(if ...)`): that result does not mark the buffer when it is borrowed through
-- (N-329).
type It:
    ns []int
fn mk(n int) -> It:
    return It{ns: {n, n + 1}}
fn first(scope s [&]It) -> scope &It:
    return &s[0]
fn main():
    cube := [][]It{{mk(1)}, {mk(2)}}
    dflt := []It{mk(9)}
    k := 0
    sp := if (k == 0) cube[k + 1].span() else dflt.span()
    print(sp[0].ns[0])
    v0 := first(if (k == 0) cube[k + 1].span() else dflt.span())
    print(v0.ns[0])

--cytest: error
--CompileError: `cube[k + 1].span()` borrows into the elements of a list in a branch that cannot be found again after the statement (a computed index or a call), so the borrow cannot be checked while a local keeps it. Compute the index or the list in a statement before this one.
--
--@MainPath():16:29:
--    v0 := first(if (k == 0) cube[k + 1].span() else dflt.span())
--                            ^~~~~~~~~~~~~~~~~~
--
