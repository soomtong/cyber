-- A branch argument whose path reads the hidden local of an inner branch expression is an error also after another
-- branch argument, whose locals can take the IR id of that local (N-340 review: the compiler crashed).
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
fn two(hs []H, a &int, b &int) -> int:
    t := hs[0].its
    t[0] = mk(100)
    junk := []int{7777, 7777, 7777, 7777, 7777, 7777, 7777, 7777}
    return a.* + b.* + junk[0] - 7777
fn main():
    hs := []H{mh(1), mh(2)}
    ms := [][]int{{1, 2}, {3, 4}}
    d := 5
    k := 0
    j := 0
    print(two(hs, if (k == 0) &ms[0][0] else &ms[1][1], if (k == 0) &(if (j == 0) &hs[0] else &hs[1]).its[0].ns[0] else &d))

--cytest: error
--CompileError: `its` borrows into the elements of a list through a local of a branch that has ended, so the borrow cannot be checked while the call that takes it runs. Keep the value of the branch expression in a local first.
--
--@MainPath():36:103:
--    print(two(hs, if (k == 0) &ms[0][0] else &ms[1][1], if (k == 0) &(if (j == 0) &hs[0] else &hs[1]).its[0].ns[0] else &d))
--                                                                                                      ^~~
--
