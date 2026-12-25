use test

-- A `&&self` method at compile time changes a local, a parameter or a temporary value.
type P:
    x int
    s str

fn (&&P) set(n int):
    self.* = P{x: n, s: 'q'}

fn (&P) name() -> str:
    return self.s

fn (&P) getx() -> int:
    return self.x

fn (P) own() -> int:
    return self.x

-- `&&self` passes on as `&self` or as a copy.
fn (&&P) via() -> int:
    return self.getx() + self.own()

type O:
    p P
    n int

fn (&&O) setp(n int):
    self.p.set(n)

-- A struct with a borrow field.
type BP:
    p &P
    n int

fn (&P) viab() -> int:
    b := BP{p: self, n: 1}
    return b.p.getx() + b.n

-- The index of a receiver that is not a place is evaluated once.
type Ctr:
    n int

fn (&&Ctr) inc() -> int:
    self.* = Ctr{n: self.n + 1}
    return self.n - 1

fn once() -> int:
    c := Ctr{n: 0}
    a := [2]P{P{x: 1, s: 'a'}, P{x: 2, s: 'b'}}
    _ = a[c.inc()].x.fmt()
    return c.n

-- A field or an element is changed in place.
fn parts() -> int:
    o := O{p: P{x: 1, s: 'a'}, n: 2}
    o.p.set(9)
    a := [2]P{P{x: 1, s: 'a'}, P{x: 2, s: 'b'}}
    a[1].set(7)
    o.setp(o.p.x + 1)
    return o.p.x * 100 + a[1].x * 10 + a[0].x

fn twice() -> int:
    p := P{x: 3, s: 'a'}
    return p.via()

fn local() -> int:
    p := P{x: 5, s: 'abc'}
    p.set(1)
    t := p.name()
    p.set(2)
    return t.len() + p.x

fn param(p P) -> int:
    p.set(4)
    return p.x + p.s.len()

fn temp() -> int:
    P{x: 5, s: 'abc'}.set(3)
    return 1

const A = local()
const B = param(P{x: 1, s: 'abc'})
const C = temp()
const D = parts()
const E = twice()
const F = P{x: 4, s: 'a'}.viab()
const G = once()
test.eq(local(), A)
test.eq(param(P{x: 1, s: 'abc'}), B)
test.eq(3, A)
test.eq(5, B)
test.eq(1, C)
test.eq(parts(), D)
test.eq(1071, D)
test.eq(6, E)
test.eq(5, F)
test.eq(once(), G)
test.eq(1, G)

--cytest: pass
