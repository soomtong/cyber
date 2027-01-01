-- A span of a list inside an element that a `scope` call returns, passed straight to a call (`hs(t.fs())`), marks the
-- lists around that list while the call runs. A write through the span itself still works (N-241).
global gr [][]int = {}
type P:
    rows [][]int
fn hw(r [&]int):
    r[0] = 9
fn hs(r [&]int):
    gr[0] = {}
    print(r[0])
fn (scope &P) fs() -> scope [&]int:
    return self.rows[0].span()
fn main():
    rs := [][]int{{1, 2}}
    gr = rs
    t := P{rows: rs}
    hw(t.fs())
    print(rs[0][0])
    hs(t.fs())

--cytest: panic
--panic: Cannot change `gr[0]` while a call or a loop up the stack borrows `t.fs()`, which shares its memory, because the borrow would point to freed memory. Change it after that call or loop ends.
--
--[trace]
--@MainPath():9:5 hs:
--    gr[0] = {}
--    ^
--@MainPath():19:5 main:
--    hs(t.fs())
--    ^
--@MainPath(): main
