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
