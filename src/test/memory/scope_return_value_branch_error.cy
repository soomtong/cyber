-- Like `scope_return_value_elem_error`, through a branch.
type W:
    xs []int
    n int
    p &int

fn f(scope w W) -> scope &int:
    return if (w.n > 0) &w.n else w.p

k := 5
print(f(W{xs: {1, 2}, n: 1, p: &k}).*)

--cytest: error
--CompileError: Cannot return a borrow through `w.n`. It can point to a place in `w`, which is passed by value and ends with the call, or to a place behind another reference. Take a borrow as the `scope` parameter (`scope w &T`), or return a value.
--
--@MainPath():8:5:
--    return if (w.n > 0) &w.n else w.p
--    ^~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~
--
