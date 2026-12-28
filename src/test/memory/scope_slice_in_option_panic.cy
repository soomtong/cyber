-- A `scope` method lends an element of a managed slice in an option field. The result marks the elements of the
-- payload, so a write through a copy panics (N-174).
global gr [][]int = {}
type T:
    rows ?[][]int
fn (scope &T) fst() -> scope &int:
    return &self.rows.?[0][1]
fn f(rs [][]int):
    t := T{rows: rs}
    r := t.fst()
    gr[0] = {}
    print(r.*)
rs := [][]int{}
rs.append({1, 2})
gr = rs
f(rs)

--cytest: panic
--panic: Cannot change `gr[0]` while a local borrows `t`, which shares its memory, because the borrow would point to freed memory. Change it after the last use of that local.
--
--[trace]
--@MainPath():11:5 f:
--    gr[0] = {}
--    ^
--@MainPath():16:1 main:
--f(rs)
--^
