type Get trait:
    fn get() -> int
type It:
    with Get
    ns []int
fn (&It) get() -> int:
    return self.ns[0]
fn mk(n int) -> It:
    return It{ns: {n, n + 1, n + 2, n + 3, n + 4, n + 5, n + 6, n + 7}}
global gx []It = {}
global gy []It = {}
fn junkf():
    junk := []int{7777, 7777, 7777, 7777, 7777, 7777, 7777, 7777}
fn clob() -> int:
    gx[0] = mk(100)
    junkf()
    return 1
fn clobl() -> int:
    gx[1] = mk(100)
    junkf()
    return 1
type V:
    r &int
type V2:
    r &int
    q &int
type VV:
    v V
    n int
type VI:
    r &It
type VL:
    l &[]It
type VS:
    s [&]int
type W:
    g &Dyn[Get]
type WW:
    w W
type Ch enum:
    case a V
    case b int
type Ch2 enum:
    case a &int
    case b int
type VO:
    r ?&int
fn gv(v V):
    gx[0] = mk(100)
    junkf()
    print(v.r.*)
fn gvy(v V):
    gy[0] = mk(100)
    junkf()
    print(v.r.*)
fn gv2(v V2):
    gx[0] = mk(100)
    gy[0] = mk(100)
    junkf()
    print(v.r.* + v.q.*)
fn gv2x(v V2):
    gx[0] = mk(100)
    junkf()
    print(v.r.* + v.q.*)
fn gv2y(v V2):
    gy[0] = mk(100)
    junkf()
    print(v.r.* + v.q.*)
fn gvv(v VV):
    gx[0] = mk(100)
    junkf()
    print(v.v.r.*)
fn gvi(v VI):
    gx[0] = mk(100)
    junkf()
    print(v.r.ns[0])
fn gvl(v VL):
    gx[0] = mk(100)
    junkf()
    print(v.l[0].ns[0])
fn gvs(v VS):
    gx[0] = mk(100)
    junkf()
    print(v.s[1])
fn gw(w W):
    gx[0] = mk(100)
    junkf()
    print(w.g.get())
fn gww(w WW):
    gx[0] = mk(100)
    junkf()
    print(w.w.g.get())
fn gch(c Ch):
    gx[0] = mk(100)
    junkf()
    switch c:
        case .a |v|:
            print(v.r.*)
        case .b |n|:
            print(n)
fn gch2(c Ch2):
    gx[0] = mk(100)
    junkf()
    switch c:
        case .a |r|:
            print(r.*)
        case .b |n|:
            print(n)
fn gvo(v VO):
    gx[0] = mk(100)
    junkf()
    print(v.r.?.*)
fn gvn(v V, n int):
    print(v.r.* + n)
fn gnv(n int, v V):
    print(v.r.* + n)
fn gopt(o ?&int):
    gx[0] = mk(100)
    junkf()
    print(o.?.*)
fn gtup(a V, b V):
    gx[0] = mk(100)
    gy[0] = mk(100)
    junkf()
    print(a.r.* + b.r.*)
fn gdw(g &Dyn[Get]):
    gx[0] = mk(100)
    junkf()
    print(g.get())
fn gr(r &int):
    gx[0] = mk(100)
    junkf()
    print(r.*)
fn grn(r &int):
    print(r.*)
fn g2(r &int, q &int):
    gx[0] = mk(100)
    gy[0] = mk(100)
    junkf()
    print(r.* + q.*)
fn g2n(r &int, q &int):
    print(r.* + q.*)
fn g3n(r &int, q &int, s &int):
    print(r.* + q.* + s.*)
fn g3(r &int, q &int, s &int):
    gx[0] = mk(100)
    junkf()
    print(r.* + q.* + s.*)
fn gsp(s [&]int):
    gx[0] = mk(100)
    junkf()
    print(s[1])
fn gspn(s [&]int):
    print(s[1])
fn items(scope xs &[]It) -> scope [&]It:
    return xs.span()
fn firsti(scope xs &[]It) -> scope &It:
    return &xs[0]
fn idl(scope xs &[]It) -> scope &[]It:
    return xs
global gd int = 3
fn gv2n(v V2):
    print(v.r.* + v.q.*)
fn gvvn(v VV):
    print(v.v.r.*)
type VN:
    r &int
    n int
fn gvnn(v VN):
    print(v.r.* + v.n)
type NV:
    n int
    r &int
fn gnvn(v NV):
    print(v.r.* + v.n)
fn gov(v ?V):
    gx[0] = mk(100)
    junkf()
    print(v.?.r.*)
fn gvec(vs [2]&int):
    gx[0] = mk(100)
    junkf()
    print(vs[0].*)
fn gvecv(vs [2]V):
    gx[0] = mk(100)
    junkf()
    print(vs[0].r.*)
fn (&V) show():
    gx[0] = mk(100)
    junkf()
    print(self.r.*)
fn (V) showv():
    gx[0] = mk(100)
    junkf()
    print(self.r.*)
fn gor(o ?&int):
    gx[0] = mk(100)
    junkf()
    print(o.?.*)
type Tk trait:
    fn take(v V) -> int
type TI:
    with Tk
    n int
fn (&TI) take(v V) -> int:
    gx[0] = mk(100)
    junkf()
    return v.r.*
fn gany[T Any](v T):
    gx[0] = mk(100)
    junkf()
    print(1)
fn ggen[T Any](v T, r &int):
    gx[0] = mk(100)
    junkf()
    print(r.*)
fn main():
    xs := []It{mk(1), mk(2)}
    gx = xs
    ys := []It{mk(3), mk(4)}
    gy = ys
    d := 5
    di := mk(9)
    k := 1
    gov(?V(V{r: if (k == 1) &xs[0].ns[0] else &d}))
