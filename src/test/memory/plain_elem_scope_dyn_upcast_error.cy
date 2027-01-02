-- A `scope` result made a trait object borrow (`var d &Dyn[Sh] = onesq(o)`) that can point into an inner list
-- cannot be kept (N-343 review).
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
type HV:
    rows [][]int
    vs [2][]It
fn mk(n int) -> It:
    return It{ns: {n, n + 1}}
fn vf(scope h &H) -> scope &float:
    return &h.fs[0]
fn first(scope o &[][]int) -> scope &int:
    return &o.*[1][0]
fn idi(scope e &int) -> scope &int:
    return e
fn elem(scope hs &[]H, i int) -> scope &H:
    return &hs.*[i]
type HV2:
    vs [2][]It
fn gv(scope e &HV2) -> scope &It:
    return &e.vs[0][0]
type E:
    h H
    n int
fn head(scope r &[]int) -> scope &int:
    return &r.*[0]
fn row(scope o &[][]int, i int) -> scope &[]int:
    return &o.*[i]
type WB:
    a &int
    b &It
fn fw(scope e &HV) -> scope WB:
    return WB{a: &e.rows[1][0], b: &e.vs[0][0]}
fn one(scope o &[][]Sq) -> scope &Dyn[Sh]:
    return &o.*[1][0]
fn onesq(scope o &[][]Sq) -> scope &Sq:
    return &o.*[1][0]
fn outer(scope o &[]Sq) -> scope &Dyn[Sh]:
    return &o.*[0]
fn idd(scope d &Dyn[Sh]) -> scope &Dyn[Sh]:
    return d
fn show(o &[][]Sq, p &&[]Sq):
    var d &Dyn[Sh] = onesq(o)
    p.* = {}
    junk := []Sq{Sq{n: 77}}
    print(d.area())
fn main():
    xs := [][]Sq{{Sq{n: 2}}, {Sq{n: 3}}}
    ys := xs
    show(&ys, &&xs[1])

--cytest: error
--CompileError: `d` holds a borrow of a trait object that can point into a list inside an element of a list that `onesq` is lent. What such a borrow points to cannot be marked. Keep a borrow of the type itself.
--
--@MainPath():52:22:
--    var d &Dyn[Sh] = onesq(o)
--                     ^~~~~~~~
--
