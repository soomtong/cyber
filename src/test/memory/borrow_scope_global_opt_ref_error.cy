-- A reference in an optional global (`gp ?^P`) lent to a `scope` call is held in a hidden copy as a plain `^P` global
-- is, so a local cannot keep a borrow into a list behind it (N-348).
global gr [][]int = {}
type P:
    rows [][]int
global gp ?^P = none
fn fstp(scope t &P) -> scope &int:
    return &t.rows[0][1]
fn main():
    gr.append({3, 4})
    gp = ^P{rows: gr}
    r := fstp(gp.?)
    gr[0] = {}
    print(r.*)

--cytest: error
--CompileError: `gp.?` borrows into the elements of a list that cannot be found again after the statement, so the borrow cannot be checked while a local keeps it. Keep the list in a local first.
--
--@MainPath():12:15:
--    r := fstp(gp.?)
--              ^~~~
--
