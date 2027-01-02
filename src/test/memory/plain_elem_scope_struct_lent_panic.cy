-- So can one lent a value that holds a borrow of an element (`wf(WH{h: &hs.*[0]})`), N-370.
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
type WH:
    h &H
fn wf(scope w WH) -> scope &float:
    return &w.h.fs[0]
fn show(hs &[]H, p &&[]float):
    r := wf(WH{h: &hs.*[0]})
    p.* = {}
    junk := []float{99.0}
    print(r.*)
fn main():
    hs := []H{H{fs: {1.5}}}
    gs := hs
    show(&gs, &&hs[0].fs)

--cytest: panic
--panic: Cannot change `the elements of a list` while a local borrows `wf(WH{h: &hs.*[0]})`, which shares its memory, because the borrow would point to freed memory. Change it after the last use of that local.
--
--[trace]
--core:2092:9 check_free:
--        @borrow_check(@unsafeCast(int, buf), 0, '\x02the elements of a list')
--        ^
--core:1820:9 Slice.@deinit:
--        check_free(@unsafeCast(Ptr[RawBuffer[byte]], self.buf))
--        ^
--core:5661:9 @destruct[[]float]:
--        val.@deinit()
--        ^
--@MainPath():56:5 show:
--    p.* = {}
--    ^
--@MainPath():62:5 main:
--    show(&gs, &&hs[0].fs)
--    ^
--@MainPath(): main
