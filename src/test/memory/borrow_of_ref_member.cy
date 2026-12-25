use test

-- A member access through a borrow of a reference (`&^H`) or a borrow of a borrow takes every `.*` it needs (N-10).
type H:
    xs []int
    n  int
    o  ?int

fn (&H) get() -> int:
    return self.n

fn (&H) bump():
    self.n += 1

h := ^H{xs: {1, 2, 3}, n: 5, o: none}

hr := &h
test.eq(5, hr.n)
test.eq(2, hr.xs[1])
test.eq(5, hr.get())

-- Writes, compound assignments and element borrows.
hw := &&h
hw.bump()
hw.n = hw.n + 10
hw.n += 100
hw.xs[2] = 30
hw.xs[1] += 5
hw.o = 4
test.eq(116, h.n)
test.eq({1, 7, 30}, h.xs)
test.eq(4, hw.o.?)
hw.xs = {7}
test.eq({7}, h.xs)

-- An element borrow kept in a local.
hs := &h
e := &hs.xs[0]
e.* = 10
test.eq(10, h.xs[0])

-- A parameter of a borrow of a reference.
fn sum(b &^H) -> int:
    return b.n + b.get() + b.xs[0]
test.eq(242, sum(&h))

-- Three references deep.
p := &h
pp := &p
test.eq(116, pp.n)
test.eq(116, pp.get())
test.eq(pp.*.*.n, pp.n)

-- A field that holds a function is read from the receiver once.
type F:
    f fn(int) -> int

fn inc(a int) -> int:
    return a + 1

global made int = 0

fn mk() -> ^^F:
    made += 1
    return ^(^F{f: inc})

test.eq(2, mk().f(1))
test.eq(1, made)
test.eq(2, mk().*.f(1))
test.eq(2, made)

--cytest: pass
