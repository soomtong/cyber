-- A borrow that a `scope` call returns, passed straight to another call (`h(1, t.fm())`), marks the buffers of the
-- lists that the `scope` call lends while the call runs, as a local that keeps it does. Changing the element through a
-- copy in the callee panics (N-241).
global gr [][]int = {}
type P:
    rows [][]int
fn h(a int, r &int):
    gr[0] = {}
    print(r.*)
fn (scope &P) fm() -> scope &int:
    return &self.rows[0][1]
fn id(scope r &int) -> scope &int:
    return r
fn hn(a &int, os [][]int):
    os[0] = {}
    print(a.*)
fn main():
    rs := [][]int{{1, 2}}
    gr = rs
    t := P{rows: rs}
    -- Another list of the same type changes freely.
    hn(id(t.fm()), [][]int{{3}})
    h(1, &t.fm().*)

--cytest: panic
--panic: Cannot change `gr[0]` while a call or a loop up the stack borrows `t.fm().*`, which shares its memory, because the borrow would point to freed memory. Change it after that call or loop ends.
--
--[trace]
--@MainPath():8:5 h:
--    gr[0] = {}
--    ^
--@MainPath():23:5 main:
--    h(1, &t.fm().*)
--    ^
--@MainPath(): main
