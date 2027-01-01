-- A `scope` method call on a reference that a lambda captured (`r := p.fm()` in the lambda) marks the list that the
-- result borrows into, read from the captured variable after the statement (N-351).
global gr [][]int = {}
type P:
    rows [][]int
type H:
    r ^P
fn (scope &P) fm() -> scope &int:
    return &self.rows[0][1]
fn main():
    rs := [][]int{{1, 2}}
    gr = rs
    p := ^P{rows: rs}
    f := fn():
        r := p.fm()
        gr[0] = {}
        print(r.*)
    f()

--cytest: panic
--panic: Cannot change `gr[0]` while a local borrows `p`, which shares its memory, because the borrow would point to freed memory. Change it after the last use of that local.
--
--[trace]
--@MainPath():16:9 lambda:
--        gr[0] = {}
--        ^
--@MainPath():18:5 main:
--    f()
--    ^
--@MainPath(): main
