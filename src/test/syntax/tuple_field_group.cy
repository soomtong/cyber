use test

type S(a, b int)
s := S{1, 2}
test.eq(s.a, 1)
test.eq(s.b, 2)

type S2(a, b int, c, d str)
s2 := S2{1, 2, 'abc', 'xyz'}
test.eq(s2.a, 1)
test.eq(s2.b, 2)
test.eq(s2.c, 'abc')
test.eq(s2.d, 'xyz')

-- A named field of an open result type. `f !int` is not the error union `f!int`.
type R(f !int)
r := R{f: 5}
test.eq(5, r.f!)

-- A newtype of a closed result type.
type E error:
    case a
type Res(E!int)
res := Res{7}
test.eq(7, res.0!)

--cytest: pass