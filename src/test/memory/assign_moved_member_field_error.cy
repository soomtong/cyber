-- A moved member is a value, not a place in its local, so a write into it would be lost (N-261).
type R:
    n int
fn (&R) @deinit():
    pass
type W:
    a R

fn f(w W):
    (move w.a).n = 3

--cytest: error
--CompileError: Cannot assign to a field of a temporary value. Assign the value to a variable first.
--
--@MainPath():10:5:
--    (move w.a).n = 3
--    ^~~~~~~~~~
--
