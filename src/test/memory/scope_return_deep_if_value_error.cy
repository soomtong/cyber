-- A `scope` function can not return a local that one side of an `if` expression gave a borrow behind another
-- reference (N-42).
type H:
    xs []str
    next ?^H

fn pick(scope hr &^H) -> scope &str:
    q := &hr.next.?.xs[0]
    y := if (q.len() > 0) q else &hr.xs[0]
    return y

h := ^H{xs: {'b'}, next: ^H{xs: {'a'}, next: none}}
print(pick(&h).*)

--cytest: error
--CompileError: Cannot return a borrow of a place behind `y`. A `scope` function can only return borrows of places in `hr` or behind the reference that `hr` is or points to, because the caller checks only those. Return the reference (`^T`) instead.
--
--@MainPath():10:5:
--    return y
--    ^~~~~~~~
--
