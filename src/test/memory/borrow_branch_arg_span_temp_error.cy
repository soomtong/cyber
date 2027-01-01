-- A branch argument whose path reaches a list inside the elements of a span that the branch made (`&hs.span()[0].its[0]`)
-- cannot be found again after the branch, so it is an error (N-340 review).
type It:
    ns []int
fn mk(n int) -> It:
    return It{ns: {n, n + 1, n + 2, n + 3, n + 4, n + 5, n + 6, n + 7}}
type H:
    its []It
fn mh(n int) -> H:
    return H{its: {mk(n), mk(n + 10)}}
fn sp(scope l &[]H) -> scope [&]H:
    return l.span()
fn fh(scope l &[]H) -> scope &H:
    return &l[0]
fn rd(p &int, hs &&[]H) -> int:
    t := hs[0].its
    t[0] = mk(100)
    junk := []int{7777, 7777, 7777, 7777, 7777, 7777, 7777, 7777}
    return p.* + junk[0] - 7777
fn rd2(p &int, hs ^[]H) -> int:
    t := hs[0].its
    t[0] = mk(100)
    junk := []int{7777, 7777, 7777, 7777, 7777, 7777, 7777, 7777}
    return p.* + junk[0] - 7777
fn one(sc &int) -> int:
    return sc.*
fn w1(hs []H, p &int) -> int:
    t := hs[0].its
    t[0] = mk(100)
    junk := []int{7777, 7777, 7777, 7777, 7777, 7777, 7777, 7777}
    return p.* + junk[0] - 7777
fn w0(t []H, p &int) -> int:
    t[0] = mh(100)
    junk := []int{7777, 7777, 7777, 7777, 7777, 7777, 7777, 7777}
    return p.* + junk[0] - 7777
fn main():
    hs := []H{mh(1), mh(2)}
    h2 := []H{mh(1), mh(2)}
    d := 5
    k := 0
    print(w1(hs, if (k == 0) &sp(&hs)[0].its[0].ns[0] else &d))

--cytest: error
--CompileError: `its` borrows into the elements of a list through a local of a branch that has ended, so the borrow cannot be checked while the call that takes it runs. Keep the value of the branch expression in a local first.
--
--@MainPath():41:42:
--    print(w1(hs, if (k == 0) &sp(&hs)[0].its[0].ns[0] else &d))
--                                         ^~~
--
