-- A `scope` call lent a global reference that can return a borrow into the elements of a list it holds, also through
-- another call (`via` calls `el`), is still refused for a local, since the list cannot be found again (N-352, N-241).
type P:
    n int
    rows [][]int

global gp ^P = ^P{n: 1, rows: {{1, 2}}}

fn el(scope t &P) -> scope &int:
    return &t.rows[0][0]

fn via(scope t &P) -> scope &int:
    return el(t)

fn main():
    c := via(gp)
    gp.rows[0] = {}
    print(c.*)

--cytest: error
--CompileError: `gp` borrows into the elements of a list that cannot be found again after the statement, so the borrow cannot be checked while a local keeps it. Keep the list in a local first.
--
--@MainPath():16:14:
--    c := via(gp)
--             ^~
--
