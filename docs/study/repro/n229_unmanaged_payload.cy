-- N-229: an element type that is not managed is not marked; a reorder or a write through a copy confuses the payload.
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
            ys.reverse()
            print(x.*())
        else: pass
