-- A copy of a slice shares its elements: writing one through the original frees what a borrow of the copy points
-- into (N-61, N-56).
fn f():
    xs := [][]str{{'a'.repeat(30), 'b'}, {'c'}}
    ys := xs
    t := &ys[0][0]
    xs[0] = {'z'}
    print(t.*)

f()

--cytest: error
--CompileError: Expected exclusive access. `xs` shares its elements with `ys`, and there is an active borrow to `ys`.
--
--@MainPath():7:5:
--    xs[0] = {'z'}
--    ^~~~~~~~~~~~~
--
