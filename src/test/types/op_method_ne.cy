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

fn main():
    a := V{d={1.0, 5.0, 3.0}}
    b := V{d={1.0, 2.0, 3.0}}
    test.eq_slice({true, false, true}, a == b)
    test.eq_slice({false, true, false}, a != b)

    -- A borrow on the left finds the method of the type it borrows.
    r := &a
    test.eq_slice({false, true, false}, r != b)

    -- A type without `!=` still negates its `==`.
    test.eq(true, P{x=1} != P{x=2})
    test.eq(false, P{x=1} != P{x=1})

--cytest: pass
