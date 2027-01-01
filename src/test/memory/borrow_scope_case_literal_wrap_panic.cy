-- A function that lends an option literal made of its parameter (`return d3(?P2(p))`) is fine: the literal holds
-- what the caller lends (N-365 review).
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
fn f8(scope p P2) -> scope &It:
    return d3(?P2(p))
fn main():
    c := md()
    e := md()
    k := 0
    h := HH{od: &c, d: md()}
    v := &f8(P2{a: &c, b: &c}).ns[0]
    t := c.its
    t[0] = mk(100)
    junk := []int{7777, 7777, 7777, 7777, 7777, 7777, 7777, 7777}
    print(v.*)

--cytest: panic
--panic: Cannot change `t[0]` while a local borrows `c`, which shares its memory, because the borrow would point to freed memory. Change it after the last use of that local.
--
--[trace]
--@MainPath():45:5 main:
--    t[0] = mk(100)
--    ^
--@MainPath(): main
