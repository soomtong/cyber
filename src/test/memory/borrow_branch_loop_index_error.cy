-- A loop over a value in a branch that borrows an element of an inner list at a computed index cannot be checked
-- while it runs (N-320).
type It:
    ns []int
fn mk(n int) -> It:
    return It{ns: {n, n + 1}}
fn main():
    xs := [][]It{{mk(1)}, {mk(50)}}
    ys := xs
    k := 0
    for (if (k == 0) &ys[k + 0][0] else &ys[1][0]).ns |&v|:
        print(v.*)

--cytest: error
--CompileError: `&ys[k + 0][0]` borrows into the elements of a list in a branch that cannot be found again after the statement (a computed index or a call), so the borrow cannot be checked while a local keeps it. Compute the index or the list in a statement before this one.
--
--@MainPath():11:22:
--    for (if (k == 0) &ys[k + 0][0] else &ys[1][0]).ns |&v|:
--                     ^~~~~~~~~~~~~
--
