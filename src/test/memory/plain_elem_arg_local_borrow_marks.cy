use t 'test'

-- A borrow into a list of plain data behind a local borrow (`&q.*[0]`, `head(q)`, `vf(h)`, `&v[1].*[0]`) passed with
-- an exclusive borrow of another list runs: the mark of the buffer during the call fails only for the same buffer, and
-- the comparison of the place of the list only for the same list (N-372).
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

fn usrx(r &&int, p &&[]int) -> int:
    p.* = {}
    r.* += 1
    return r.*

type G:
    fs ?[]float
    vs [2][]float

fn gf(scope g &G) -> scope &float:
    return &g.fs.?[0]

fn gv(scope g &G) -> scope &float:
    return &g.vs[1][0]

fn usrg(r &float, p &&?[]float) -> float:
    p.* = none
    return r.*

-- An exclusive borrow of an element, a vector in a list and lists in an option or a vector of a struct.
fn more(o &&[][]int, w &[][][2]int, gs &[]G, p &&[]int, pg &&?[]float) -> float:
    q := &&o.*[1]
    a := usrx(&&q.*[0], p)
    k := &w.*[0]
    b := usr(&k.*[0][1], p)
    g := &gs.*[0]
    return float(a + b) + usrg(gf(g), pg) + usrg(gv(g), pg)

xs := [][]int{{1, 5}, {2, 6}}
zs := [][]int{{7}}
t.eq(sum(&xs, &&zs[0]), 3 * (2 + 99))
hs := []H{H{fs: {1.5}}}
ks := []H{H{fs: {2.5}}}
t.eq(sumh(&hs, &&ks[0].fs), 3.0)
var os [][]int = {{1}, {2}}
ws := [][][2]int{{{3, 4}}}
gs := []G{G{fs: {0.5}, vs: {{}, {0.25}}}}
var og ?[]float = []float{9.0}
t.eq(more(&&os, &ws, &gs, &&zs[0], &&og), 3.0 + 103.0 + 0.5 + 0.25)

--cytest: pass
