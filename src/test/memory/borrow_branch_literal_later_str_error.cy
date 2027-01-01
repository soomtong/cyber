-- A later field that converts a value to a `str` runs its `text()`, which can change the list that the branch borrowed
-- into (`s: str(cl)`), so it counts as later code (N-362 review).
type It:
    ns []int
fn mk(n int) -> It:
    return It{ns: {n, n + 1, n + 2, n + 3, n + 4, n + 5, n + 6, n + 7}}
global gx []It = {}
type Cl:
    with Display
    n int
fn (&Cl) text() -> str:
    gx[0] = mk(100)
    return 'cl'
type VS:
    r &int
    s str
fn gvs(v VS):
    print(v.r.*)
fn main():
    xs := []It{mk(1), mk(2)}
    gx = xs
    d := 5
    k := 1
    cl := Cl{n: 1}
    gvs(VS{r: if (k == 1) &xs[0].ns[0] else &d, s: str(cl)})

--cytest: error
--CompileError: `VS{r: if (k == 1) &xs[0].ns[0] else &d, s: str(cl)}` borrows into the elements of a list from a branch expression, but later code of the same argument, such as a later field of a literal, could change the place before the call gets the borrow. Compute that code in a statement before this one.
--
--@MainPath():25:9:
--    gvs(VS{r: if (k == 1) &xs[0].ns[0] else &d, s: str(cl)})
--        ^~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~
--
