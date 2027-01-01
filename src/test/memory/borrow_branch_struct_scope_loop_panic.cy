-- A loop over what a `scope` call returns for a branch expression of struct borrows marks the lists in the struct
-- of the branch that ran (`for dsp(if (k == 0) &c else &e) |v|`, N-357).
type It:
    ns []int
fn mk(n int) -> It:
    return It{ns: {n, n + 1, n + 2, n + 3, n + 4, n + 5, n + 6, n + 7}}
type Ch enum:
    case a It
    case b int
type C:
    cs []Ch
type X:
    xs []C
fn mc() -> C:
    return C{cs: {Ch.a(mk(1)), Ch.a(mk(2))}}
fn c0(scope c &C) -> scope &Ch:
    return &c.cs[0]
fn x0(scope x &X) -> scope &Ch:
    return &x.xs[0].cs[0]
fn xc(scope x &X) -> scope &C:
    return &x.xs[0]
fn lc(scope l &[]C) -> scope &C:
    return &l[0]
fn sp(scope l &[]C) -> scope [&]C:
    return l.span()
type It2:
    ns []int
type D:
    its []It
fn d0(scope c &D) -> scope &It:
    return &c.its[0]
fn dsp(scope c &D) -> scope [&]int:
    return c.its[0].ns.span()
fn md() -> D:
    return D{its: {mk(1), mk(2)}}
fn main():
    c := md()
    e := md()
    cl := []D{md(), md()}
    k := 0
    for dsp(if (k == 0) &c else &e) |v|:
        t := c.its
        t[0] = mk(100)
        junk := []int{7777, 7777, 7777, 7777, 7777, 7777, 7777, 7777}
        print(v)
        k += junk[0] - 7777

--cytest: panic
--panic: Cannot change `t[0]` while a call or a loop up the stack borrows `if (k == 0) &c else &e`, which shares its memory, because the borrow would point to freed memory. Change it after that call or loop ends.
--
--[trace]
--@MainPath():43:9 main:
--        t[0] = mk(100)
--        ^
--@MainPath(): main
