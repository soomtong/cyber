use test

-- Pops in ascending order, from an initializer and from pushes.
h := Heap[int]{5, 3, 8, 1, 9, 2, 7, 3}
test.eq(h.len(), 8)
test.eq(h.peek().?, 1)
h.push(4)
h.push(0)
var out []int = {}
while h.pop() |x|:
    out += x
test.eq_slice(out, []int{0, 1, 2, 3, 3, 4, 5, 7, 8, 9})
test.eq(h.len(), 0)
test.eq(h.pop(), none)
test.eq(h.peek(), none)

-- Empty and one element.
var e Heap[str] = {}
test.eq(e.len(), 0)
e.push('b')
test.eq(e.peek().?, 'b')
e.push('a')
e.push('c')
test.eq(e.pop().?, 'a')
test.eq(e.pop().?, 'b')
test.eq(e.pop().?, 'c')
test.eq(e.pop(), none)

-- Clear.
c := Heap[int]{3, 2, 1}
c.clear()
test.eq(c.len(), 0)
c.push(7)
test.eq(c.pop().?, 7)

-- A struct ordered by a field, and the other way round.
type Step:
    dist  int
    place str

fn (&Step) `<`(o &Step) -> bool:
    return self.dist < o.dist

q := Heap[Step]{{dist: 7, place: 'b'}, {dist: 9, place: 'c'}}
q.push({dist: 2, place: 'a'})
test.eq(q.pop().?.place, 'a')
test.eq(q.pop().?.place, 'b')
test.eq(q.pop().?.place, 'c')

type Big:
    n int

fn (&Big) `<`(o &Big) -> bool:
    return self.n > o.n

g := Heap[Big]{{n: 1}, {n: 5}, {n: 3}}
test.eq(g.pop().?.n, 5)
test.eq(g.pop().?.n, 3)

-- Many elements, against a sort.
var xs []int = {}
for 0..500 |i|:
    xs += (i * 7919) % 503
many := Heap[int]{}
for xs |x|:
    many.push(x)
xs.sort()
var a []int = {}
while many.pop() |x|:
    a += x
test.eq_slice(a, xs)

--cytest: pass
