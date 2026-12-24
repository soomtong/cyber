-- Like `scope_return_value_elem_error`, through the capture of a loop.
fn f(scope xs []int) -> scope &int:
    for xs |&x|:
        return x
    panic('no')

print(f({1, 2}).*)

--cytest: error
--CompileError: Cannot return a borrow through `x`. It can point to a place in `xs`, which is passed by value and ends with the call, or to a place behind another reference. Take a borrow as the `scope` parameter (`scope xs &T`), or return a value.
--
--@MainPath():4:9:
--        return x
--        ^~~~~~~~
--
