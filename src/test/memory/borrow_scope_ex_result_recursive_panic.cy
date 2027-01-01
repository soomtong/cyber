-- An exclusive result of a recursive type (`&&self.kids[0].kids[0]` of `type N: kids []N`) may be inside a list of its own
-- type, so that list is marked while the call runs (N-353, security review).
type N:
    v int
    kids []N
global gk []N = {}
fn (scope &&N) k0() -> scope &&N:
    return &&self.kids[0].kids[0]
fn setN(r &&N):
    gk[0] = N{v: 0, kids: {}}
    r.v = 5
    print(r.v)
fn main():
    inner := []N{N{v: 2, kids: {}}}
    var t N = N{v: 0, kids: {N{v: 1, kids: inner}}}
    gk = t.kids
    setN(t.k0())

--cytest: panic
--panic: Cannot change `gk[0]` while a call or a loop up the stack borrows `t.k0()`, which shares its memory, because the borrow would point to freed memory. Change it after that call or loop ends.
--
--[trace]
--@MainPath():10:5 setN:
--    gk[0] = N{v: 0, kids: {}}
--    ^
--@MainPath():17:5 main:
--    setN(t.k0())
--    ^
--@MainPath(): main
