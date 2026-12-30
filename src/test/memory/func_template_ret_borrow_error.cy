type P:
    xs []int
fn first[X Any](scope p &P) -> scope &int:
    return &p.xs[0]
p := P{xs: {1, 2, 3}}
r := first[int](&p)
p.xs = {4, 5, 6, 7}
print(r.*)

--cytest: error
--CompileError: This needs exclusive access to `p`, but another borrow of it is alive.
--
--@MainPath():7:1:
--p.xs = {4, 5, 6, 7}
--^~~~~~~~~~~~~~~~~~~
--
