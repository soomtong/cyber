-- An exclusive result in a list inside an element of a list that the call is lent (`&&self.kids[0].kids[0]` of
-- `type N: kids []N`) is refused, as a shared one is: the call marks only the lists it is lent (N-353).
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

--cytest: error
--CompileError: `t.k0()` can borrow into a list inside an element of a list or a vector that `k0` is lent, which the call does not mark, so the borrow cannot be checked while the call that takes it runs. Keep that inner list in a local first.
--
--@MainPath():17:10:
--    setN(t.k0())
--         ^~~~~~
--
