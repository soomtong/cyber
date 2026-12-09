-- A `scope` call runs before the arguments after it: one of them could free the place before the call that takes
-- the borrow runs (N-16).
type H:
    xs []str

fn grow(n ^H) -> int:
    n.xs = {'zz'}
    return 0

fn first_of(scope hr &^H) -> scope &str:
    return &hr.xs[0]

fn take(s &str, k int) -> int:
    return s.len() + k

h := ^H{xs={'a'.repeat(30)}}
h2 := h
print(take(first_of(&h), grow(h2)))

--cytest: error
--CompileError: An argument borrows `h` behind a reference, and a later argument of this call could change the place before this call gets the borrow. Compute that argument in a statement before this one.
--
--@MainPath():18:21:
--print(take(first_of(&h), grow(h2)))
--                    ^~
--
