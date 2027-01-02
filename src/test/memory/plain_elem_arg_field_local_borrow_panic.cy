-- A `scope` call lent a local borrow of an element (`vf(h)` of `h := &hs.*[0]`) whose result points into a list of
-- plain data in it (`fs []float`), passed with an exclusive borrow that can free the list, marks its buffer during the
-- call (N-372). It read freed memory.
type H:
    fs []float
fn vf(scope h &H) -> scope &float:
    return &h.fs[0]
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

--cytest: panic
--panic: Cannot change `the elements of a list` while a call or a loop up the stack borrows `vf(h)`, which shares its memory, because the borrow would point to freed memory. Change it after that call or loop ends.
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
--@MainPath():9:5 usrh:
--    p.* = {}
--    ^
--@MainPath():14:5 show:
--    usrh(vf(h), p)
--    ^
--@MainPath():18:5 main:
--    show(&gs, &&hs[0].fs)
--    ^
--@MainPath(): main
