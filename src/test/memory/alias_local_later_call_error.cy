-- A later call of the statement could change the place before the local that keeps the borrow is marked.
type H:
    xs []int

fn grow(n ^H) -> int:
    for 0..100 |i|:
        n.xs << i
    return 0

h := ^H{xs: {1, 2}}
h2 := h
r, k := &h.xs[0], grow(h2)
print(r.* + k)

--cytest: error
--CompileError: `h.xs[0]` borrows a place behind a reference, but a later call or change in this statement could change the place before the local that keeps the borrow is checked. Take the borrow in a statement of its own, or after that call.
--
--@MainPath():12:9:
--r, k := &h.xs[0], grow(h2)
--        ^~~~~~~~
--
