use test

-- A template candidate of a compile-time call that does not match a later argument frees the arguments it took,
-- also a struct (N-311).
type S:
    a int
    b int
    c int
    d int
    e int
fn mks() -> S:
    return {a: 1, b: 2, c: 3, d: 4, e: 5}
fn ab() -> str:
    return 'a' + 'b'
fn v(a %T, b int) -> int:
    return 5
fn v(a %T, b str) -> int:
    return 6
const A = v(mks(), ab())
const B = v(?S(mks()), ab())
const C = v([2]S{mks(), mks()}, ab())

type Box:
    s S
fn (&Box) put(a %T, b int) -> int:
    return 7
fn (&Box) put(a %T, b str) -> int:
    return 8
fn boxed() -> int:
    box := Box{s: mks()}
    return box.put(mks(), ab())
const D = boxed()

-- A template method with a value receiver takes a copy of it (it was freed twice).
fn (Box) get(a %T, b int) -> int:
    return 9 + self.s.a
fn (Box) get(a %T, b str) -> int:
    return 10
fn by_value() -> int:
    box := Box{s: mks()}
    return box.get(mks(), 3) + box.get(mks(), ab()) + box.s.e
const E = by_value()

test.eq(6, A)
test.eq(6, B)
test.eq(6, C)
test.eq(8, D)
test.eq(25, E)

--cytest: pass
