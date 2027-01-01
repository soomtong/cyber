-- A `scope` method call on a reference in a field of a local (`r := hd.r.fm()`) marks the list that the result borrows
-- into, read from `hd.r` after the statement (N-350).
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
    hd := H{r: ^P{rows: rs}}
    r := hd.r.fm()
    gr[0] = {}
    print(r.*)

--cytest: panic
--panic: Cannot change `gr[0]` while a local borrows `hd.r`, which shares its memory, because the borrow would point to freed memory. Change it after the last use of that local.
--
--[trace]
--@MainPath():15:5 main:
--    gr[0] = {}
--    ^
--@MainPath(): main
