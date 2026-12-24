-- A `scope` function can not return a borrow of a place behind a reference other than the one that its `scope`
-- parameter is or points to: the caller would not check it (N-12).
type H:
    xs []int

type W:
    h ^H

fn first(scope w &W) -> scope &int:
    return &w.h.xs[0]

--cytest: error
--CompileError: Cannot return a borrow of a place behind `w.h`. A `scope` function can only return borrows of places in `w` or behind the reference that `w` is or points to, because the caller checks only those. Return the reference (`^T`) instead.
--
--@MainPath():10:5:
--    return &w.h.xs[0]
--    ^~~~~~~~~~~~~~~~~
--
