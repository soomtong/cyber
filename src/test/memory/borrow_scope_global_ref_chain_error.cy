-- A global reference lent through an inner `scope` call (`first(id(gp))`) is judged by every call on the way, so an
-- outer call that returns into the elements of a list it holds is refused (N-352 review).
type P:
    n int
    rows [][]int

global gp ^P = ^P{n: 1, rows: {{1, 2}}}

fn id(scope t &P) -> scope &P:
    return t

fn first(scope t &P) -> scope &int:
    return &t.rows[0][0]

fn main():
    c := first(id(gp))
    gp.rows[0] = {}
    print(c.*)

--cytest: error
--CompileError: `id(gp)` borrows into the elements of a list that cannot be found again after the statement, so the borrow cannot be checked while a local keeps it. Keep the list in a local first.
--
--@MainPath():16:16:
--    c := first(id(gp))
--               ^~~~~~
--
