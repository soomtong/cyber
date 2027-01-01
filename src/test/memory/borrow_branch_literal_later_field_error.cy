-- A branch that borrows into the elements of a list in a literal argument whose later field runs code (`VN{r: if (k
-- == 1) &xs[0].ns[0] else &d, n: clob()}`) is an error like a later argument (N-362).
type It:
    ns []int
fn mk(n int) -> It:
    return It{ns: {n, n + 1, n + 2, n + 3, n + 4, n + 5, n + 6, n + 7}}
global gx []It = {}
fn clob() -> int:
    gx[0] = mk(100)
    return 1
type VN:
    r &int
    n int
fn gvnn(v VN):
    print(v.r.* + v.n)
fn main():
    xs := []It{mk(1), mk(2)}
    gx = xs
    d := 5
    k := 1
    gvnn(VN{r: if (k == 1) &xs[0].ns[0] else &d, n: clob()})

--cytest: error
--CompileError: `VN{r: if (k == 1) &xs[0].ns[0] else &d, n: clob()}` borrows into the elements of a list from a branch expression, but later code of the same argument, such as a later field of a literal, could change the place before the call gets the borrow. Compute that code in a statement before this one.
--
--@MainPath():21:10:
--    gvnn(VN{r: if (k == 1) &xs[0].ns[0] else &d, n: clob()})
--         ^~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~
--
