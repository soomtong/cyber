-- A local can not keep a borrow that a `scope` call returns through an element that is a reference: the element is
-- read with an index, which can not be read again to check the place (N-16).
type H:
    xs []str

fn first(scope hr &^H) -> scope &str:
    return &hr.xs[0]

hs := [](^H){^H{xs: {'a'.repeat(30)}}}
r := first(&hs[0])
print(r.len())

--cytest: error
--CompileError: `hs[0]` borrows a place behind a reference that is read with a call or an index, and a local keeps the borrow. Keep the reference in a local first (`n := ...`), then borrow through it.
--
--@MainPath():10:12:
--r := first(&hs[0])
--           ^~~~~~
--
