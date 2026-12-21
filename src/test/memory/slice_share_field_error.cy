-- A copy of a slice field shares its elements with the struct that holds it (N-61).
type H:
    n  int
    xs [][]str

fn f():
    h := H{n=1, xs={{'a'.repeat(30), 'b'}, {'c'}}}
    t := &h.xs[0][0]
    w := h.xs
    w[0] = {'z'}
    print(t.*)

f()

--cytest: error
--CompileError: Expected exclusive access. `w` shares its elements with `h`, and there is an active borrow to `h`.
--
--@MainPath():10:5:
--    w[0] = {'z'}
--    ^~~~~~~~~~~~
--
