-- The value that a `scope` function returns is checked like a value that a local keeps (N-172).
global gr [][]int = {}

fn new() -> [][]int:
    rs := [][]int{}
    rs.append({1, 2, 3})
    gr = rs
    return rs

type P:
    p &int
    k int

fn chg() -> int:
    gr[0] = {}
    return 1

fn mk(scope rs &[][]int) -> scope P:
    return P{p: &rs[0][1], k: chg()}

rs := new()
print(mk(&rs).p.*)

--cytest: error
--CompileError: `rs[0][1]` borrows into the elements of a list, which copies of the list share. A later call or change in this statement could replace the element before the borrow is checked. Take the borrow in a statement of its own, or after that call.
--
--@MainPath():19:17:
--    return P{p: &rs[0][1], k: chg()}
--                ^~~~~~~~~
--
