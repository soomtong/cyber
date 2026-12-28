-- A literal that the `switch` reads borrows an element of a list (`V.r(&rs[0][1])`). The case marks the elements, so a
-- write through a copy (`gr[0] = {}`) panics (N-175).
global gr [][]int = {}
type V enum:
    case r &int
    case n int
type HP:
    s [&]int
fn g(rs [][]int):
    switch V.r(&rs[0][1]):
        case .r |r|:
            print(r.*)
        else: pass
    for HP{s: rs[0].span()}.s |x|:
        print(x)
    switch V.r(&rs[0][1]):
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
--@MainPath():18:13 g:
--            gr[0] = {}
--            ^
--@MainPath():24:1 main:
--g(rs)
--^
