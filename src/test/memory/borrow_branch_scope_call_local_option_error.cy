-- A `scope` call in a branch that unwraps the option parameter it is lent (`unw(oc)` of `oc := ?&D(&c)`) is an error: a
-- call does not follow the payload of an option in a local, which can hold a copy of one in a field (N-365 review).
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
type CH enum:
    case a &D
    case b int
type HC:
    ch CH
    d D
type HR:
    r !&D
type HP:
    op ?P2
fn hch(scope h &HC) -> scope &D:
    switch h.ch:
        case .a |x|:
            return x
        case .b |y|:
            return &h.d
fn hodd(scope h &HH) -> scope &D:
    return h.od.?
fn hop(scope h &HP) -> scope ?P2:
    return h.op
fn hopb(scope h &HP) -> scope &D:
    return h.op.?.b
fn idd(scope d &D) -> scope &D:
    return d
fn (scope &HH) mod() -> scope ?&D:
    return self.od
fn (scope &HH) modd() -> scope &D:
    return self.od.?
fn getd(scope h &HH) -> scope &D:
    return &h.d
fn unw(scope o ?&D) -> scope &D:
    return o.?
fn unw2(n int, scope o ?&D) -> scope &D:
    return o.?
fn hod2(h &HH, scope g &HH) -> scope &D:
    return g.od.?
type W:
    h &HH
fn wod(scope w W) -> scope &D:
    return w.h.od.?
type HL:
    hs [1]HH
fn hl0(scope x &HL) -> scope &D:
    return x.hs[0].od.?
type HX:
    h HH
    n int
type HH2:
    r ^D
fn main():
    c := md()
    e := md()
    cl := []D{md(), md()}
    k := 0
    h := HH{od: &c, d: md()}
    t := c.its
    oc := ?&D(&c)
    v := &dd(if (k == 0) unw(oc) else &e).ns[0]
    t[0] = mk(100)
    junk := []int{7777, 7777, 7777, 7777, 7777, 7777, 7777, 7777}
    print(v.*)

--cytest: error
--CompileError: `unw(oc)` in a branch of `if (k == 0) unw(oc) else &e` can return a borrow that its argument holds in an option or a case, which the checks cannot follow, so what the call returns from it cannot be checked. Keep the value of the branch expression in a local first.
--
--@MainPath():122:14:
--    v := &dd(if (k == 0) unw(oc) else &e).ns[0]
--             ^~~~~~~~~~~~~~~~~~~~~~~~~~~
--
