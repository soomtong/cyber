use test

-- Struct locals, fields and `init` in functions that run their own code (with `-Dno-inline` the code
-- generated through the MIR, `src/mir_bc.zig`).

type Vec2:
    x float
    y float

-- Fields smaller than a register are reached through the local's address.
type Pair:
    a i32
    b i32
    c int

type Box:
    v Vec2
    n int

fn add(a Vec2, b Vec2) -> Vec2:
    r := Vec2{x: a.x + b.x, y: a.y + b.y}
    r.x += 1.0
    return r

v := add({x: 1, y: 2}, {x: 3, y: 4})
test.eq(v.x, 5.0)
test.eq(v.y, 6.0)

-- Every field is read before one is written.
fn swap(p Vec2) -> Vec2:
    q := p
    q = {x: q.y, y: q.x}
    return q

w := swap({x: 1, y: 2})
test.eq(w.x, 2.0)
test.eq(w.y, 1.0)

fn pair(a i32, b i32) -> Pair:
    p := Pair{a: a, b: b, c: 3}
    p.b = p.b + 1
    p.a = p.a * 2
    return p

p := pair(5, 6)
test.eq(p.a, 10)
test.eq(p.b, 7)
test.eq(p.c, 3)

fn swap_pair(p Pair) -> Pair:
    q := p
    q = {a: q.b, b: q.a, c: q.c}
    return q

q := swap_pair(p)
test.eq(q.a, 7)
test.eq(q.b, 10)

-- Fields behind a borrow.
fn via_ptr(p &&Box) -> float:
    p.v.y = 10.0
    p.n += 1
    p.v = {x: p.v.y, y: p.v.x}
    return p.v.x + p.v.y + float(p.n)

b := Box{v: {x: 1, y: 2}, n: 3}
test.eq(via_ptr(&&b), 15.0)
test.eq(b.n, 4)
test.eq(b.v.x, 10.0)
test.eq(b.v.y, 1.0)

-- A field of a call's result.
fn first(a Vec2) -> float:
    return add(a, a).x

test.eq(first({x: 2, y: 0}), 5.0)

-- A field argument is read before the arguments after it run.
fn setx(p &&Vec2, x float) -> float:
    p.x = x
    return 0.5

fn two(a float, b float) -> float:
    return a * 10.0 + b

fn order() -> float:
    s := Vec2{x: 1, y: 2}
    return two(s.x, setx(&&s, 7))

test.eq(order(), 10.5)

-- The same for the fields of an `init`.
fn order_init() -> Vec2:
    s := Vec2{x: 1, y: 2}
    return {x: s.x, y: setx(&&s, 7)}

o := order_init()
test.eq(o.x, 1.0)
test.eq(o.y, 0.5)

-- A struct stored behind a pointer and loaded from it.
fn store(p &&Pair, v Pair):
    p.* = v

fn load(p &Pair) -> Pair:
    return p.*

r := Pair{a: 1, b: 2, c: 3}
store(&&r, {a: 4, b: 5, c: 6})
test.eq(load(&r).b, 5)

-- A pointer in a field of the destination is read when the value is stored, after the value: the call changes it.
type Cell:
    n int

type Holder:
    p Ptr[Cell]

fn seth(h &&Holder, q Ptr[Cell]) -> int:
    h.p = q
    return 9

fn set_field(a Ptr[Cell], b Ptr[Cell]):
    h := Holder{p: a}
    h.p.n = seth(&&h, b)

fn set_deref(a Ptr[Cell], b Ptr[Cell]):
    h := Holder{p: a}
    h.p.* = Cell{n: seth(&&h, b)}

fn add_field(a Ptr[Cell], b Ptr[Cell]):
    h := Holder{p: a}
    h.p.n += seth(&&h, b)

c1 := Cell{n: 1}
c2 := Cell{n: 2}
set_field(*c1, *c2)
test.eq(c1.n, 1)
test.eq(c2.n, 9)
c2.n = 2
set_deref(*c1, *c2)
test.eq(c1.n, 1)
test.eq(c2.n, 9)
c2.n = 2
-- The old pointer is read for the `+`, the new one is written.
add_field(*c1, *c2)
test.eq(c1.n, 1)
test.eq(c2.n, 10)

--cytest: pass
