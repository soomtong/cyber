-- A `scope` function can not return a borrow read through a borrow of a local that holds a borrow behind
-- another reference (N-42).
type H:
    xs []str
    next ?^H

fn pick(scope hr &^H) -> scope &str:
    q := &hr.next.?.xs[0]
    pp := &q
    return pp.*

h := ^H{xs: {'b'}, next: ^H{xs: {'a'}, next: none}}
print(pick(&h).*)

--cytest: error
--CompileError: Cannot return a borrow of a place behind `pp`. A `scope` function can only return borrows of places in `hr` or behind the reference that `hr` is or points to, because the caller checks only those. Return the reference (`^T`) instead.
--
--@MainPath():10:5:
--    return pp.*
--    ^~~~~~~~~~~
--
