-- A local that keeps the borrow of a `switch` expression or of `?else` reads again only the path of the branch that ran
-- (`sema_alias.BranchCond`, N-220): `xs[9]` of a case or a default that did not run is not read. The mark of the case
-- that ran still panics at a write.
global gx [][]str = {}
fn main():
    xs := [][]str{{'a'.concat('!')}, {'b'.concat('!')}}
    gx = xs
    d := 'd'.concat('!')
    for 0..3 |k|:
        i := if (k == 1) 9 else 0
        o := switch k:
            case 0, 2 => &xs[i][0]
            else => &d
        print(o.*)
        w := if (k == 1) ?&str(&d) else none
        p := w ?else &xs[i][0]
        print(p.*)
    i := 1
    o := switch i:
        case 0 => &d
        else => &xs[i][0]
    gx[1] = {'z'.concat('?')}
    print(o.*)

--cytest: panic
--panic: Cannot change `gx[1]` while a local borrows `xs[i][0]`, which shares its memory, because the borrow would point to freed memory. Change it after the last use of that local.
--
--[trace]
--@MainPath():22:5 main:
--    gx[1] = {'z'.concat('?')}
--    ^
--@MainPath(): main
