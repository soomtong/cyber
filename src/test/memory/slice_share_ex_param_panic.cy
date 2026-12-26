-- A function that got an element by `&&` and borrows inside it marks the element itself. Replacing the element through
-- a copy panics (N-56).
fn go(row &&[]str, v [][]str):
    r := &row.*[0]
    v[0] = {'c'}
    print(r.*)

fn main():
    xs := [][]str{{'a%{1}'.repeat(30)}, {'b'}}
    v := xs
    go(&&xs[0], v)

--cytest: panic
--panic: Cannot change `v[0]` while a local borrows `row.*[0]`, which shares its memory, because the borrow would point to freed memory. Change it after the last use of that local.
--
--[trace]
--@MainPath():5:5 go:
--    v[0] = {'c'}
--    ^
--@MainPath():11:5 main:
--    go(&&xs[0], v)
--    ^
--@MainPath(): main
