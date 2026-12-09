-- A local that holds such a borrow can not be returned either (N-12).
type H:
    xs []int
    next ?^H

fn second(scope hr &^H) -> scope &int:
    r := &hr.next.?.xs[0]
    return r

--cytest: error
--CompileError: Can not return a borrow of a place behind `r`. A `scope` function returns borrows of places in `hr` or behind the reference that `hr` is or points to: the caller checks only those. Return the reference (`^T`) instead.
--
--@MainPath():8:5:
--    return r
--    ^~~~~~~~
--
