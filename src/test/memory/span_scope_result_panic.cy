-- A `scope` function returns a borrow into an element of a span parameter. The element is marked, so a write of
-- it through a copy of the slice panics instead of leaving the capture on the payload of another case (N-230).
type C enum:
    case f fn() -> int
    case n int
fn one() -> int:
    return 1
fn pick(scope cs [&]C) -> scope &C:
    return &cs[0]
fn g(cs [&]C, ys []C):
    t := pick(cs)
    switch t.*:
        case .f |&p|:
            ys[0] = C.n(123456)
            print(p.*())
        else: pass
fn main():
    xs := []C{C.f(one), C.n(1)}
    g(xs, xs)

--cytest: panic
--panic: Cannot change `ys[0]` while a local borrows `cs`, which shares its memory, because the borrow would point to the payload of another case. Change it after the last use of that local.
--
--[trace]
--@MainPath():14:13 g:
--            ys[0] = C.n(123456)
--            ^
--@MainPath():19:5 main:
--    g(xs, xs)
--    ^
--@MainPath(): main
