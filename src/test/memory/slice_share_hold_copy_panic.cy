-- A local that copies a borrow from a `_hold` local keeps copies of its marks: assigning the first local again does
-- not end them (N-56).
fn main():
    xs := [][]str{{'a%{1}'.repeat(40)}, {'b%{1}'}}
    v := xs
    ys := [][]str{{'y%{1}'}}
    var best ?&str = none
    if xs.len() > 1:
        best = &xs[0][0]
    other := best
    if xs.len() > 1:
        best = &ys[0][0]
    v[0] = {'c'.repeat(40)}
    print(other.?.*)
    print(best.?.*)

--cytest: panic
--panic: Cannot change `v[0]` while a local borrows `xs[0][0]`, which shares its memory, because the borrow would point to freed memory. Change it after the last use of that local.
--
--[trace]
--@MainPath():13:5 main:
--    v[0] = {'c'.repeat(40)}
--    ^
--@MainPath(): main
