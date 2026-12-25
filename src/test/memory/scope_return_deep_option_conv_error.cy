-- A `scope` function can not return a borrow behind another reference through an option conversion (N-42).
type H:
    xs []str
    next ?^H

fn pick(scope hr &^H) -> scope &str:
    q := &hr.next.?.xs[0]
    o := ?&str(q)
    return o.?

h := ^H{xs: {'b'}, next: ^H{xs: {'a'}, next: none}}
print(pick(&h).*)

--cytest: error
--CompileError: Cannot return a borrow of a place behind `o`. A `scope` function can only return borrows of places in `hr` or behind the reference that `hr` is or points to, because the caller checks only those. Return the reference (`^T`) instead.
--
--@MainPath():9:5:
--    return o.?
--    ^~~~~~~~~~
--
