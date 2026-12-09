-- The value of an `if` expression is made before the arguments after it, like a `scope` call: a later argument could
-- free the place that it borrows (N-16).
type H:
    xs []str

fn grow(n ^H) -> int:
    n.xs = {'zz'}
    return 0

fn take(s &str, k int) -> int:
    return s.len() + k

h := ^H{xs={'a'.repeat(30)}}
h2 := h
c := true
print(take(if (c) &h.xs[0] else &h.xs[0], grow(h2)))

--cytest: error
--CompileError: An argument borrows `h.xs[0]` behind a reference, and a later argument of this call could change the place before this call gets the borrow. Compute that argument in a statement before this one.
--
--@MainPath():16:19:
--print(take(if (c) &h.xs[0] else &h.xs[0], grow(h2)))
--                  ^~~~~~~~
--
