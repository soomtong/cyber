-- A borrow parameter that an inner block assigns a list element keeps the mark in its `_hold` local until the borrow ends.
fn g(best &str, xs [][]str):
    if xs.len() > 1:
        best = &xs[0][0]
    ys := xs
    ys[0] = {'c'}
    print(best)
fn main():
    xs := [][]str{{'a%{1}'.repeat(30)}, {'b'}}
    s := 'q%{1}'
    g(&s, xs)

--cytest: panic
--panic: Cannot change `ys[0]` while a local borrows `xs[0][0]`, which shares its memory, because the borrow would point to freed memory. Change it after the last use of that local.
--
--[trace]
--@MainPath():6:5 g:
--    ys[0] = {'c'}
--    ^
--@MainPath():11:5 main:
--    g(&s, xs)
--    ^
--@MainPath(): main
