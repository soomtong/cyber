-- The result of a `scope` call on a reference that a global holds, passed straight to a call (`h(1, gp.fm())` for
-- `gp ^P`), marks the lists behind the reference while the call runs. The hidden copy of the reference lives that long
-- (N-347).
global gr [][]int = {}
type P:
    rows [][]int
global gp ^P = ^P{rows: {}}
fn h(a int, r &int):
    gr[0] = {}
    print(r.*)
fn (scope &P) fm() -> scope &int:
    return &self.rows[0][1]
fn main():
    gr = [][]int{{1, 2}}
    gp.rows = gr
    h(1, gp.fm())

--cytest: panic
--panic: Cannot change `gr[0]` while a call or a loop up the stack borrows `gp.fm()`, which shares its memory, because the borrow would point to freed memory. Change it after that call or loop ends.
--
--[trace]
--@MainPath():9:5 h:
--    gr[0] = {}
--    ^
--@MainPath():16:5 main:
--    h(1, gp.fm())
--    ^
--@MainPath(): main
