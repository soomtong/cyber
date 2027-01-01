-- A local can keep a span that a branch gives as it is only when the lists that hold the span's list can be found
-- again: the owner of `cube[k + 1][0]` is at a computed index (N-329).
type It:
    ns []int
fn mk(n int) -> It:
    return It{ns: {n, n + 1}}
fn main():
    cube := [][][]It{{{mk(4)}}, {{mk(5)}}}
    k := 0
    s1 := if (k == 0) cube[k + 1].span() else cube[0].span()
    print(s1[0][0].ns[0])
    s2 := if (k == 0) cube[k + 1][0].span() else cube[0][0].span()
    print(s2[0].ns[0])

--cytest: error
--CompileError: `cube[k + 1][0].span()` borrows into the elements of a list in a branch that cannot be found again after the statement (a computed index or a call), so the borrow cannot be checked while a local keeps it. Compute the index or the list in a statement before this one.
--
--@MainPath():12:23:
--    s2 := if (k == 0) cube[k + 1][0].span() else cube[0][0].span()
--                      ^~~~~~~~~~~~~~~~~~~~~
--
