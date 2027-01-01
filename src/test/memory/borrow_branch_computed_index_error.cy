-- A local cannot keep a borrow that a branch takes of an element at a computed index: the index of the branch that did
-- not run is not known, so the element cannot be marked (N-319).
type It:
    ns []int
fn mk(n int) -> It:
    return It{ns: {n, n + 1}}
fn main():
    xs := [][]It{{mk(1)}, {mk(50)}}
    ys := xs
    k := 0
    v := if (k == 0) &ys[k + 0][0].ns[0] else &ys[1][0].ns[0]
    print(v.*)

--cytest: error
--CompileError: `&ys[k + 0][0].ns[0]` borrows into the elements of a list in a branch that cannot be found again after the statement (a computed index or a call), so the borrow cannot be checked while a local keeps it. Compute the index or the list in a statement before this one.
--
--@MainPath():11:22:
--    v := if (k == 0) &ys[k + 0][0].ns[0] else &ys[1][0].ns[0]
--                     ^~~~~~~~~~~~~~~~~~~
--
