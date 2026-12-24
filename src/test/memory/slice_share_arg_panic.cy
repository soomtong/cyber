-- A function that gets a copy of the slice can replace its elements while the caller keeps a borrow into one (N-56).
fn set0(es [][]str):
    es[0] = {'z'}

fn f():
    xs := [][]str{{'a'.repeat(30), 'b'}, {'c'}}
    t := &xs[0][0]
    set0(xs)
    print(t.*)

f()

--cytest: panic
--panic: Cannot change `es[0]` while a local borrows `xs[0][0]`, which shares its memory, because the borrow would point to freed memory. Change it after the last use of that local.
--
--[trace]
--@MainPath():3:5 set0:
--    es[0] = {'z'}
--    ^
--@MainPath():8:5 f:
--    set0(xs)
--    ^
--@MainPath():11:1 main:
--f()
--^
