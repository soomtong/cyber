-- A borrow that is read out of the result of a `scope` call (N-172).
global gr [][]int = {}

fn new() -> [][]int:
    rs := [][]int{}
    rs.append({1, 2, 3})
    gr = rs
    return rs

type P:
    p &int

fn mk(scope rs &[][]int) -> scope P:
    return P{p: &rs[0][1]}

fn f(rs [][]int):
    r := mk(&rs).p
    gr[0] = {}
    print(r.*)

f(new())

--cytest: panic
--panic: Cannot change `gr[0]` while a local borrows `rs`, which shares its memory, because the borrow would point to freed memory. Change it after the last use of that local.
--
--[trace]
--@MainPath():18:5 f:
--    gr[0] = {}
--    ^
--@MainPath():21:1 main:
--f(new())
--^
