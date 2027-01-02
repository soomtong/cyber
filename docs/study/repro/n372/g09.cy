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
fn one(scope o &[][]Sq) -> scope &Dyn[Sh]:
    return &o.*[1][0]
fn idd(scope d &Dyn[Sh]) -> scope &Dyn[Sh]:
    return d
fn usrd(d &Dyn[Sh], p &&[]Sq):
    p.* = {}
    junk := []Sq{Sq{n: 77}}
    print(d.area())
type WD:
    d &Dyn[Sh]
type OD:
    d ?&Dyn[Sh]
fn show(o &[][]Sq, p &&[]Sq):
    q := &o.*[1]
    var d &Dyn[Sh] = &q.*[0]
    p.* = {}
    junk := []Sq{Sq{n: 77}}
    print(d.area())
fn main():
    xs := [][]Sq{{Sq{n: 2}}, {Sq{n: 3}}}
    ys := xs
    show(&ys, &&xs[1])
