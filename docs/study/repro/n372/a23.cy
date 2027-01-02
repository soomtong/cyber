type Sh trait:
    fn area() -> int
type Sq:
    with Sh
    n int
fn (&Sq) area() -> int:
    return self.n * self.n
type It:
    ns []int
type H:
    fs []float
fn first(scope o &[][]int) -> scope &int:
    return &o.*[1][0]
fn idi(scope e &int) -> scope &int:
    return e
fn row(scope o &[][]int, i int) -> scope &[]int:
    return &o.*[i]
fn head(scope r &[]int) -> scope &int:
    return &r.*[0]
fn pick(scope o &[][]int, i int) -> scope [&]int:
    return o.*[i].span()
fn onesq(scope o &[][]Sq) -> scope &Sq:
    return &o.*[1][0]
fn vf(scope h &H) -> scope &float:
    return &h.fs[0]
fn usr(r &int, p &&[]int):
    p.* = {}
    junk := []int{99}
    print(r.*)
fn usrh(r &float, p &&[]float):
    p.* = {}
    junk := []float{99.0}
    print(r.*)
fn show(hs &[]H, p &&[]float):
    h := &hs.*[0]
    usrh(vf(h), p)
fn main():
    hs := []H{H{fs: {1.5}}}
    gs := hs
    show(&gs, &&hs[0].fs)
