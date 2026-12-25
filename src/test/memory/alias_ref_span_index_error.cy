-- The mark of the call can not read the reference `h.es[i - 1].r` again.
type N:
    xs []str
type E:
    r ^N
type H:
    es []E
fn one(a &str):
    print(a.*)
h := ^H{es: {E{r: ^N{xs: {'a'}}}}}
i := 1
one(&h.es[i - 1].r.xs.span()[0])

--cytest: error
--CompileError: `h.es[i - 1].r.xs.span()[0]` borrows a place behind a reference that is read with a call, a computed index or a map key, so the borrow cannot be checked while it is used. Keep the reference in a local first (`n := ...`), then borrow through it.
--
--@MainPath():12:5:
--one(&h.es[i - 1].r.xs.span()[0])
--    ^~~~~~~~~~~~~~~~~~~~~~~~~~~
--