-- A value capture loop holds an element without a reference of its own. A reorder of a longer list that shares the
-- buffer could move the element out of the slots that the loop marks, where a change would free it. So the reorder
-- panics.
type Box:
    n int

fn main():
    all := []^Box{^Box{n: 1}, ^Box{n: 2}, ^Box{n: 3}}
    short := all
    _ = short.pop()
    for short |x|:
        all.reverse()
        all[2] = ^Box{n: 100}
        print(x.n)

--cytest: panic
--panic: Cannot change `the order of the elements` while a call or a loop up the stack borrows `short`, which shares its memory, because the borrow would point to freed memory. Change it after that call or loop ends.
--
--[trace]
--@MainPath():12:9 main:
--        all.reverse()
--        ^
--@MainPath(): main
