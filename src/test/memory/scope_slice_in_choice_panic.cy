-- A `scope` method lends an element of a managed slice in the payload of a choice (N-174).
global gr [][]int = {}
type C enum:
    case rows [][]int
    case n int
type T:
    rows ?[][]int
    c C
    k int
fn (scope &T) kk() -> scope &int:
    return &self.k
fn (scope &T) snd() -> scope &int:
    switch self.c:
        case .rows |&r|: return &r.*[0][0]
        else: return &self.k
fn choice_bad(rs [][]int):
    t := T{rows: none, c: C.rows(rs), k: 0}
    s := t.snd()
    gr[0] = {}
    print(s.*)
rs := [][]int{}
rs.append({1, 2})
gr = rs
choice_bad(rs)

--cytest: panic
--panic: Cannot change `gr[0]` while a local borrows `t`, which shares its memory, because the borrow would point to freed memory. Change it after the last use of that local.
--
--[trace]
--@MainPath():19:5 choice_bad:
--    gr[0] = {}
--    ^
--@MainPath():24:1 main:
--choice_bad(rs)
--^
