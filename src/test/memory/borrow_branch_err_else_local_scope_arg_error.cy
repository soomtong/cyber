-- The result side of `!else` read from a local of the program, lent to a `scope` call whose result a local keeps, is
-- refused: its payload cannot be read again for the mark (N-356, security review).
type It:
    ns []int
fn mk(n int) -> It:
    return It{ns: {n, n + 1, n + 2, n + 3, n + 4, n + 5, n + 6, n + 7}}
fn first(scope xs &[]It) -> scope &It:
    return &xs[0]
fn fl(scope xs &[]It, n int) -> scope !&[]It:
    if n > 5:
        return error.Big
    return xs
global ga []It = {}
global gb []It = {}
fn main():
    a := []It{mk(1), mk(2)}
    ga = a
    b := []It{mk(3)}
    gb = b
    n := 9
    r := fl(&b, n)
    v := &first(r !else &a).ns[0]
    ga[0] = mk(100)
    junk := []int{7777, 7777, 7777, 7777, 7777, 7777, 7777, 7777}
    print(v.*)

--cytest: error
--CompileError: `first(r !else &a)` borrows into the elements of a list that cannot be found again after the statement, so the borrow cannot be checked while a local keeps it. Keep the list in a local first.
--
--@MainPath():22:11:
--    v := &first(r !else &a).ns[0]
--          ^~~~~~~~~~~~~~~~~
--
