-- The list of elements that hold a case in place (`Ch` with a `fn` payload) in what a `scope` call returned is
-- the same error for a `switch` case that borrows the payload: writing another case would leave the borrow at a
-- payload of another type (N-358 review).
fn one() -> int:
    return 1
type Ch enum:
    case f fn() -> int
    case n int
type C:
    cs []Ch
type X:
    xs []C
fn x0(scope x &X) -> scope &C:
    return &x.xs[0]
fn main():
    x := X{xs: {C{cs: {Ch.f(one)}}}}
    switch x0(&x).cs[0]:
        case .f |&p|:
            t := x.xs[0].cs
            t[0] = Ch.n(12345)
            print(p.*())
        else: pass

--cytest: error
--CompileError: `x0(&x).cs[0]` is in the elements of a list that cannot be found again after the statement, so it cannot be checked while a loop or a case reads it. Keep the list in a local first.
--
--@MainPath():17:12:
--    switch x0(&x).cs[0]:
--           ^~~~~~~~~~~~
--
