-- N-230: the elements of a `[&]T` argument are not marked while the call runs.
type C enum:
    case s str
    case n int
fn f(cs [&]C, ys []C):
    switch cs[0]:
        case .s |&x|:
            ys.reverse()
            print(x.*)
        else: pass
fn main():
    xs := []C{C.s('a'.repeat(30)), C.n(123456)}
    f(xs, xs)
