-- Replacing a value that holds a case through a shared borrow is a compile error, as for a managed value: a
-- capture of its payload can be alive (N-231).
type C enum:
    case f fn() -> int
    case n int
fn one() -> int:
    return 1
fn g(cs [&]C):
    p := &cs[0]
    p.* = C.n(123456)
fn main():
    xs := []C{C.f(one), C.n(1)}
    ys := xs
    switch xs[0]:
        case .f |&p|:
            g(ys)
            print(p.*())
        else: pass

--cytest: error
--CompileError: Cannot replace a value that holds a case through a shared borrow. Declare the borrow as `&&T`.
--
--@MainPath():10:5:
--    p.* = C.n(123456)
--    ^~~~~~~~~~~~~~~~~
--
