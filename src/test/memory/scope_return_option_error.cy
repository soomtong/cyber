-- `?&T` is checked like `&T`.
fn g(scope p &[]int, k int) -> scope ?&int:
    y := 1
    return &y

a := []int{1, 2}
print(g(&a, 2).?.*)

--cytest: error
--CompileError: The returned borrow must point to what the `scope` parameter `p` borrows.
--
--@MainPath():4:5:
--    return &y
--    ^~~~~~~~~
--