-- A function that takes a range of a slice exclusively can replace its elements while a borrow of the slice is held
-- (N-61).
fn set0(es &&[][]str):
    es[0] = {'z'}

fn f():
    xs := [][]str{{'a'.repeat(30), 'b'}, {'c'}}
    t := &xs[0][0]
    v := xs[0..1]
    set0(&&v)
    print(t.*)

f()

--cytest: error
--CompileError: Expected exclusive access. `v` shares its elements with `xs`, and there is an active borrow to `xs`.
--
--@MainPath():10:10:
--    set0(&&v)
--         ^~~
--
