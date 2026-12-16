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
    h := Holder{n=1, r=R.p(&x)}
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

test.eq(42, via_local(20000))
test.eq(42, via_vector(40000))
test.eq(42, via_field(80000))
x := 42
test.eq(42, via_param(R.p(&x), 160000))
test.eq(12345, keep_int(300000))

--cytest: pass
