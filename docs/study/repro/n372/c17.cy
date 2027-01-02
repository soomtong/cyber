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
type Q:
    q &[]int
    n int
type QQ:
    a Q
type V:
    v [2]&[]int
fn sp(scope r &[]int) -> scope [&]int:
    return r.span()
fn qq(scope b &Q) -> scope &[]int:
    return b.q
fn idr(scope r &[]int) -> scope &[]int:
    return r
fn show(o &[][]int, p &&[]int, k int):
    v := [2]&[]int{&o.*[0], &o.*[1]}
    for v[1].span() |x|:
        p.* = {}
        junk := []int{99}
        print(x)
fn main():
    xs := [][]int{{1, 5}, {2, 6}}
    ys := xs
    show(&ys, &&xs[1], 1)
