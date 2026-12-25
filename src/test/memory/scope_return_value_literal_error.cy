-- Like `scope_return_value_elem_error`, in a literal.
type P:
    p &int

type W:
    xs []int
    n int
    p &int

fn f(scope w W) -> scope P:
    return P{p: &w.xs[0]}

k := 5
print(f(W{xs: {1, 2}, n: 1, p: &k}).p.*)

--cytest: error
--CompileError: Cannot return a borrow through `w.xs`. It can point to a place in `w`, which is passed by value and ends with the call, or to a place behind another reference. Take a borrow as the `scope` parameter (`scope w &T`), or return a value.
--
--@MainPath():11:5:
--    return P{p: &w.xs[0]}
--    ^~~~~~~~~~~~~~~~~~~~~
--
