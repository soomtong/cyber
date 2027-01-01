-- A call lent what a function returns out of the payload of its option parameter, given an option field
-- (`&dd(unw(h.od)).ns[0]`), can borrow into a list that no call marks (N-365 review).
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
fn unw(scope o ?&D) -> scope &D:
    return o.?
fn main():
    c := md()
    e := md()
    k := 0
    h := HH{od: &c, d: md()}
    v := &dd(unw(h.od)).ns[0]
    t := c.its
    t[0] = mk(100)
    junk := []int{7777, 7777, 7777, 7777, 7777, 7777, 7777, 7777}
    print(v.*)

--cytest: error
--CompileError: `dd(unw(h.od))` can borrow into a list behind a borrow that an option or a case holds in what it is lent, which the call does not mark, so the borrow cannot be checked while a local or a loop keeps it. Keep that borrow in a local first.
--
--@MainPath():43:11:
--    v := &dd(unw(h.od)).ns[0]
--          ^~~~~~~~~~~~~
--
