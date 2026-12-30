-- At compile time, a number literal for a `?T` field takes the width of `T`, and `?T` values compare, as at runtime
-- (N-283). `P{z: 5}` for a `z ?i32` field was 'Expected type `?i32`, found `int`.', and `p.z == none' was
-- 'Unsupported ?int.'.
use test

type P:
    z ?i32
    f ?float
    b ?byte
    h ?r16
    g ?f32
    n ?i8

type Q:
    z ?int
    y ?i16
    s ?str

fn make() -> P:
    return P{z: 5, f: 2, b: 0x41, h: 7, g: 1.5, n: -3}

fn cmp() -> int:
    p := Q{z: none, y: -3, s: none}
    q := Q{z: 5, y: none, s: 'ab'}
    n := 0
    if p.z == none: n += 1
    if q.z != none: n += 10
    if q.z == 5: n += 100
    if p.y == -3: n += 1000
    if q.y == none: n += 10000
    if p.z != q.z: n += 100000
    if q.s == 'ab': n += 1000000
    if q.s != 'b': n += 10000000
    return n

fn locals() -> int:
    var a ?i32 = 5
    var c ?float = 3
    var g ?f32 = 1.5
    n := 0
    if a == 5: n += 1
    if c == 3.0: n += 10
    if g == 1.5: n += 100
    var e ?byte = 0o17
    var r ?r16 = 0xffff
    var m ?i8 = -128
    x := i32(5)
    if e == 15: n += 1000
    if r == 0xffff: n += 10000
    if m == -128: n += 100000
    if a == x: n += 1000000
    return n

const A = make()
const B = cmp()
const C = locals()

fn main():
    test.eq(5, A.z.?)
    test.eq(2.0, A.f.?)
    test.eq(byte(0x41), A.b.?)
    test.eq(r16(7), A.h.?)
    test.eq(f32(1.5), A.g.?)
    test.eq(-3, A.n.?)
    test.eq(cmp(), B)
    test.eq(11111111, B)
    test.eq(locals(), C)
    test.eq(1111111, C)
    -- At runtime, a `?f32` target reads a float literal as an `f32` too.
    var g ?f32 = 2.5
    test.eq(f32(2.5), g.?)

--cytest: pass
