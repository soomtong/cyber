-- The path to a place that a local borrows is read again after the statement, so it can not have an index or a call.
type H:
    xs []int

hs := []^H{^H{xs: {1}}}
r := &hs[0].xs[0]
print(r.*)

--cytest: error
--CompileError: `hs[0].xs[0]` borrows a place behind a reference that is read with a call or an index, and a local keeps the borrow. Keep the reference in a local first (`n := ...`), then borrow through it.
--
--@MainPath():6:6:
--r := &hs[0].xs[0]
--     ^~~~~~~~~~~~
--
