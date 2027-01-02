use t 'test'

-- A borrow into a list of plain data behind a local borrow (`&q.*[0]`, `head(q)`, `vf(h)`, `&v[1].*[0]`) passed with
-- an exclusive borrow of another list runs: the mark of the buffer during the call fails only for the same buffer
-- (N-372).
type H:
    fs []float

fn head(scope r &[]int) -> scope &int:
    return &r.*[0]

fn vf(scope h &H) -> scope &float:
    return &h.fs[0]

fn usr(r &int, p &&[]int) -> int:
    p.* = {}
    junk := []int{99}
    return r.* + junk[0]

fn usrh(r &float, p &&[]float) -> float:
    p.* = {}
    return r.*

fn sum(o &[][]int, p &&[]int) -> int:
    q := &o.*[1]
    v := [2]&[]int{&o.*[0], &o.*[1]}
    a := usr(&q.*[0], p)
    b := usr(head(q), p)
    d := usr(&v[1].*[0], p)
    return a + b + d

fn sumh(hs &[]H, p &&[]float) -> float:
    h := &hs.*[0]
    return usrh(vf(h), p) + usrh(&h.fs[0], p)

xs := [][]int{{1, 5}, {2, 6}}
zs := [][]int{{7}}
t.eq(sum(&xs, &&zs[0]), 3 * (2 + 99))
hs := []H{H{fs: {1.5}}}
ks := []H{H{fs: {2.5}}}
t.eq(sumh(&hs, &&ks[0].fs), 3.0)

--cytest: pass
