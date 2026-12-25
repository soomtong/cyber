-- Another pair of a multiple assignment that changes the place through another name comes before the mark.
type H:
    xs []int

h := ^H{xs: {1, 2}}
h2 := h
x := 1
var r &int = &x
r, h2.xs = &h.xs[0], {1, 2, 3}
print(r.*)

--cytest: error
--CompileError: `h.xs[0]` borrows a place behind a reference, but a later call or change in this statement could change the place before the local that keeps the borrow is checked. Take the borrow in a statement of its own, or after that call.
--
--@MainPath():9:12:
--r, h2.xs = &h.xs[0], {1, 2, 3}
--           ^~~~~~~~
--
