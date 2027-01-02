use t 'test'

-- A loop over a span of a local borrow of an inner list (`for q.span() |x|`, `for v[1].span() |x|`), a span through a
-- borrow of a vector of borrows (`w[1].span()`) and a trait object of a place behind a local borrow run when the list
-- that the exclusive borrow changes is another one: the marks fail only for the same buffer (N-372).
type Sh trait:
    fn area() -> int

type Sq:
    with Sh
    n int

fn (&Sq) area() -> int:
    return self.n * self.n

fn sum(o &[][]int, p &&[]int) -> int:
    q := &o.*[1]
    v := [2]&[]int{&o.*[0], &o.*[1]}
    w := &v
    s := w[1].span()
    var n int = 0
    for q.span() |x|:
        p.* = {}
        n += x
    for v[1].span() |x|:
        p.* << x
        n += x
    return n + s[0]

fn areas(o &[][]Sq, p &&[]Sq) -> int:
    q := &o.*[1]
    var d &Dyn[Sh] = &q.*[0]
    p.* = {}
    return d.area()

xs := [][]int{{1, 5}, {2, 6}}
zs := [][]int{{7}}
t.eq(sum(&xs, &&zs[0]), 8 + 8 + 2)
t.eq(zs[0], {2, 6})
sq := [][]Sq{{Sq{n: 2}}, {Sq{n: 3}}}
other := [][]Sq{{Sq{n: 4}}}
t.eq(areas(&sq, &&other[0]), 9)

--cytest: pass
