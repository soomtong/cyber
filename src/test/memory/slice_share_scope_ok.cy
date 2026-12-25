-- The marks of a `scope` call end after the last use of its result, and a call before the borrow is no later call (N-172).
use t 'test'

global gr [][]int = {}

fn new() -> [][]int:
    rs := [][]int{}
    rs.append({1, 2, 3})
    gr = rs
    return rs

type P:
    k int
    p &int

fn pick(scope rs &[][]int) -> scope &int:
    return &rs[0][1]

fn chg() -> int:
    gr[0] = {5, 6}
    return 1

fn f(rs [][]int):
    r := pick(&rs)
    t.eq(2, r.*)
    gr[0] = {4, 5}
    p := P{k: chg(), p: &rs[0][1]}
    t.eq(6, p.p.*)
    gr[0] = {}
    t.eq(0, rs[0].len())

f(new())

-- A borrow through a parameter that is passed by value can be returned when it points outside of the parameter.
type S:
    s [&]int
    p &int

fn elem(scope s [&]int) -> scope &int:
    r := &s[1]
    return r

fn elem_of(scope s S) -> scope &int:
    r := &s.s[1]
    return if (s.s.len() > 1) r else s.p

fn rest(scope s S) -> scope S:
    n := S{s: s.s[1..], p: s.p}
    return n

xs := []int{1, 2, 3}
k := 9
t.eq(2, elem(xs.span()).*)
t.eq(2, elem_of(S{s: xs.span(), p: &k}).*)
t.eq(2, rest(S{s: xs.span(), p: &k}).s[0])

--cytest: pass
