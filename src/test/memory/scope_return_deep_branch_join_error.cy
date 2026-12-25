-- A local that holds a borrow behind another reference keeps it where the blocks join, when a branch gives it a
-- borrow behind the `scope` parameter (N-42).
type H:
    xs []str
    next ?^H

fn pick(scope hr &^H) -> scope &str:
    p := &hr.xs[0]
    var y &str = &hr.next.?.xs[0]
    if hr.xs.len() > 5:
        y = p
    return y

h := ^H{xs: {'b'}, next: ^H{xs: {'a'}, next: none}}
print(pick(&h).*)

--cytest: error
--CompileError: Cannot return a borrow of a place behind `y`. A `scope` function can only return borrows of places in `hr` or behind the reference that `hr` is or points to, because the caller checks only those. Return the reference (`^T`) instead.
--
--@MainPath():12:5:
--    return y
--    ^~~~~~~~
--
