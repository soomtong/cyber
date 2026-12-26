-- A reorder of a longer list that shares the buffer could move the element that a local borrows into out of the slots
-- that the local marks. A write there would then free it. So the reorder panics.
fn main():
    all := [][]str{{'a'}, {'b'}, {'c'}}
    xs := all
    _ = xs.pop()
    t := &xs[0][0]
    all.reverse()
    all[2] = {'z'}
    print(t.*)

--cytest: panic
--panic: Cannot change `the order of the elements` while a local borrows `xs[0][0]`, which shares its memory, because the borrow would point to freed memory. Change it after the last use of that local.
--
--[trace]
--@MainPath():8:5 main:
--    all.reverse()
--    ^
--@MainPath(): main
