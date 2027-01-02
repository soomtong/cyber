use t 'test'

-- What the marks of a slice of plain data in an element of a list let through (N-239 review):
-- - a write of an element through the span or the local borrow itself, since a write of plain data is not checked
-- - the release of the buffer after the last use of the borrow
-- - a release while the borrow points into another buffer of the same branch expression
fn show(o &[][]int, p &&[]int, k int) -> int:
    s := o.*[1].span()
    s[0] = 7
    n := s[0] + s[1]
    q := &o.*[k + 1]
    r := &q.*[1]
    total := n + r.*
    p.* = {}
    return total

fn pick(o &[][]int, p &&[]int, k int) -> int:
    r := if (k == 0) &o.*[0][0] else &o.*[1][0]
    p.* = {}
    return r.*

fn loops(o &[][]int, k int) -> int:
    sum := 0
    for o.*[k + 1].span() |x|:
        sum += x
    for firsts(&o.*[k + 1]) |x|:
        sum += x
    for (if (k == 0) o.*[1].span() else o.*[0].span()) |x|:
        sum += x
    q := &o.*[k + 1]
    s := q.*.span()
    r := first(o)
    return sum + s[0] + r.*

-- A branch that gives a borrow of another value marks that value, not the inner list.
fn other(o &[][]int, p &&[]int) -> int:
    n := 5
    r := if (n > 3) idn(&n) else first(o)
    p.* = {}
    return r.*

fn idn(scope n &int) -> scope &int:
    return n

fn firsts(scope xs &[]int) -> scope [&]int:
    return xs.span()

fn first(scope o &[][]int) -> scope &int:
    return &o.*[0][0]

xs := [][]int{{1, 5}, {2, 6}}
ys := xs
t.eq(show(&ys, &&xs[1], 0), 19)
t.eq(xs[1].len(), 0)

zs := [][]int{{1, 5}, {2, 6}}
ws := zs
t.eq(pick(&ws, &&zs[1], 0), 1)
t.eq(loops(&ws, -1), 6 + 6 + 6 + 1 + 1)
ms := [][]int{{1, 5}, {2, 6}}
ns := ms
t.eq(other(&ns, &&ms[1]), 5)

--cytest: pass
