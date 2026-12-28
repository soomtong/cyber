-- A literal holds a branch value beside a borrow of a list element (`Q{a: if (c) &k else &j, b: &rs[0][1]}`). The
-- case marks the element as well as what the branch borrows (N-175).
type V enum:
    case r &int
    case n int
type Q:
    a &int
    b &int
fn cond() -> bool:
    return true
global gr [][]int = {}
fn g(rs [][]int):
    k := 5
    j := 6
    switch V.r((Q{a: if (cond()) &k else &j, b: &rs[0][1]}).b):
        case .r |r|:
            gr[0] = {}
            print(r.*)
        else: pass
rs := [][]int{}
rs.append({1, 2})
gr = rs
g(rs)

--cytest: panic
--panic: Cannot change `gr[0]` while a local borrows `rs[0][1]`, which shares its memory, because the borrow would point to freed memory. Change it after the last use of that local.
--
--[trace]
--@MainPath():17:13 g:
--            gr[0] = {}
--            ^
--@MainPath():23:1 main:
--g(rs)
--^
