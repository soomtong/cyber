-- A borrow that a loop gave in an earlier turn is still marked in the next one (N-56).
fn main():
    xs := [][]str{{'a%{1}'}, {'b%{1}'}}
    v := xs
    var best ?&str = none
    for 0..3 |i|:
        if i < 2:
            best = &xs[1][0]
        if i == 2:
            v[1] = {'d'}
    print(best.?.*)

--cytest: panic
--panic: Cannot change `v[1]` while a local borrows `xs[1][0]`, which shares its memory, because the borrow would point to freed memory. Change it after the last use of that local.
--
--[trace]
--@MainPath():10:13 main:
--            v[1] = {'d'}
--            ^
--@MainPath(): main
