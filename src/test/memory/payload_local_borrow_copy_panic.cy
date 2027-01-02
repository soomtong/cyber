-- Changing the element through a copy of the list while a local keeps a borrow of its payload panics (N-368).
type C2 enum:
    case s str
    case n int

fn main():
    xs := []C2{C2.s('x' + 'y')}
    ys := xs
    q := &xs[0].!s
    ys[0] = C2.n(3)
    print(q.*)

--cytest: panic
--panic: Cannot change `ys[0]` while a local borrows `xs[0].!s`, which shares its memory, because the borrow would point to freed memory. Change it after the last use of that local.
--
--[trace]
--@MainPath():10:5 main:
--    ys[0] = C2.n(3)
--    ^
--@MainPath(): main
