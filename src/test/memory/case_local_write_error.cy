-- A borrow capture points into the payload of a local. Assigning another case to the local is checked like the
-- assignment of a managed value: the payload of a function pointer case would be gone (N-231).
type C enum:
    case f fn() -> int
    case n int
fn one() -> int:
    return 1
fn main():
    c := C.f(one)
    switch c:
        case .f |&x|:
            c = C.n(123456)
            print(x.*())
        else: pass

--cytest: error
--CompileError: This needs exclusive access to `c`, but another borrow of it is alive.
--
--@MainPath():12:13:
--            c = C.n(123456)
--            ^~~~~~~~~~~~~~~
--
