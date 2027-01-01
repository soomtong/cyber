-- A `switch` whose case borrows an element of a list in what a `scope` call returned (`switch xc(&x).cs[0]:` with
-- `|&it|`) is an error: that list cannot be found again to mark the element (N-358).
type It:
    ns []int
fn mk(n int) -> It:
    return It{ns: {n, n + 1, n + 2, n + 3, n + 4, n + 5, n + 6, n + 7}}
type Ch enum:
    case a It
    case b int
type C:
    cs []Ch
type X:
    xs []C
fn mc() -> C:
    return C{cs: {Ch.a(mk(1)), Ch.a(mk(2))}}
fn c0(scope c &C) -> scope &Ch:
    return &c.cs[0]
fn x0(scope x &X) -> scope &Ch:
    return &x.xs[0].cs[0]
fn xc(scope x &X) -> scope &C:
    return &x.xs[0]
fn lc(scope l &[]C) -> scope &C:
    return &l[0]
fn sp(scope l &[]C) -> scope [&]C:
    return l.span()
fn main():
    x := X{xs: {mc(), mc()}}
    e := X{xs: {mc(), mc()}}
    cd := Ch.a(mk(9))
    k := 0
    switch xc(&x).cs[0]:
        case .a |&it|:
            v := &it.ns[0]
            t := x.xs[0].cs
            t[0] = Ch.a(mk(100))
            junk := []int{7777, 7777, 7777, 7777, 7777, 7777, 7777, 7777}
            print(v.*)
        else: pass

--cytest: error
--CompileError: `xc(&x).cs[0]` is in the elements of a list that cannot be found again after the statement, so it cannot be checked while a loop or a case reads it. Keep the list in a local first.
--
--@MainPath():31:12:
--    switch xc(&x).cs[0]:
--           ^~~~~~~~~~~~
--
