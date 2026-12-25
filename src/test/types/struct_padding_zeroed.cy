use test

-- The bytes of a value that no field covers are zero: the padding after a narrow field, the rest of an
-- option payload, the rest of a choice after a smaller case. Read through a raw pointer, every word of
-- the value is defined.

type Mixed:
    a byte
    b int
    c byte

type Packed:
    a byte
    b byte
    c i32
    d Mixed

type Shape enum:
    case big [3]int
    case mid int
    case small byte
    case none

type U cunion:
    case big [3]int
    case i int

const M = Mixed{a: 1, b: 2, c: 3}

fn words(v &%T) -> [4]int:
    p := as[Ptr[int]] v
    var out [4]int = {-1, -1, -1, -1}
    for 0..type.size(T) / 8 |i|:
        out[i] = p[i]
    return out

-- Leaves -1 in the stack slots the next call reuses.
fn dirty() -> int:
    xs := [12]int{-1, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1}
    return xs[11]

fn make(b int) -> Mixed:
    return Mixed{a: 1, b: b, c: 3}

fn on_stack() -> [4]int:
    m := Mixed{a: 1, b: 2, c: 3}
    return words(&m)

fn returned() -> [4]int:
    m := make(2)
    m.c = 7
    return words(&m)

fn from_const() -> [4]int:
    m := M
    return words(&m)

fn packed() -> [4]int:
    p := Packed{a: 1, b: 2, c: 3, d: Mixed{a: 4, b: 5, c: 6}}
    return words(&p)

fn option() -> [4]int:
    o := ?byte(5)
    return words(&o)

fn small_case() -> [4]int:
    s := Shape.small(7)
    return words(&s)

fn word_case() -> [4]int:
    s := Shape.mid(7)
    return words(&s)

fn union_case() -> [4]int:
    u := U.i(7)
    return words(&u)

fn fails() -> ![3]int:
    return error.Bad

fn result_error() -> [4]int:
    r := fails()
    return words(&r)

fn empty_case() -> [4]int:
    s := Shape.none
    return words(&s)

_ = dirty()
test.eq(on_stack(), [4]int{1, 2, 3, -1})
_ = dirty()
test.eq(returned(), [4]int{1, 2, 7, -1})
_ = dirty()
test.eq(from_const(), [4]int{1, 2, 3, -1})
_ = dirty()
test.eq(packed()[0], 0x0000_0003_0000_0201)
_ = dirty()
test.eq(packed()[1], 4)
_ = dirty()
test.eq(option()[1], 5)
_ = dirty()
small := small_case()
test.eq(small[1], 7)
test.eq(small[2], 0)
test.eq(small[3], 0)
_ = dirty()
mid := word_case()
test.eq(mid[1], 7)
test.eq(mid[2], 0)
test.eq(mid[3], 0)
_ = dirty()
union := union_case()
test.eq(union[0], 7)
test.eq(union[1], 0)
test.eq(union[2], 0)
_ = dirty()
err := result_error()
test.eq(err[2], 0)
test.eq(err[3], 0)
_ = dirty()
empty := empty_case()
test.eq(empty[1], 0)
test.eq(empty[2], 0)
test.eq(empty[3], 0)

-- A heap value.
h := ^Mixed{a: 1, b: 2, c: 3}
q := as[Ptr[int]] h
test.eq(q[0], 1)
test.eq(q[2], 3)

--cytest: pass
