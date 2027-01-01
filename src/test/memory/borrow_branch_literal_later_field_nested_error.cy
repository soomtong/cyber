-- A later field of the outer literal runs code after a branch in a nested literal (`VV{v: V{r: if ...}, n:
-- clob()}`), an error; a field before the branch is fine (N-362).
type It:
    ns []int
fn mk(n int) -> It:
    return It{ns: {n, n + 1, n + 2, n + 3, n + 4, n + 5, n + 6, n + 7}}
global gx []It = {}
fn clob() -> int:
    gx[0] = mk(100)
    return 1
type V:
    r &int
type VV:
    v V
    n int
fn gvv(v VV):
    print(v.v.r.* + v.n)
type NV:
    n int
    r &int
fn gnv(v NV):
    print(v.r.* + v.n)
fn main():
    xs := []It{mk(1), mk(2)}
    gx = xs
    d := 5
    k := 1
    -- A field before the branch runs first, which is fine.
    gnv(NV{n: clob(), r: if (k == 1) &xs[0].ns[0] else &d})
    gvv(VV{v: V{r: if (k == 1) &xs[0].ns[0] else &d}, n: clob()})

--cytest: error
--CompileError: `VV{v: V{r: if (k == 1) &xs[0].ns[0] else &d}, n: clob()}` borrows into the elements of a list from a branch expression, but a later field of the literal could change the place before the call gets the borrow. Compute that field in a statement before this one.
--
--@MainPath():30:9:
--    gvv(VV{v: V{r: if (k == 1) &xs[0].ns[0] else &d}, n: clob()})
--        ^~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~
--
