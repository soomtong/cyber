-- A write through a field of a borrow (`pick(&&h).xs[0]`) is checked against the borrows of its copies.
type H:
    xs [][]str
fn pick(scope h &&H) -> scope &&H:
    return h
fn main():
    h := H{xs: {{'a%{1}'.repeat(30)}, {'b'}}}
    ys := h.xs
    r := &ys[0][0]
    pick(&&h).xs[0] = {'c'}
    print(r.*)

--cytest: panic
--panic: Cannot change `pick(&&h).xs[0]` while a local borrows `ys[0][0]`, which shares its memory, because the borrow would point to freed memory. Change it after the last use of that local.
--
--[trace]
--@MainPath():10:5 main:
--    pick(&&h).xs[0] = {'c'}
--    ^
--@MainPath(): main
