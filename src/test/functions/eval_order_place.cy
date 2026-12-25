use test

-- A local, a field or a place behind a borrow on the left is read before the operands after it, also when one of
-- them changes it through a borrow (N-38).
type K:
    x int
    s str

fn (&&K) bump() -> int:
    self.x += 1
    return 0

fn (&K) bump_shared() -> int:
    self.x += 1
    return 0

fn inc(p &int) -> int:
    p.* += 1
    return 0

fn put(s &&str) -> str:
    s.* = 'zz'
    return 'b'

fn (&&K) via_self() -> int:
    return self.x + self.bump()

fn via_ptr(p &int) -> int:
    return p.* + inc(p)

fn via_field(p &K) -> int:
    return p.x + inc(&p.x)

-- A local and a field of a local.
k := K{x: 7, s: 'a'}
test.eq(k.x + k.bump(), 7)
test.eq(k.x, 8)
k = K{x: 7, s: 'a'}
test.eq(k.x + k.bump_shared(), 7)
n := 7
test.eq(n + inc(&n), 7)
n = 7
test.eq(n < inc(&n) + 8, true)

-- A borrow held in another local.
m := 7
p := &m
test.eq(m + inc(p), 7)
test.eq(m, 8)

-- A place behind a borrow.
k = K{x: 7, s: 'a'}
test.eq(k.via_self(), 7)
n = 7
test.eq(via_ptr(&n), 7)
k = K{x: 7, s: 'a'}
test.eq(via_field(&k), 7)

-- Elements of a literal and the start of a range.
n = 7
test.eq_slice([]int{n, inc(&n)}, {7, 0})
n = 7
r := n..(inc(&n) + 9)
test.eq(r.start, 7)

-- A managed value is copied: the later operand replaces it.
st := 'a'
xs := []str{st, put(&&st)}
test.eq(xs[0], 'a')
test.eq(st, 'zz')
k = K{x: 1, s: 'a'}
ys := []str{k.s, put(&&k.s)}
test.eq(ys[0], 'a')

-- An operand that nothing changes stays where it is.
a := 7
test.eq(a + inc(&n), 7)

-- An operand before the place keeps its order.
n = 7
test.eq_slice([]int{inc(&n), n, inc(&n)}, {0, 8, 0})
n = 7
test.eq(n + inc(&n) + n, 15)

-- A `for` range and the operator of a newtype.
type M(int):
    with Ops[`+`, `<`]

fn reset(p &M) -> M:
    p.* = M{100}
    return M{0}

fn first_of(n int) -> int:
    c := n
    for c..(inc(&c) + 9) |i|:
        return i
    return -1

test.eq(first_of(7), 7)
mm := M{7}
test.eq((mm + reset(&mm)).0, 7)

-- Inside a function, a call on the right alone does not copy the left, and a `NoCopy` value is compared in place.
type R:
    with NoCopy
    n int
    xs []int

fn (&R) `<`(o &R) -> bool:
    return self.n < o.n

fn mk() -> R:
    return R{n: 5, xs: {1}}

fn less() -> bool:
    a := R{n: 1, xs: {1, 2}}
    return a < mk()

test.eq(less(), true)

--cytest: pass
