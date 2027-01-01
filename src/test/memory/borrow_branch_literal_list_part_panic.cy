-- A literal whose part is a branch of lists (`dl(PL{xs: if (k == 0) &c.its else &e.its, n: 1})`) as the `scope`
-- argument marks the list of the branch that ran (N-357 review).
type It:
    ns []int
fn mk(n int) -> It:
    return It{ns: {n, n + 1, n + 2, n + 3, n + 4, n + 5, n + 6, n + 7}}
type D:
    its []It
fn md() -> D:
    return D{its: {mk(1), mk(2)}}
type P2:
    a &D
    b &D
type P3:
    n int
    p P2
type H:
    op ?P2
    od ?&D
fn d2(scope p P2) -> scope &It:
    return &p.b.its[0]
fn d3(scope p ?P2) -> scope &It:
    return &p.?.b.its[0]
fn d4(scope p P3) -> scope &It:
    return &p.p.b.its[0]
fn dv(scope p [2]&D) -> scope &It:
    return &p[1].its[0]
fn dd(scope p &D) -> scope &It:
    return &p.its[0]
fn pickd(scope xs &[]D) -> scope &D:
    return &xs[0]
fn mkp2(scope xs &[]D) -> scope P2:
    return P2{a: &xs[0], b: &xs[0]}
fn fres(scope xs &[]D, ok bool) -> scope !&D:
    if !ok:
        return error.Bad
    return &xs[0]
fn fopt(scope xs &[]D, ok bool) -> scope ?P2:
    if !ok:
        return none
    return P2{a: &xs[0], b: &xs[0]}
fn popt(scope d &D, ok bool) -> scope ?&D:
    if !ok:
        return none
    return d
fn pres(scope d &D, ok bool) -> scope !&D:
    if !ok:
        return error.Bad
    return d
type HH:
    od ?&D
    d D
type PL:
    xs &[]It
    n int
fn dl(scope p PL) -> scope &It:
    return &p.xs[0]
fn main():
    c := md()
    e := md()
    cl := []D{md(), md()}
    k := 0
    v := &dl(PL{xs: if (k == 0) &c.its else &e.its, n: 1}).ns[0]
    t := c.its
    t[0] = mk(100)
    junk := []int{7777, 7777, 7777, 7777, 7777, 7777, 7777, 7777}
    print(v.*)

--cytest: panic
--panic: Cannot change `t[0]` while a local borrows `if (k == 0) &c.its else &e.its`, which shares its memory, because the borrow would point to freed memory. Change it after the last use of that local.
--
--[trace]
--@MainPath():65:5 main:
--    t[0] = mk(100)
--    ^
--@MainPath(): main
