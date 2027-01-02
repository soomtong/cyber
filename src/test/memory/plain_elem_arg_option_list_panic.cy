-- A `scope` call lent a local borrow whose result points into a list in an option (`fs ?[]float`), which cannot be
-- named as a place of its own, is compared with the other arguments by the place of the option (N-372). It read freed
-- memory.
type H:
    fs ?[]float
fn vf(scope h &H) -> scope &float:
    return &h.fs.?[0]
fn usrh(r &float, p &&?[]float):
    p.* = none
    junk := []float{99.0}
    print(r.*)
fn show(hs &[]H, p &&?[]float):
    h := &hs.*[0]
    usrh(vf(h), p)
fn main():
    hs := []H{H{fs: {1.5}}}
    gs := hs
    show(&gs, &&hs[0].fs)

--cytest: panic
--panic: Cannot pass an exclusive borrow of `p` together with a borrow of `vf(h)`, which shares its memory, because the function could free what the borrow points to.
--
--[trace]
--@MainPath():14:17 show:
--    usrh(vf(h), p)
--                ^
--@MainPath():18:5 main:
--    show(&gs, &&hs[0].fs)
--    ^
--@MainPath(): main
