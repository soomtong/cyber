-- A compile-time struct with an `i16` or `r16` field. Making one panicked: 'Unsupported: Int .int' (N-281).
use test

type Box[T Any]:
    a T
    b str

type P:
    x i16
    y r16
    w [2]i16

fn f() -> int:
    q := Box[i16]{a: 1, b: 'x'}
    r := [2]Box[i16]{{a: 1, b: 'x'}, {a: 2, b: 'y'}}
    p := P{x: -3, y: 4, w: {6, 7}}
    if r[1].a != 2: return 0
    return int(q.a) + int(p.x) + int(p.y) + int(p.w[1])

const A = f()
const B P = P{x: -3, y: 4, w: {6, 7}}
const C = Box[r16]{a: 9, b: 'z'}

type Pick[T Any] const:
    q := [2]Box[T]{{a: 1, b: 'x'}, {a: 2, b: 'y'}}
    if q[1].a == 2:
        return ?Box[T]
    return T

fn main():
    test.eq(9, A)
    test.eq(-3, B.x)
    test.eq(7, B.w[1])
    test.eq(r16(9), C.a)
    test.eq(type.size(?Box[i16]), type.size(Pick[i16]))

--cytest: pass
