-- An exclusive borrow that a `scope` call returns, passed straight to a call (`h(1, t.fm())` for `r &&int`), marks
-- the lists that the call lends while the call runs (N-345).
global gr [][]int = {}
type P:
    rows [][]int
fn h(a int, r &&int):
    gr[0] = {}
    r.* = 5
    print(r.*)
fn (scope &&P) fm() -> scope &&int:
    return &&self.rows[0][1]
fn main():
    rs := [][]int{{1, 2}}
    gr = rs
    t := P{rows: rs}
    h(1, t.fm())

--cytest: panic
--panic: Cannot change `gr[0]` while a call or a loop up the stack borrows `t.fm()`, which shares its memory, because the borrow would point to freed memory. Change it after that call or loop ends.
--
--[trace]
--@MainPath():7:5 h:
--    gr[0] = {}
--    ^
--@MainPath():16:5 main:
--    h(1, t.fm())
--    ^
--@MainPath(): main
