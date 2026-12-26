-- A borrow that a loop capture gives to a local outside the loop keeps the marks of the loop (N-56).
fn main():
    xs := [][]str{{'a%{1}'.repeat(30)}, {'bb'}}
    v := xs
    var best ?&str = none
    for xs |&x|:
        if x.*[0].len() > 5:
            best = &x.*[0]
    v[0] = {'c'}
    print(best.?.*)

--cytest: panic
--panic: Cannot change `v[0]` while a local borrows `xs`, which shares its memory, because the borrow would point to freed memory. Change it after the last use of that local.
--
--[trace]
--@MainPath():9:5 main:
--    v[0] = {'c'}
--    ^
--@MainPath(): main
