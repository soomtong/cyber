-- A `scope` call in a branch that returns a borrow out of a payload that also owns memory (`h.o.?.d` of `o ?HB`,
-- `HB{d &D, xs []int}`) is an error (N-365 review).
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
type HH:
    od ?&D
    d D
type HP:
    op ?P2
    n int
type CH enum:
    case a &D
    case b int
type HC:
    ch CH
    n int
fn dd(scope p &D) -> scope &It:
    return &p.its[0]
fn idd(scope d &D) -> scope &D:
    return d
fn hod(scope h &HH) -> scope ?&D:
    return h.od
fn hodd(scope h &HH) -> scope &D:
    return h.od.?
fn d3(scope p ?P2) -> scope &It:
    return &p.?.b.its[0]
type HB:
    d &D
    xs []int
type HX:
    o ?HB
fn hb(scope h &HX) -> scope &D:
    return h.o.?.d
fn unw(scope o ?&D) -> scope &D:
    return o.?
fn mkp2(scope xs &[]D) -> scope P2:
    return P2{a: &xs[0], b: &xs[0]}
fn main():
    c := md()
    e := md()
    k := 0
    j := 0
    h := HH{od: &c, d: md()}
    hq := HP{op: P2{a: &c, b: &c}, n: 1}
    cl := []D{md(), md()}
    hx := HX{o: HB{d: &c, xs: {1}}}
    v := &dd(if (k == 0) hb(&hx) else &e).ns[0]
    t := c.its
    t[0] = mk(100)
    junk := []int{7777, 7777, 7777, 7777, 7777, 7777, 7777, 7777}
    print(v.*)

--cytest: error
--CompileError: `hb(&hx)` in a branch of `if (k == 0) hb(&hx) else &e` can return a borrow that its argument holds in an option or a case, which the checks cannot follow, so what the call returns from it cannot be checked. Keep the value of the branch expression in a local first.
--
--@MainPath():56:14:
--    v := &dd(if (k == 0) hb(&hx) else &e).ns[0]
--             ^~~~~~~~~~~~~~~~~~~~~~~~~~~
--
