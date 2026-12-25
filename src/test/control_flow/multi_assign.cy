use test

-- Every right side is evaluated, from left to right, before the first value is stored.
a, b := 0, 1
for 0..10:
    a, b = b, a + b
test.eq(55, a)
test.eq(89, b)

-- A swap.
x, y := 'left', 'right'
x, y = y, x
test.eq('right', x)
test.eq('left', y)

-- The order of evaluation.
global calls []str = {}
fn note(s str, v int) -> int:
    calls += s
    return v
p, q := note('p', 1), note('q', 2)
test.eq_slice({'p', 'q'}, calls)
test.eq(3, p + q)

-- A literal takes the type of its target.
var i i32 = 0
var j i32 = 0
i, j = 3, -4
test.eq(i32(-1), i + j)

-- Fields and elements.
type Pt:
    x int
    y int
pt := Pt{x: 1, y: 2}
pt.x, pt.y = pt.y, pt.x
test.eq(2, pt.x)
test.eq(1, pt.y)
xs := []int{10, 20, 30}
xs[0], xs[2] = xs[2], xs[0]
test.eq_slice({30, 20, 10}, xs)

-- `NoCopy` values move: a swap of two `Array`s.
arr1 := Array[int]{1}
arr2 := Array[int]{2, 3}
arr1, arr2 = arr2, arr1
test.eq(2, arr1.len())
test.eq(1, arr2.len())

-- A declaration reads the names of an outer block before it declares its own.
outer_a, outer_b := 1, 2
begin:
    outer_a, outer_b := outer_b, outer_a
    test.eq(2, outer_a)
    test.eq(1, outer_b)
test.eq(1, outer_a)

-- In a function.
fn fib(n int) -> int:
    a, b := 0, 1
    for 0..n:
        a, b = b, a + b
    return a
test.eq(6765, fib(20))

-- A variable in parentheses or under a negation is read before the first value is stored.
g1, g2 := 1, 2
g1, g2 = (g2), (g1)
test.eq(2, g1)
test.eq(1, g2)
g1, g2 = g2, -(g1)
test.eq(1, g1)
test.eq(-2, g2)
g1, g2 = (-(g2)), (5)
test.eq(2, g1)
test.eq(5, g2)

-- A value that an overloaded `@set_index` takes: the second overload reads the value again.
type Bag:
    n int
    s str
fn (&&Bag) @set_index(i int, v int):
    self.n = v
fn (&&Bag) @set_index(i int, v str):
    self.s = v
fn bag_num() -> int:
    return 3
fn bag_str() -> str:
    return 'bag' + 'ged'
bag := Bag{n: 0, s: ''}
bag[0], bag[1] = bag_num(), bag_str()
test.eq(3, bag.n)
test.eq('bagged', bag.s)

-- A right side that is not a literal takes the type of its place, like a single assignment.
var k1 i32 = 1
var k2 i32 = 2
k1, k2 = k2 * 2, 10 + 1
test.eq(i32(4), k1)
test.eq(i32(11), k2)
pa := Pt{x: 1, y: 2}
pb := Pt{x: 3, y: 4}
pa, pb = {x: 9, y: 8}, pa
test.eq(9, pa.x)
test.eq(1, pb.x)
type Span:
    lo i32
    hi i32
fn (&&Span) flip():
    self.lo, self.hi = self.hi + 0, -self.lo
sp := Span{lo: 1, hi: 5}
sp.flip()
test.eq(i32(5), sp.lo)
test.eq(i32(-1), sp.hi)

-- A borrow on the right is bound to its owner, not to the hidden local that holds it.
bx := []int{1, 2}
by := []int{3}
br := &by
bq := 0
br, bq = &bx, 1
bz := []int{5}
test.eq(2, br.len())
test.eq(1, bz.len())
bs := &by
br, bs = bs, br
test.eq(1, br.len())
test.eq(2, bs.len())
type BorrowHolder:
    r &[]int
bh := BorrowHolder{r: &by}
bh.r, bq = &bx, 2
test.eq(2, bh.r.len())
fn swap_ex():
    m := []int{1}
    n := []int{2, 3}
    p, k := &&m, &&n
    p.append(5)
    p, k = k, p
    p.append(7)
    test.eq(2, m.len())
    test.eq(3, n.len())
swap_ex()

-- A field place takes the value that was evaluated first, also for `xs + ...`, and evaluates it once.
type ListHolder:
    xs []int
global tick_count int = 0
fn tick() -> []int:
    tick_count += 1
    return {tick_count}
lh := ListHolder{xs: {1}}
ln := 5
ln, lh.xs = 7, lh.xs + {ln}
test.eq(2, lh.xs.len())
test.eq(5, lh.xs[1])
lh.xs, ln = lh.xs + tick(), 0
test.eq(3, lh.xs.len())
test.eq(1, lh.xs[2])
test.eq(1, tick_count)

--cytest: pass