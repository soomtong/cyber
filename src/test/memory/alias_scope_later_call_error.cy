-- A later call of the statement could change the place that a `scope` call borrows before the local that keeps the
-- result is marked (N-16).
type H:
    xs []str

fn grow(n ^H) -> int:
    n.xs = {'zz'}
    return 0

fn first_of(scope hr &^H) -> scope &str:
    return &hr.xs[0]

h := ^H{xs: {'a'.repeat(30)}}
h2 := h
r, k := first_of(&h), grow(h2)
print(r.len() + k)

--cytest: error
--CompileError: `h` borrows a place behind a reference, but a later call or change in this statement could change the place before the local that keeps the borrow is checked. Take the borrow in a statement of its own, or after that call.
--
--@MainPath():15:18:
--r, k := first_of(&h), grow(h2)
--                 ^~
--
