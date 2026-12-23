-- A later argument of the `scope` call that returns the borrow could replace the element (N-172).
global gr [][]int = {}

fn new() -> [][]int:
    rs := [][]int{}
    rs.append({1, 2, 3})
    gr = rs
    return rs

fn chg() -> int:
    gr[0] = {}
    return 1

fn two(scope p &int, k int) -> scope &int:
    return p

fn f(rs [][]int):
    r := two(&rs[0][1], chg())
    print(r.*)

f(new())

--cytest: error
--CompileError: `rs[0][1]` borrows into the elements of a list, which copies of the list share, and a later call or change of this statement could replace the element before the borrow is checked. Take the borrow in a statement of its own, or after that call.
--
--@MainPath():18:14:
--    r := two(&rs[0][1], chg())
--             ^~~~~~~~~
--
