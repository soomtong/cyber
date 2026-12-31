-- A list that a `scope` call returns cannot be found again after the statement, so a local cannot keep a borrow of its
-- elements (N-321). A local that keeps the list itself marks its elements.
type It:
    ns []int
fn mk(n int) -> It:
    return It{ns: {n, n + 1}}
fn firstl(scope a &[][]It) -> scope &[]It:
    return &a[0]
fn main():
    xs := [][]It{{mk(1)}, {mk(50)}}
    ys := xs
    v := &firstl(&ys)[0].ns[0]
    print(v.*)

--cytest: error
--CompileError: `firstl(&ys)[0].ns[0]` borrows into the elements of a list that cannot be found again after the statement, so the borrow cannot be checked while a local keeps it. Keep the list in a local first.
--
--@MainPath():12:10:
--    v := &firstl(&ys)[0].ns[0]
--         ^~~~~~~~~~~~~~~~~~~~~
--
