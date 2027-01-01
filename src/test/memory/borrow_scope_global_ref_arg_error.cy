-- A reference that a global holds, lent to a `scope` call (`fstp(gp)` for `gp ^P`), is held in a hidden copy that ends
-- with the statement. A borrow into a list inside its target cannot be found again to mark, so a local cannot keep it.
-- A local copy of the reference can (`q := gp`), and so can the statement itself (N-241).
global gr [][]int = {}
type P:
    rows [][]int
global gp ^P = ^P{rows: {}}
fn fstp(scope t &P) -> scope &int:
    return &t.rows[0][1]
fn main():
    gr.append({3, 4})
    gp.rows = gr
    print(fstp(gp).*)
    r := fstp(gp)
    gr[0] = {}
    print(r.*)

--cytest: error
--CompileError: `gp` borrows into the elements of a list that cannot be found again after the statement, so the borrow cannot be checked while a local keeps it. Keep the list in a local first.
--
--@MainPath():14:15:
--    r := fstp(gp)
--              ^~
--
