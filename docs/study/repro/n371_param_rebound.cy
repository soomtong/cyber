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
