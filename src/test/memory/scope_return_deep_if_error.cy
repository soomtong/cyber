-- A branch of an `if` expression is checked like a returned borrow (N-12).
type H:
    xs []int
    next ?^H

fn pick(scope hr &^H, c bool) -> scope &int:
    return if (c) &hr.next.?.xs[0] else &hr.xs[0]

--cytest: error
--CompileError: Cannot return a borrow of a place behind `hr.next.?`. A `scope` function can only return borrows of places in `hr` or behind the reference that `hr` is or points to, because the caller checks only those. Return the reference (`^T`) instead.
--
--@MainPath():7:5:
--    return if (c) &hr.next.?.xs[0] else &hr.xs[0]
--    ^~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~
--
