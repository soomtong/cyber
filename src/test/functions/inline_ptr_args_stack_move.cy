use test

-- Inlined calls with pointer arguments (`&T`, `&&T`, `Ptr[T]`, `?&T`, `&Dyn`) evaluated into their parameters while a
-- later argument moves the stack (`mir_lower.lowerInline`).

fn rec(n int) -> int:
    if n == 0: return 0
    k := 0
    while k < 1:
        k += 1
    return rec(n - 1) + k

type Shape trait:
    fn area() -> int
type Sq:
    with Shape
    n int
fn (&Sq) area() -> int:
    return self.n * self.n

type V:
    x int
    y int

#[inline]
fn ex(p &&int, n int) -> int:
    p.* += n
    return p.*
#[inline]
fn ex2(n int, p &&V, q &V) -> int:
    p.x += n + q.y
    return p.x
#[inline]
fn dy(s &Dyn[Shape], n int) -> int:
    return s.area() + n
#[inline]
fn dy2(n int, s &Dyn[Shape], m int) -> int:
    return s.area() + n + m
#[inline]
fn op(o ?&int, n int) -> int:
    if o |p|:
        return p.* + n
    return n
#[inline]
fn op2(n int, o ?&int, q ?Ptr[int]) -> int:
    return o.?.* + n + q.?.*
#[inline]
fn mix(a &int, b Ptr[int], c &&int, n int) -> int:
    c.* += a.* + b.* + n
    return c.*
#[inline]
fn fwd(a &int, b Ptr[int], c &&int, n int) -> int:
    return mix(as[&int] b, as[Ptr[int]] a, c, n)
#[inline]
fn fwd2(a Ptr[int], n int, b &&int) -> int:
    q := as[&int] a
    r := rec(n)
    return fwd(q, a, b, r - n) + q.*

fn work(out ^int, k int) -> void:
    x := 42
    y := 1
    v := V{x: 1, y: 2}
    s := Sq{n: 3}
    d := 20000
    out.* = switch k:
        case 0 => ex(&&x, rec(d)) - d
        case 1 => ex2(rec(d), &&v, &V{x: 3, y: 2}) - d
        case 2 => dy(&s, rec(d)) - d
        case 3 => dy2(rec(d), &s, rec(d * 2)) - 3 * d
        case 4 => op(&x, rec(d)) - d
        case 5 => op2(rec(d), &x, *y) - d
        case 6 => mix(&x, *v.x, &&y, rec(d)) - d
        case 7 => fwd(&x, *v.x, &&y, rec(d)) - d
        case 8 => fwd2(*x, d, &&y)
        case 9 => fwd2(as[Ptr[int]] &x, d + rec(d) - d, &&y) + rec(d * 2) - d * 2 + x + y
        else => -1

res := ''
for 0..10 |k|:
    out := ^0
    f := fiber work(out, k)
    _ = f.resume()
    res = res + '%{k} %{out.*};'
test.eq(res, '0 42;1 3;2 9;3 9;4 42;5 43;6 44;7 44;8 127;9 254;')

-- The main stack too.
x := 5
y := 6
test.eq(fwd2(*x, 30000, &&y), 21)
z := 7
test.eq(mix(&x, *z, &&y, rec(60000)) - 60000, 28)

--cytest: pass
