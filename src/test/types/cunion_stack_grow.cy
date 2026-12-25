use test

-- A case of a `cunion` that holds a pointer into the stack (`R.p(&x)`) still points to its value after a call
-- grows the stack and moves it. The union has no tag, so every register that a case can hold a pointer in is
-- marked; a value that is not in the moved range, such as the integer case, is not changed.

type R cunion:
    case w i64
    case p Ptr[int]

type R2 cunion:
    case w i64
    case v [2]Ptr[int]

type S cstruct:
    w i64
    q Ptr[int]

-- A case whose pointer sits past offset 0.
type M cunion:
    case p Ptr[int]
    case s S

type Inner cunion:
    case w i64
    case s S

type Outer cunion:
    case f float
    case i Inner

type Ch enum:
    case none
    case r R

type Holder:
    n int
    r R

fn deep(n int) -> int:
    if n == 0:
        return 0
    a := n
    b := n
    c := n
    return deep(n - 1) + a - b + c - n + 1

fn via_local(n int) -> int:
    x := 41
    r := R.p(&x)
    d := deep(n)
    x += 1
    return r.p.* + d - n

fn via_vector(n int) -> int:
    x := 1
    y := 40
    r := R2.v([2]Ptr[int]{&x, &y})
    d := deep(n)
    y += 1
    return r.v[0].* + r.v[1].* + d - n

fn via_field(n int) -> int:
    x := 41
    h := Holder{n: 1, r: R.p(&x)}
    d := deep(n)
    x += h.n
    return h.r.p.* + d - n

fn via_param(r R, n int) -> int:
    d := deep(n)
    return r.p.* + d - n

fn keep_int(n int) -> int:
    r := R.w(12345)
    d := deep(n)
    return r.w + d - n

fn mixed_case(n int) -> int:
    x := 41
    m := M.s(S{w: 7, q: &x})
    d := deep(n)
    x += 1
    return m.s.q.* + m.s.w - 7 + d - n

fn in_vector(n int) -> int:
    x := 1
    y := 40
    v := [3]R{R.w(5), R.p(&x), R.p(&y)}
    d := deep(n)
    y += 1
    return v[1].p.* + v[2].p.* + v[0].w - 5 + d - n

fn in_option(n int) -> int:
    x := 41
    var o ?R = R.p(&x)
    d := deep(n)
    x += 1
    return o.?.p.* + d - n

fn nested(n int) -> int:
    x := 41
    o := Outer.i(Inner.s(S{w: 1, q: &x}))
    d := deep(n)
    x += 1
    return o.i.s.q.* + d - n

fn in_choice(n int) -> int:
    x := 41
    c := Ch.r(R.p(&x))
    d := deep(n)
    x += 1
    switch c:
        case .r |r|:
            return r.p.* + d - n
        else:
            return -1

test.eq(42, via_local(20000))
test.eq(42, via_vector(40000))
test.eq(42, via_field(80000))
x := 42
test.eq(42, via_param(R.p(&x), 160000))
test.eq(12345, keep_int(300000))
test.eq(42, mixed_case(20000))
test.eq(42, in_vector(40000))
test.eq(42, in_option(80000))
test.eq(42, nested(20000))
test.eq(42, in_choice(40000))

--cytest: pass
