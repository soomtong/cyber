-- A shared borrow of an element of a local list is marked while the call runs. Replacing the element through a copy that
-- the function got by value panics (N-56).
fn go(s &str, v [][]str):
    v[0] = {'c'}
    print(s.*)

fn main():
    xs := [][]str{{'a%{1}'.repeat(30)}, {'b'}}
    go(&xs[0][0], xs)

--cytest: panic
--panic: Cannot change `v[0]` while a call or a loop up the stack borrows `xs[0][0]`, which shares its memory, because the borrow would point to freed memory. Change it after that call or loop ends.
--
--[trace]
--@MainPath():4:5 go:
--    v[0] = {'c'}
--    ^
--@MainPath():9:5 main:
--    go(&xs[0][0], xs)
--    ^
--@MainPath(): main
