-- N-231: another case assigned to a local while a borrow capture points into its payload.
type C enum:
    case f fn() -> int
    case n int
fn one() -> int:
    return 1
type H:
    c C
    n int

fn main():
    c := C.f(one)
    switch c:
        case .f |&x|:
            c = C.n(123456)
            print(x.*())
        else: pass
