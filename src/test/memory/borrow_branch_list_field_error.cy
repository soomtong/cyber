-- A list reached from the value of a branch expression (`(if ...).p`) is not marked on each branch, so a local cannot
-- keep a borrow of its elements (N-320).
type It:
    ns []int
type WL:
    p &[]It
fn mk(n int) -> It:
    return It{ns: {n, n + 1}}
fn main():
    xs := [][]It{{mk(1)}, {mk(50)}}
    ys := xs
    k := 0
    v := &(if (k == 0) WL{p: &ys[0]} else WL{p: &ys[1]}).p[0].ns[0]
    print(v.*)

--cytest: error
--CompileError: `(if (k == 0) WL{p: &ys[0]} else WL{p: &ys[1]}).p[0].ns[0]` borrows into the elements of a list that a branch expression gives, so the borrow cannot be checked while a local keeps it. Keep the value of the branch expression in a local first.
--
--@MainPath():13:10:
--    v := &(if (k == 0) WL{p: &ys[0]} else WL{p: &ys[1]}).p[0].ns[0]
--         ^~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~
--
