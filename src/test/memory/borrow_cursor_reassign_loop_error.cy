-- A borrow cursor that walks into the elements of a list it reaches (`cur = &cur.kids[0]` in a loop) is an error:
-- the mark would read the list through the new value of `cur` (N-364).
type N:
    ns []int
    kids []N
fn mkn(n int) -> N:
    return N{ns: {n, n + 1, n + 2, n + 3, n + 4, n + 5, n + 6, n + 7}, kids: {}}
fn mkp(n int) -> N:
    return N{ns: {n, n + 1, n + 2, n + 3, n + 4, n + 5, n + 6, n + 7}, kids: {mkn(n + 10), mkn(n + 20)}}
fn firstn(scope xs &[]N) -> scope &N:
    return &xs[0]
fn kid(scope n &N) -> scope &N:
    return &n.kids[0]
global gk []N = {}
fn mkq(n int) -> N:
    return N{ns: {n, n + 1, n + 2, n + 3, n + 4, n + 5, n + 6, n + 7}, kids: {mkp(n + 30), mkp(n + 40)}}
fn main():
    root := mkq(1)
    gk = root.kids
    var cur &N = &root
    i := 0
    while i < 2:
        cur = &cur.kids[0]
        i += 1
    gk[0] = mkn(100)
    junk := []int{7777, 7777, 7777, 7777, 7777, 7777, 7777, 7777}
    junk2 := []N{mkn(7777), mkn(7777)}
    print(cur.ns[0])

--cytest: error
--CompileError: `cur` is set to a borrow into the elements of a list that it reaches itself, so the list cannot be checked after the statement. Keep the cursor as a reference (`^T`) or an index.
--
--@MainPath():23:15:
--        cur = &cur.kids[0]
--              ^~~~~~~~~~~~
--
