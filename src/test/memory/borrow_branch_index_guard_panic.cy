-- A local that keeps the borrow of an `if` expression marks only the path of the branch that ran: the index of the other
-- branch is not read again (`if (i < 1) &xs[i][0] else &d` with `i` 9, N-220). The mark of the branch that ran still
-- panics at a write.
global gx [][]str = {}
fn main():
    xs := [][]str{{'a'.concat('!')}, {'b'.concat('!')}}
    gx = xs
    d := 'd'.concat('!')
    for 0..3 |k|:
        i := if (k == 1) 9 else 0
        o := if (i < 1) &xs[i][0] else &d
        print(o.*)
    o := if (d.len() > 0) &xs[1][0] else &d
    gx[1] = {'z'.concat('?')}
    print(o.*)

--cytest: panic
--panic: Cannot change `gx[1]` while a local borrows `xs[1][0]`, which shares its memory, because the borrow would point to freed memory. Change it after the last use of that local.
--
--[trace]
--@MainPath():14:5 main:
--    gx[1] = {'z'.concat('?')}
--    ^
--@MainPath(): main
