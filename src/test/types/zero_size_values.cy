use test

-- Values with no size other than structs: `[0]T`, `void`, a C union case whose payload has no size. Their code
-- runs, and nothing is stored.

global Count int = 0

fn note():
    Count += 1

type C cstruct:
    a int
    z [0]int

type U cunion:
    case i int
    case e [0]int

-- A C struct literal zeroes the field it leaves out, which has no size.
fn literal() -> int:
    c := C{a: 7}
    return c.a

-- A box of a value with no size: the value runs, the box holds nothing.
fn boxes() -> int:
    b := ^[0]int{}
    v := ^note()
    return b.*.len()

-- A closure that captures a value with no size: the capture is a box of it.
fn captures() -> int:
    z := [0]int{}
    var v void = note()
    g := fn() -> int:
        _ = v
        return z.len() + 2
    return g()

-- The case with no size zeroes the union.
fn union_case() -> int:
    u := U.e([0]int{})
    return u.i

-- A box of a union whose case has no size: the box is zeroed.
fn boxed_union() -> int:
    a := ^U.i(99)
    b := ^U.e([0]int{})
    note()
    return a.i + b.i

test.eq(literal(), 7)
test.eq(boxes(), 0)
test.eq(Count, 1)
test.eq(captures(), 2)
test.eq(Count, 2)
test.eq(union_case(), 0)
test.eq(boxed_union(), 99)
test.eq(Count, 3)

--cytest: pass
