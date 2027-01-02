use t 'test'

-- What the marks of values that keep `scope` results let through (N-239 review): an option that holds none or a
-- borrow of a place outside the inner lists (`findn(o, 2)` of `&rs.*[i].n`), and a copy of a value read through such a
-- result (`W{i: xs0(o).*}`).
type R:
    n int
    xs []int

type W:
    p &int
    i int

fn findn(scope rs &[]R, n int) -> scope ?&int:
    for 0..rs.len() |i|:
        if rs.*[i].n == n:
            return &rs.*[i].n
    return none

fn xs0(scope rs &[]R) -> scope &int:
    return &rs.*[0].xs[0]

fn show(o &[]R, p &&[]int) -> int:
    r := findn(o, 2)
    q := findn(o, 7)
    z := 4
    w := W{p: &z, i: xs0(o).*}
    p.* = {}
    return r.?.* + w.p.* + w.i + (if (q == none) 10 else 0)

rs := []R{R{n: 1, xs: {1, 5}}, R{n: 2, xs: {2, 6}}}
ss := rs
t.eq(show(&ss, &&rs[0].xs), 2 + 4 + 1 + 10)

--cytest: pass
