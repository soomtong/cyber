-- The elements of a slice given as `[&]T` are marked while the call runs. A borrow into an element in the callee
-- would otherwise see a write through a copy of the slice (N-230).
fn f(cs [&][]str, ys [][]str):
    t := &cs[0][0]
    ys.reverse()
    ys[1] = {'z'.repeat(40)}
    print(t.*)
fn main():
    xs := [][]str{{'a'.repeat(30)}, {'b'.repeat(30)}}
    f(xs, xs)

--cytest: panic
--panic: Cannot change `ys[1]` while a local borrows `cs[0][0]`, which shares its memory, because the borrow would point to freed memory. Change it after the last use of that local.
--
--[trace]
--@MainPath():6:5 f:
--    ys[1] = {'z'.repeat(40)}
--    ^
--@MainPath():10:5 main:
--    f(xs, xs)
--    ^
--@MainPath(): main
