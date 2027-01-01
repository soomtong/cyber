-- The fields of a literal run in the order that the type declares them: `n: clob()` written first still runs after
-- the branch of `r`, which `VN` declares first (N-362 review).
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
    gvnn(VN{n: clob(), r: if (k == 1) &xs[0].ns[0] else &d})

--cytest: error
--CompileError: `VN{n: clob(), r: if (k == 1) &xs[0].ns[0] else &d}` borrows into the elements of a list from a branch expression, but later code of the same argument, such as a later field of a literal, could change the place before the call gets the borrow. Compute that code in a statement before this one.
--
--@MainPath():21:10:
--    gvnn(VN{n: clob(), r: if (k == 1) &xs[0].ns[0] else &d})
--         ^~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~
--
