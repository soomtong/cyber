-- A loop over the result of a `scope` call marks the elements of the list that its argument lends (N-172).
global gr [][]int = {}

fn new() -> [][]int:
    rs := [][]int{}
    rs.append({1, 2, 3})
    gr = rs
    return rs

fn items(scope rs &[][]int) -> scope [&]int:
    return rs[0].span()

fn f(rs [][]int):
    for items(&rs) |x|:
        gr[0] = {}
        print(x)

f(new())

--cytest: panic
--panic: Cannot change `gr[0]` while a call or a loop up the stack borrows `rs`, which shares its memory, because the borrow would point to freed memory. Change it after that call or loop ends.
--
--[trace]
--@MainPath():15:9 f:
--        gr[0] = {}
--        ^
--@MainPath():18:1 main:
--f(new())
--^
