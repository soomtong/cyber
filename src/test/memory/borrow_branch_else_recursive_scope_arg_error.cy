-- A `?else` whose option side is a `scope` call of a recursive element type (`kidsof(&ns, n) ?else &da` of
-- `type N: kids []N`) can give an inner list, so it is the error of a branch whose list is unknown (N-361).
type It:
    ns []int
fn mk(n int) -> It:
    return It{ns: {n, n + 1, n + 2, n + 3, n + 4, n + 5, n + 6, n + 7}}
fn first(scope xs &[]It) -> scope &It:
    return &xs[0]
fn nth(scope xs &[]It, i int) -> scope &It:
    return &xs[i]
fn fl(scope xs &[]It, n int) -> scope !&[]It:
    if n > 5:
        return error.Big
    return xs
fn fo(scope xs &[]It, n int) -> scope ?&[]It:
    if n > 5:
        return none
    return xs
fn idl(scope xs &[]It) -> scope &[]It:
    return xs
global ga []It = {}
global gb []It = {}
global gc []It = {}
fn junkf():
    junk := []int{7777, 7777, 7777, 7777, 7777, 7777, 7777, 7777}
fn setnone(o &&?&[]It) -> int:
    o.* = none
    return 0
type Ho:
    o ?&[]It
fn gl(xs &[]It):
    ga[0] = mk(100)
    gb[0] = mk(100)
    junkf()
    print(xs[0].ns[0])
fn gr(r &int):
    ga[0] = mk(100)
    gb[0] = mk(100)
    junkf()
    print(r.*)
fn git(r &It):
    ga[0] = mk(100)
    gb[0] = mk(100)
    junkf()
    print(r.ns[0])
type Bk:
    l &[]It
fn stash(dst &&Bk, scope xs &[]It, n int) -> scope ?&[]It:
    dst.l = xs
    if n > 5:
        return none
    return xs
fn stashr(dst &&Bk, scope xs &[]It, n int) -> scope !&[]It:
    dst.l = xs
    if n > 5:
        return error.Big
    return xs
type Bp:
    p &int
fn stp(dst &&Bp, scope xs &[]It, n int) -> scope ?&[]It:
    dst.p = &xs[0].ns[0]
    if n > 5:
        return none
    return xs
fn stpr(dst &&Bp, scope xs &[]It, n int) -> scope !&[]It:
    dst.p = &xs[0].ns[0]
    if n > 5:
        return error.Big
    return xs
fn sti(dst &&Bp, scope x &It, n int) -> scope ?&It:
    dst.p = &x.ns[0]
    if n > 5:
        return none
    return x
fn stl(dst &&Bp, scope xs &[]It) -> scope &[]It:
    dst.p = &xs[0].ns[0]
    return xs
fn stn(dst &&Bp, scope xs &[]It, n int) -> ?int:
    dst.p = &xs[0].ns[0]
    if n > 5:
        return none
    return 1
type RH:
    xs []It
type Out:
    its []It
type N:
    ns []int
    kids []N
fn mkn(n int) -> N:
    return N{ns: {n, n + 1, n + 2, n + 3, n + 4, n + 5, n + 6, n + 7}, kids: {}}
fn inner(scope xs &[]Out, n int) -> scope ?&[]It:
    if n > 5:
        return none
    return &xs[0].its
fn kidsof(scope xs &[]N, n int) -> scope ?&[]N:
    if n > 5:
        return none
    return &xs[0].kids
fn firstn(scope xs &[]N) -> scope &N:
    return &xs[0]
type Bx:
    xs []It
fn (scope &Bx) opt(n int) -> scope ?&[]It:
    if n > 5:
        return none
    return &self.xs
fn (scope &Bx) res(n int) -> scope !&[]It:
    if n > 5:
        return error.Big
    return &self.xs
global gn []N = {}
global gk []N = {}
fn main():
    a := []It{mk(1), mk(2)}
    ga = a
    b := []It{mk(3), mk(4)}
    gb = b
    c := []It{mk(5), mk(6)}
    gc = c
    kk := []N{mkn(7), mkn(8)}
    gk = kk
    ns := []N{N{ns: {1}, kids: kk}}
    da := []N{mkn(1)}
    n := 1
    v := &firstn(kidsof(&ns, n) ?else &da).ns[0]
    gk[0] = mkn(100)
    junk := []int{7777, 7777, 7777, 7777, 7777, 7777, 7777, 7777}
    print(v.*)

--cytest: error
--CompileError: `kidsof(&ns, n) ?else &da` gives a list that a branch expression cannot tell, so what the call returns from it cannot be checked. Keep the value of the branch expression in a local first.
--
--@MainPath():126:18:
--    v := &firstn(kidsof(&ns, n) ?else &da).ns[0]
--                 ^~~~~~~~~~~~~~~~~~~~~~~~
--
