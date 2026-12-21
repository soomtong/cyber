-- A range of a slice shares its elements: writing one through the range frees what a borrow of the slice points
-- into (N-61).
fn f():
    xs := [][]str{{'a'.repeat(30), 'b'}, {'c'}}
    t := &xs[0][0]
    v := xs[0..1]
    v[0] = {'z'}
    print(t.*)

f()

--cytest: error
--CompileError: Expected exclusive access. `v` shares its elements with `xs`, and there is an active borrow to `xs`.
--
--@MainPath():7:5:
--    v[0] = {'z'}
--    ^~~~~~~~~~~~
--
