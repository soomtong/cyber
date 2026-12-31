-- A list that a `scope` call returns as the argument of another call cannot be found again after the statement either
-- (N-321).
type It:
    ns []int
fn mk(n int) -> It:
    return It{ns: {n, n + 1}}
fn firstl(scope a &[][]It) -> scope &[]It:
    return &a[0]
fn pick(scope a &It) -> scope &int:
    return &a.ns[0]
fn main():
    xs := [][]It{{mk(1)}, {mk(50)}}
    ys := xs
    v := pick(&firstl(&ys)[0])
    print(v.*)

--cytest: error
--CompileError: `firstl(&ys)[0]` borrows into the elements of a list that cannot be found again after the statement, so the borrow cannot be checked while a local keeps it. Keep the list in a local first.
--
--@MainPath():14:15:
--    v := pick(&firstl(&ys)[0])
--              ^~~~~~~~~~~~~~~
--
