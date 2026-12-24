-- The result of a `scope` call borrows the elements of the list that its argument lends (N-172).
global gr [][]int = {}

fn new() -> [][]int:
    rs := [][]int{}
    rs.append({1, 2, 3})
    gr = rs
    return rs

fn pick(scope rs &[][]int) -> scope &int:
    return &rs[0][1]

fn f(rs [][]int):
    r := pick(&rs)
    gr[0] = {}
    print(r.*)

f(new())

--cytest: panic
--panic: Cannot change `gr[0]` while a local borrows `rs`, which shares its memory, because the borrow would point to freed memory. Change it after the last use of that local.
--
--[trace]
--@MainPath():15:5 f:
--    gr[0] = {}
--    ^
--@MainPath():18:1 main:
--f(new())
--^
