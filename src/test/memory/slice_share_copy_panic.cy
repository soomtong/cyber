-- A copy of a slice shares its elements: writing one through the original frees what a borrow taken through the copy
-- points into (N-61, N-56).
fn f():
    xs := [][]str{{'a'.repeat(30), 'b'}, {'c'}}
    ys := xs
    t := &ys[0][0]
    xs[0] = {'z'}
    print(t.*)

f()

--cytest: panic
--panic: Cannot change `xs[0]` while a local borrows `ys[0][0]`, which shares its memory, because the borrow would point to freed memory. Change it after the last use of that local.
--
--[trace]
--@MainPath():7:5 f:
--    xs[0] = {'z'}
--    ^
--@MainPath():10:1 main:
--f()
--^
