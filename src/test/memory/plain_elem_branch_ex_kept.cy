use t 'test'

-- A local that keeps an exclusive borrow of either branch into a list of plain data behind a borrow that a local holds
-- marks the list once, with a shared mark that only keeps its buffer (N-372, rev384). Two exclusive marks, one for each
-- branch, made it panic: 'Cannot borrow `q.*[1]` exclusively while a local borrows `q.*[0]`, ...'.
type W:
    r &&int

fn show(o &&[][]int, k int):
    q := &&o.*[1]
    r := if (k > 0) &&q.*[0] else &&q.*[1]
    r.* = 10
    t.eq(r.*, 10)

fn show_lit(o &&[][]int, k int):
    q := &&o.*[1]
    w := W{r: if (k > 0) &&q.*[1] else &&q.*[0]}
    w.r.* = 20

fn show_same(o &&[][]int, k int):
    q := &&o.*[1]
    same := if (k > 0) &&q.*[0] else &&q.*[0]
    same.* += 1

xs := [][]int{{1, 5}, {2, 6}}
show(&&xs, 1)
show_lit(&&xs, 1)
show_same(&&xs, 1)
t.eq(xs[1][0], 11)
t.eq(xs[1][1], 20)

-- A value whose vector or option holds borrows of locals (`B{v: {&x, &y}}`) lends no list, whatever its type could
-- hold, so a `scope` call lent it goes with an exclusive argument (rev384). It was refused: '`hq(&b)` can point into a
-- list behind a borrow that a vector, an option or a case holds ...'.
type B:
    v [2]&int
    o ?&int

fn hq(scope b &B) -> scope &int:
    return b.v[1]

fn ho(scope b &B) -> scope &int:
    return b.o.?

fn usr(r &int, p &&[]int) -> int:
    p.* = {}
    return r.*

x := 1
y := 2
b := B{v: {&x, &y}, o: &x}
zs := []int{3}
t.eq(usr(hq(&b), &&zs), 2)
t.eq(usr(ho(&b), &&zs), 1)

type BL:
    v [2]&[]int

fn hl(scope b &BL) -> scope &int:
    return &b.v[1].*[0]

a := []int{1}
c := []int{2}
bl := BL{v: {&a, &c}}
ws := [][]int{{3}}
t.eq(usr(hl(&bl), &&ws[0]), 2)

--cytest: pass
