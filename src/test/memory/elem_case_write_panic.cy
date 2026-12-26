-- A borrow capture points into the payload of an element that is not managed. Writing another case through a copy
-- would leave it at a payload of another type: the function pointer case here (N-229).
type C enum:
    case f fn() -> int
    case n int

fn one() -> int:
    return 1

fn main():
    xs := []C{C.f(one), C.n(123456)}
    ys := xs
    switch xs[0]:
        case .f |&x|:
            ys[0] = C.n(123456)
            print(x.*())
        else: pass

--cytest: panic
--panic: Cannot change `ys[0]` while a local borrows `xs[0]`, which shares its memory, because the borrow would point to the payload of another case. Change it after the last use of that local.
--
--[trace]
--@MainPath():15:13 main:
--            ys[0] = C.n(123456)
--            ^
--@MainPath(): main
