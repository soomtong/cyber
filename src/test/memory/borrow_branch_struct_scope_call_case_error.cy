-- A `scope` call in a branch that can return a borrow its argument holds in an option (`hod(&h) ?else &e` of
-- `return h.od` for `od ?&D`) is an error: the checks cannot follow a borrow in an option or a case (N-357 review).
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
type PB:
    d &D
    n int
type RD:
    d ^D
    n int
fn hod(scope h &HH) -> scope ?&D:
    return h.od
fn hodv(scope h HH) -> scope ?&D:
    return h.od
fn pbd(scope p &PB) -> scope ?&D:
    return p.d
fn main():
    c := md()
    e := md()
    cl := []D{md(), md()}
    k := 0
    h := HH{od: &c, d: md()}
    v := &dd(hod(&h) ?else &e).ns[0]
    t := c.its
    t[0] = mk(100)
    junk := []int{7777, 7777, 7777, 7777, 7777, 7777, 7777, 7777}
    print(v.*)

--cytest: error
--CompileError: `hod(&h)` in a branch of `hod(&h) ?else &e` can return a borrow that its argument holds in an option or a case, which the checks cannot follow, so what the call returns from it cannot be checked. Keep the value of the branch expression in a local first.
--
--@MainPath():71:14:
--    v := &dd(hod(&h) ?else &e).ns[0]
--             ^~~~~~~~~~~~~~~~
--
