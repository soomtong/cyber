-- A local borrows a global that holds a case. A function that assigns another case to the global panics instead of
-- leaving the capture on a function pointer that is gone (N-231).
type C enum:
    case f fn() -> int
    case n int
fn one() -> int:
    return 1
type H:
    c C
    n int
global G C = C.f(one)
global GH H = H{c: C.f(one), n: 1}
global GO ?fn() -> int = one
fn clob():
    G = C.n(123456)
fn main():
    p := &G
    switch p.*:
        case .f |&x|:
            clob()
            print(x.*())
        else: pass

--cytest: panic
--panic: Cannot change `G` while a local borrows it, because the borrow would point to the payload of another case. Change it after the last use of that local.
--
--[trace]
--@MainPath():15:5 clob:
--    G = C.n(123456)
--    ^
--@MainPath():20:13 main:
--            clob()
--            ^
--@MainPath(): main
