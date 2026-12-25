use test

-- `!=` negates `==` when `==` returns `bool`. A type whose `==` returns something else (an element-wise mask)
-- declares its own `!=`, and `a != b` calls it.

type V:
    d []float

fn (&V) `==`(o &V) -> []bool:
    var res []bool = {}
    for 0..self.d.len() |i|:
        res += self.d[i] == o.d[i]
    return res

fn (&V) `!=`(o &V) -> []bool:
    var res []bool = {}
    for 0..self.d.len() |i|:
        res += self.d[i] != o.d[i]
    return res

type P:
    x int

-- A template type declares them the same way.
type G[T Any]:
    v T

fn (&G[]) `==`(o &G[T]) -> []bool:
    return {self.v == o.v}

fn (&G[]) `!=`(o &G[T]) -> []bool:
    return {self.v != o.v}

fn main():
    a := V{d: {1.0, 5.0, 3.0}}
    b := V{d: {1.0, 2.0, 3.0}}
    test.eq_slice({true, false, true}, a == b)
    test.eq_slice({false, true, false}, a != b)

    -- A borrow on the left finds the method of the type it borrows.
    r := &a
    test.eq_slice({false, true, false}, r != b)

    -- A type without `!=` still negates its `==`.
    test.eq(true, P{x: 1} != P{x: 2})
    test.eq(false, P{x: 1} != P{x: 1})

    g1 := G[int]{v: 1}
    g2 := G[int]{v: 2}
    test.eq_slice({false}, g1 == g2)
    test.eq_slice({true}, g1 != g2)

--cytest: pass
