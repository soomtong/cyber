use test

-- A `sink` parameter takes a local away, but a member or an element of one is copied.
fn big(n int, c str) -> str:
    r := ''
    for 0..n |i|:
        r += c
    return r

type In:
    name str
fn (sink In) eat() -> int:
    return self.name.len()

type Rec:
    name str
    in   In
    n    int

fn eats(sink s str) -> int:
    t := 0
    for 0..3 |i|:
        t += s.len()
    return t
fn eats_inline(sink s str) -> int:
    return s.len()
fn eati(sink i In) -> int:
    return i.name.len()
fn eatl(sink xs []int) -> int:
    return xs.len()

a := Rec{name: big(3, 'ab'), in: In{name: big(2, 'i')}, n: 1}
b := a
test.eq(eats(b.name), 18)
test.eq(eats_inline(b.name), 6)
test.eq(eati(b.in), 2)
test.eq(b.in.eat(), 2)
test.eq(b.name, 'ababab')
test.eq(b.in.name, 'ii')
test.eq(a.name, 'ababab')

-- A member of a parameter.
fn via_param(r Rec) -> int:
    return eats_inline(r.name) + eati(r.in) + r.in.eat()
test.eq(via_param(a), 10)
test.eq(a.name, 'ababab')

-- An element, and a value behind a pointer.
xs := []str{big(2, 'x')}
test.eq(eats_inline(xs[0]), 2)
test.eq(xs[0], 'xx')
p := ^Rec{name: big(1, 'p'), in: In{name: big(1, 'q')}, n: 2}
test.eq(eats_inline(p.name) + p.in.eat(), 2)
test.eq(p.name, 'p')

-- A list member.
type L:
    xs []int
l := L{xs: {1, 2, 3}}
m := l
test.eq(eatl(m.xs), 3)
test.eq(m.xs, {1, 2, 3})

-- The whole local still moves.
c := big(2, 'c')
test.eq(eats_inline(c), 2)

-- Overloads, a global, an option payload, an operator.
fn ov(sink x str) -> int:
    return 1
fn ov(sink x In) -> int:
    return 2
test.eq(ov(a.name) + ov(a.in), 3)
test.eq(a.in.name, 'ii')

global g Rec = Rec{name: big(3, 'ab'), in: In{name: big(2, 'i')}, n: 1}
test.eq(eats_inline(g.name) + g.in.eat(), 8)
test.eq(g.name, 'ababab')

type O:
    name ?str
    in   ?In
o := O{name: big(2, 'o'), in: In{name: big(2, 'z')}}
test.eq(eats_inline(o.name.?) + eati(o.in.?) + o.in.?.eat(), 6)
test.eq(o.name.?, 'oo')

type V:
    s str
fn (sink V) `+`(sink other V) -> V:
    return V{s: self.s + other.s}
type HV:
    a V
    b V
hv := HV{a: V{s: big(2, 'a')}, b: V{s: big(2, 'b')}}
test.eq((hv.a + hv.b).s, 'aabb')
test.eq(hv.a.s, 'aa')

-- A `NoCopy` member of a local moves instead.
type Foo:
    with NoCopy
    a int
    s str
type FBox:
    f Foo
    n int
fn eatf(sink f Foo) -> int:
    return f.a
fb := FBox{f: Foo{a: 3, s: big(2, 'f')}, n: 1}
test.eq(eatf(fb.f), 3)
test.eq(fb.n, 1)

--cytest: pass
