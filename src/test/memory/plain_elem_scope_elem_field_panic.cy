-- A `scope` call lent an element of a list (`vf(&hs.*[0])`) can return a borrow into a plain list of that element
-- (`&h.fs[0]`), which a local that keeps it marks (N-343 review).
type H:
    fs []float

fn vf(scope h &H) -> scope &float:
    return &h.fs[0]

fn show(hs &[]H, p &&[]float, k int):
    r := vf(&hs.*[0])
    p.* = {}
    junk := []float{99.0}
    print(r.*)

fn main():
    hs := []H{H{fs: {1.5}}}
    gs := hs
    show(&gs, &&hs[0].fs, 0)

--cytest: panic
--panic: Cannot change `the elements of a list` while a local borrows `vf(&hs.*[0])`, which shares its memory, because the borrow would point to freed memory. Change it after the last use of that local.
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
--@MainPath():11:5 show:
--    p.* = {}
--    ^
--@MainPath():18:5 main:
--    show(&gs, &&hs[0].fs, 0)
--    ^
--@MainPath(): main
