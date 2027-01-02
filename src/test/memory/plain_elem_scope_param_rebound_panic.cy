-- A parameter that the body rebinds (`h = &hs.*[0]`) and then lends to a `scope` call can point into an element of a
-- list, like a local borrow: the local that keeps the result marks the list inside the element. Only a parameter that
-- still holds what the caller lent is taken as no element. It read freed memory.
type H:
    fs []float
fn vf(scope h &H) -> scope &float:
    return &h.fs[0]
fn show(h &H, hs &[]H, p &&[]float):
    h = &hs.*[0]
    r := vf(h)
    p.* = {}
    junk := []float{99.0}
    print(r.*)
fn main():
    hs := []H{H{fs: {1.5}}}
    gs := hs
    x := H{fs: {2.5}}
    show(&x, &gs, &&hs[0].fs)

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
--@MainPath():11:5 show:
--    p.* = {}
--    ^
--@MainPath():18:5 main:
--    show(&x, &gs, &&hs[0].fs)
--    ^
--@MainPath(): main
