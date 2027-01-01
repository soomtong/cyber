-- A `scope` method call on a reference in a field of a struct that a lambda captured (`r := hd.r.fm()` in the
-- lambda) marks the list that the result borrows into (N-351 review).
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
    f := fn():
        r := hd.r.fm()
        gr[0] = {}
        print(r.*)
    f()

--cytest: panic
--panic: Cannot change `gr[0]` while a local borrows `hd.r`, which shares its memory, because the borrow would point to freed memory. Change it after the last use of that local.
--
--[trace]
--@MainPath():16:9 lambda:
--        gr[0] = {}
--        ^
--@MainPath():18:5 main:
--    f()
--    ^
--@MainPath(): main
