-- A returned local that borrows from one of two owners borrows from both.
fn g(scope p &[]int, k int) -> scope &int:
    y := 1
    r := if (k == 1) &y else &p[0]
    return r

a := []int{1, 2}
print(g(&a, 2).*)

--cytest: error
--CompileError: The returned borrow must point to what the `scope` parameter `p` borrows.
--
--@MainPath():5:5:
--    return r
--    ^~~~~~~~
--