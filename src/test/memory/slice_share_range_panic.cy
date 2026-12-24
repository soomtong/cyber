-- A range of a slice shares its elements: writing one through the range frees what a local borrow taken through the
-- slice points into (N-61).
fn f():
    xs := [][]str{{'a'.repeat(30), 'b'}, {'c'}}
    t := &xs[0][0]
    v := xs[0..1]
    v[0] = {'z'}
    print(t.*)

f()

--cytest: panic
--panic: Cannot change `v[0]` while a local borrows `xs[0][0]`, which shares its memory, because the borrow would point to freed memory. Change it after the last use of that local.
--
--[trace]
--@MainPath():7:5 f:
--    v[0] = {'z'}
--    ^
--@MainPath():10:1 main:
--f()
--^
