-- A branch of borrows of option places (`if (k == 0) &h.od else &g.od` for `scope o &?&D`) lent to a function that
-- borrows through the payload is an error (N-365 review).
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
fn hodd(scope h &HH) -> scope &D:
    return h.od.?
type HP:
    op ?P2
    n int
type CH enum:
    case a &D
    case b int
type HC:
    ch CH
    n int
fn hod(scope h &HH) -> scope ?&D:
    return h.od
fn hodv(scope h HH) -> scope ?&D:
    return h.od
fn hop(scope h &HP) -> scope ?&D:
    return h.op.?.b
fn hch(scope h &HC) -> scope ?&D:
    switch h.ch:
        case .a |d|:
            return d
        else:
            return none
fn ood(scope o &?&D) -> scope ?&D:
    return o.*
fn unwr(scope o &?&D) -> scope &It:
    return &o.*.?.its[0]
fn main():
    c := md()
    e := md()
    k := 0
    h := HH{od: &c, d: md()}
    g := HH{od: &e, d: md()}
    v := &unwr(if (k == 0) &h.od else &g.od).ns[0]
    t := c.its
    t[0] = mk(100)
    junk := []int{7777, 7777, 7777, 7777, 7777, 7777, 7777, 7777}
    print(v.*)

--cytest: error
--CompileError: `unwr(if (k == 0) &h.od else &g.od)` can borrow into a list behind a borrow that an option or a case holds in what it is lent, which the call does not mark, so the borrow cannot be checked while a local or a loop keeps it. Keep that borrow in a local first.
--
--@MainPath():86:11:
--    v := &unwr(if (k == 0) &h.od else &g.od).ns[0]
--          ^~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~
--
