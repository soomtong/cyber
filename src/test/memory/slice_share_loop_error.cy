-- A slice declared before a loop that starts to share the elements of another one in the loop would share them
-- when the next iteration writes through it (N-61).
fn f():
    xs := [][]str{{'a'.repeat(30), 'b'}, {'c'}}
    t := &xs[0][0]
    v := [][]str{{'k'}}
    for 0..2 |i|:
        v[0] = {'z'}
        v = xs[0..1]
    print(t.*)

f()

--cytest: error
--CompileError: `v` starts to share the elements of another slice in this loop, and the loop uses `v` again: the next iteration could change an element before the checker sees the sharing. Declare `v` in the loop, or move the value in (`v = move ys`).
--
--@MainPath():9:13:
--        v = xs[0..1]
--            ^~~~~~~~
--
