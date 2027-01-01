-- recursive type: span of a list inside an element with the same elem type
type N:
    v    int
    kids []N
global gk []N = {}
fn hs(r [&]N):
    gk[0] = N{v: 0, kids: {}}
    print(r[0].v)
fn (scope &N) fs() -> scope [&]N:
    return self.kids[0].kids.span()
fn main():
    ks := []N{N{v: 1, kids: {N{v: 2, kids: {}}}}}
    gk = ks
    t := N{v: 0, kids: ks}
    hs(t.fs())
