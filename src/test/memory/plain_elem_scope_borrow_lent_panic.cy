-- A `scope` call lent a borrow local of an element of a list (`vf(h)` of `h := &hs.*[0]`) can return into a plain
-- list of that element, which a local that keeps it marks (N-343 review).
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
fn show(hs &[]H, p &&[]float, k int):
    h := &hs.*[0]
    r := vf(h)
    p.* = {}
    junk := []float{99.0}
    print(r.*)
fn main():
    hs := []H{H{fs: {1.5}}}
    gs := hs
    show(&gs, &&hs[0].fs, 0)

--cytest: panic
--panic: Cannot change `the elements of a list` while a local borrows `vf(h)`, which shares its memory, because the borrow would point to freed memory. Change it after the last use of that local.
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
--@MainPath():28:5 show:
--    p.* = {}
--    ^
--@MainPath():34:5 main:
--    show(&gs, &&hs[0].fs, 0)
--    ^
--@MainPath(): main
