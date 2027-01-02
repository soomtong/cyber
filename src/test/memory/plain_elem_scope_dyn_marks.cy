use t 'test'

-- A trait object borrow beside a `scope` result needs no mark when no element of an inner list that the call is
-- lent implements the trait (`W{a: first(o), d: &sq}` for `o &[][]int`), N-343 review.
type Sh trait:
    fn area() -> int

type Sq:
    with Sh
    n int

fn (&Sq) area() -> int:
    return self.n * self.n

type W:
    a &int
    d &Dyn[Sh]

fn first(scope o &[][]int) -> scope &int:
    return &o.*[1][0]

fn show(o &[][]int, d &Dyn[Sh]) -> int:
    sq := Sq{n: 3}
    w := W{a: first(o), d: &sq}
    w2 := W{a: first(o), d: d}
    return w.d.area() + w.a.* + w2.d.area()

xs := [][]int{{1, 5}, {2, 6}}
s := Sq{n: 1}
t.eq(show(&xs, &s), 12)

--cytest: pass
