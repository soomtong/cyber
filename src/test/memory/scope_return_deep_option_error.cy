-- An optional local that holds a borrow behind another reference (`o.?`) can not be returned either (N-16).
type H:
    xs []str
    next ?^H

fn (scope &H) opt() -> scope ?&str:
    return &self.xs[0]

fn pick(scope hr &^H) -> scope &str:
    o := hr.next.?.opt()
    return o.?

--cytest: error
--CompileError: Can not return a borrow of a place behind `o`. A `scope` function returns borrows of places in `hr` or behind the reference that `hr` is or points to: the caller checks only those. Return the reference (`^T`) instead.
--
--@MainPath():11:5:
--    return o.?
--    ^~~~~~~~~~
--
