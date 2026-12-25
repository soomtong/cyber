-- A borrow read out of a struct local that holds it (`b.p`) can not be returned either (N-16).
type H:
    xs []str
    next ?^H

type B:
    p &str

fn pick(scope hr &^H) -> scope &str:
    b := B{p: &hr.xs[0]}
    b.p = &hr.next.?.xs[0]
    return b.p

--cytest: error
--CompileError: Cannot return a borrow of a place behind `b`. A `scope` function can only return borrows of places in `hr` or behind the reference that `hr` is or points to, because the caller checks only those. Return the reference (`^T`) instead.
--
--@MainPath():12:5:
--    return b.p
--    ^~~~~~~~~~
--
