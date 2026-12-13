-- A `scope` function can not return an element of a vector of borrows that holds a borrow behind another
-- reference (N-42).
type H:
    xs []str
    next ?^H

fn pick(scope hr &^H) -> scope &str:
    a := [2]&str{&hr.next.?.xs[0], &hr.xs[0]}
    return a[0]

h := ^H{xs={'b'}, next=^H{xs={'a'}, next=none}}
print(pick(&h).*)

--cytest: error
--CompileError: Can not return a borrow of a place behind `a`. A `scope` function returns borrows of places in `hr` or behind the reference that `hr` is or points to: the caller checks only those. Return the reference (`^T`) instead.
--
--@MainPath():9:5:
--    return a[0]
--    ^~~~~~~~~~~
--
