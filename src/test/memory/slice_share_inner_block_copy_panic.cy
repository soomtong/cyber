-- A borrow that an inner block copies from a local of that block to a local outside it keeps its marks (N-56).
fn main():
    xs := [][]str{{'a%{1}'.repeat(30)}, {'b'}}
    v := xs
    var best ?&str = none
    if xs.len() > 1:
        r := &xs[0][0]
        best = r
    v[0] = {'c'}
    print(best.?.*)

--cytest: panic
--panic: Cannot change `v[0]` while a local borrows `xs[0][0]`, which shares its memory, because the borrow would point to freed memory. Change it after the last use of that local.
--
--[trace]
--@MainPath():9:5 main:
--    v[0] = {'c'}
--    ^
--@MainPath(): main
