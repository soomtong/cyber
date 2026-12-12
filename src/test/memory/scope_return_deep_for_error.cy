-- The capture of a loop over a place behind another reference, and a copy of it, can not be returned (N-16).
type H:
    xs []str
    next ?^H

fn pick(scope hr &^H) -> scope &str:
    for hr.next.?.xs |&x|:
        y := x
        return y
    return &hr.xs[0]

--cytest: error
--CompileError: Can not return a borrow of a place behind `y`. A `scope` function returns borrows of places in `hr` or behind the reference that `hr` is or points to: the caller checks only those. Return the reference (`^T`) instead.
--
--@MainPath():9:9:
--        return y
--        ^~~~~~~~
--
