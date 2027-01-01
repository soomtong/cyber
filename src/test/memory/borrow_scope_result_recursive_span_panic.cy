-- A span that a `scope` call returns of a list inside an element of a list of the same type (`type N: kids []N`,
-- `self.kids[0].kids.span()`) marks the outer list while the call that takes it runs (N-344).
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

--cytest: panic
--panic: Cannot change `gk[0]` while a call or a loop up the stack borrows `t.fs()`, which shares its memory, because the borrow would point to freed memory. Change it after that call or loop ends.
--
--[trace]
--@MainPath():8:5 hs:
--    gk[0] = N{v: 0, kids: {}}
--    ^
--@MainPath():16:5 main:
--    hs(t.fs())
--    ^
--@MainPath(): main
