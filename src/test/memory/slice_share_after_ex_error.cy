-- A borrow of a slice can not be taken while another slice that shares its elements is borrowed exclusively (N-61).
fn f():
    xs := [][]str{{'a'.repeat(30), 'b'}, {'c'}}
    v := xs[0..1]
    r := &&v[0]
    t := &xs[0][0]
    r.* = {'z'}
    print(t.*)

f()

--cytest: error
--CompileError: Cannot borrow `xs`. It shares its elements with `v`, and there is an active exclusive borrow to `v`.
--
--@MainPath():6:11:
--    t := &xs[0][0]
--          ^~
--
