-- A place in the value of a branch expression whose branch borrows an element at a computed index cannot be kept in a
-- local either (N-319).
type It:
    ns []int
fn mk(n int) -> It:
    return It{ns: {n, n + 1}}
fn main():
    xs := [][]It{{mk(1)}, {mk(50)}}
    ys := xs
    k := 0
    v := &(if (k == 0) &ys[k + 0][0] else &ys[1][0]).ns[0]
    print(v.*)

--cytest: error
--CompileError: `&ys[k + 0][0]` borrows into the elements of a list in a branch that cannot be found again after the statement (a computed index or a call), so the borrow cannot be checked while a local keeps it. Compute the index or the list in a statement before this one.
--
--@MainPath():11:24:
--    v := &(if (k == 0) &ys[k + 0][0] else &ys[1][0]).ns[0]
--                       ^~~~~~~~~~~~~
--
