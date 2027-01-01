-- A part read out of a branch of literals (`(if (j == 0) P2{a: &e, b: &c} else P2{..}).b`) as the `scope` argument
-- marks what the branches hold (N-365 review).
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
fn d2(scope p P2) -> scope &It:
    return &p.b.its[0]
fn main():
    c := md()
    e := md()
    k := 0
    j := 0
    h := HH{od: &c, d: md()}
    hq := HP{op: P2{a: &c, b: &c}, n: 1}
    v := &dd((if (j == 0) P2{a: &e, b: &c} else P2{a: &e, b: &e}).b).ns[0]
    t := c.its
    t[0] = mk(100)
    junk := []int{7777, 7777, 7777, 7777, 7777, 7777, 7777, 7777}
    print(v.*)

--cytest: panic
--panic: Cannot change `t[0]` while a local borrows `c`, which shares its memory, because the borrow would point to freed memory. Change it after the last use of that local.
--
--[trace]
--@MainPath():47:5 main:
--    t[0] = mk(100)
--    ^
--@MainPath(): main
