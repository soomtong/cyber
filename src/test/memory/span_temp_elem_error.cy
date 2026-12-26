-- A local keeps a borrow into an element of a span that its statement makes (`cs[0..]`). No path reaches the
-- element again to mark it, so it is a compile error (N-230).
type C enum:
    case f fn() -> int
    case n int
fn one() -> int:
    return 1
fn g(cs [&]C, ys []C):
    t := &cs[0..][0]
    switch t.*:
        case .f |&p|:
            ys[0] = C.n(123456)
            print(p.*())
        else: pass
fn main():
    xs := []C{C.f(one), C.n(1)}
    g(xs, xs)

--cytest: error
--CompileError: `cs[0..][0]` keeps a borrow into an element of a span that the statement makes, so the element cannot be checked after it. Declare the span as a local first (`ds := cs[0..]`).
--
--@MainPath():9:10:
--    t := &cs[0..][0]
--         ^~~~~~~~~~~
--
