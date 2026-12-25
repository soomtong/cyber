-- A `scope` function can not return, from a `?else` default or the other side, a borrow that a `scope` call gives
-- through a reference other than the parameter's (N-16).
type H:
    xs []str
    next ?^H

fn (scope &H) opt() -> scope ?&str:
    return &self.xs[0]

fn pick(scope hr &^H) -> scope &str:
    return hr.next.?.opt() ?else &hr.xs[0]

h := ^H{xs: {'b'}, next: ^H{xs: {'a'}, next: none}}
print(pick(&h).*)

--cytest: error
--CompileError: Cannot return a borrow of a place behind `hr.next.?`. A `scope` function can only return borrows of places in `hr` or behind the reference that `hr` is or points to, because the caller checks only those. Return the reference (`^T`) instead.
--
--@MainPath():11:5:
--    return hr.next.?.opt() ?else &hr.xs[0]
--    ^~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~
--
