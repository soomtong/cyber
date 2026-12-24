-- Every branch of the result is a borrow from the `scope` parameter, whatever its order.
fn g(scope p &[]int, k int) -> scope &int:
    y := 1
    return if (k == 1) &p[0] else &y

a := []int{1, 2}
print(g(&a, 2).*)

--cytest: error
--CompileError: The returned borrow must point to what the `scope` parameter `p` borrows.
--
--@MainPath():4:5:
--    return if (k == 1) &p[0] else &y
--    ^~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~
--