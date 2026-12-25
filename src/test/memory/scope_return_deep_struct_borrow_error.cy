-- A `scope` function can not return a borrow read through a borrow of a container that holds a borrow behind
-- another reference (N-42).
type H:
    xs []str
    next ?^H

type B:
    p &str

fn pick(scope hr &^H) -> scope &str:
    b := B{p: &hr.next.?.xs[0]}
    bb := &b
    return bb.p

h := ^H{xs: {'b'}, next: ^H{xs: {'a'}, next: none}}
print(pick(&h).*)

--cytest: error
--CompileError: Cannot return a borrow of a place behind `bb`. A `scope` function can only return borrows of places in `hr` or behind the reference that `hr` is or points to, because the caller checks only those. Return the reference (`^T`) instead.
--
--@MainPath():13:5:
--    return bb.p
--    ^~~~~~~~~~~
--
