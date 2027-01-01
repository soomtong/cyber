-- A `switch` case that gives no value (`panic(...)`) after a case that borrows keeps the `_branch` field of the expression,
-- so a later branch expression (`w`) does not take it and the mark of the case that ran stays (N-220, security review).
global gx [][]str = {}
fn main():
    xs := [][]str{{'a'.concat('!')}, {'b'.concat('!')}}
    gx = xs
    d := 'd'.concat('!')
    k := 0
    o := switch k:
        case 0 => &xs[1][0]
        case 1 => panic('no')
        else => &d
    w := if (k == 5) 1 else 2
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
