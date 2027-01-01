-- A loop over a list in an element of a list in what a `scope` call returned (`for fh(&hs).its[0].ns.span() |v|`)
-- is an error: that outer list cannot be found again to mark the element (N-358).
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
fn main():
    hs := []H{mh(1), mh(2)}
    d := []int{5}
    k := 0
    for fh(&hs).its[0].ns.span() |v|:
        t := hs[0].its
        t[0] = mk(100)
        junk := []int{7777, 7777, 7777, 7777, 7777, 7777, 7777, 7777}
        print(v)
        k += junk[0] - 7777

--cytest: error
--CompileError: `fh(&hs).its[0].ns.span()` is in the elements of a list that cannot be found again after the statement, so it cannot be checked while a loop or a case reads it. Keep the list in a local first.
--
--@MainPath():29:9:
--    for fh(&hs).its[0].ns.span() |v|:
--        ^~~~~~~~~~~~~~~~~~~~~~~~
--
