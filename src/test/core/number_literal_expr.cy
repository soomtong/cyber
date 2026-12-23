use test

-- An expression made of number literals only is computed as the type that is expected. A float does not reach the
-- literals beside a variable. The order of operands and overloads, and `const`, do not change the value (N-150 ~ N-152).

i := 7
f := 2.5

fn half(n int) -> float: return n / 2
fn only(x float) -> float: return x
fn seven() -> float: return 7 / 2

var a1 float = 7 / 2
test.eq(3.5, a1)
var a2 float = -(7 / 2)
test.eq(-3.5, a2)
var a3 ?float = 7 / 2
test.eq(3.5, a3.?)
var a4 f32 = 7 / 2
test.eq(f32(3.5), a4)
var a5 float = (7 / 2) / 2 * 2
test.eq(3.5, a5)
var a6 float = 7
test.eq(7.0, a6)
test.eq(3.5, only(7 / 2))
test.eq(3.5, seven())
test.eq(3.5, ([]float{7 / 2})[0])

-- N-151: a variable in the expression keeps the literals integers, on both sides.
var b1 float = 7 / 2 + i / 2
test.eq(6.0, b1)
var b2 float = i / 2 + 7 / 2
test.eq(6.0, b2)
var b3 float = 7 / 2 + i
test.eq(10.0, b3)
var b4 float = i + 7 / 2
test.eq(10.0, b4)
var b5 float = (if (i > 1) 7 else 8) / 2
test.eq(3.0, b5)

-- Without a type that is expected: a float literal makes the whole expression a float.
test.eq(3, 7 / 2)
test.eq(4.5, 1.0 + 7 / 2)
test.eq(4.5, 7 / 2 + 1.0)
test.eq(1.75, (7 / 2) / 2 * 1.0)
test.eq(4.25, (7 / 2) / 2 * 1.0 + f)

-- A literal expression takes the float type of the other operand.
test.eq(6.0, f + 7 / 2)
test.eq(6.0, 7 / 2 + f)
test.eq(8.75, f * (7 / 2))
test.eq(8.75, (7 / 2) * f)
test.eq(true, 3.5 == 7 / 2)
test.eq(true, 7 / 2 == 3.5)
test.eq(true, 7 / 2 > f + 0.75)
test.eq(true, f + 0.75 < 7 / 2)
f2 := 1.0
f2 += 7 / 2
test.eq(4.5, f2)

-- Also the type `f32`, whichever side the literal is on.
var g32 f32 = 3.0
fn bits(x float) -> int: return 64
fn bits(x f32) -> int: return 32
fn half32(x f32) -> f32: return 0.5 * x
test.eq(f32(1.5), half32(g32))
test.eq(32, bits(0.5 * g32))
test.eq(32, bits(g32 * 0.5))
test.eq(32, bits((1.0 / 2.0) * g32))
var s1 f32 = 1.0 + 2 * g32
test.eq(f32(7.0), s1)
var s2 f32 = 2.0 * g32 + 1.0
test.eq(f32(7.0), s2)
var s3 f32 = -0.5 * g32
test.eq(f32(-1.5), s3)
g32 += 0.5 * g32
test.eq(f32(4.5), g32)
var t32 f32 = 0.1
test.eq(true, t32 == 0.1)
test.eq(true, 0.1 == t32)
test.eq(false, 0.1 < t32)
test.eq(true, 1.0 / 10 == t32)
test.eq(true, 1.5 < i)

-- The operands of a bitwise operator are integers.
var c1 float = 1 << 3
test.eq(8.0, c1)
var c2 float = (1 << 3) / 16
test.eq(0.5, c2)
var c3 float = 4 / (1 << 3)
test.eq(0.5, c3)

-- N-150: a literal expression is an integer first, whichever overload is declared first.
fn g(x float) -> int: return 2
fn g(x int) -> int: return 1
fn h(x int) -> int: return 1
fn h(x float) -> int: return 2
fn og(x ?float) -> int: return 2
fn og(x ?int) -> int: return 1
test.eq(1, g(7 / 2))
test.eq(1, h(7 / 2))
test.eq(1, g(-7))
test.eq(1, g((7)))
test.eq(1, og(7 / 2))
test.eq(1, og(7))
test.eq(2, g(7 / 2 + 1.0))
test.eq(2, h(7.0 / 2))

-- A constant keeps its type in runtime code: for an overload, and beside an operator with another expected type.
const N = -7
const R i8 = 7
fn r(x r64) -> int: return 2
fn r(x int) -> int: return 1
fn w(x int) -> int: return 2
fn w(x i8) -> int: return 1
test.eq(1, g(N))
test.eq(1, og(N))
test.eq(1, r(N))
test.eq(1, w(R))
n := -7
var u1 r64 = n / 2
var u2 r64 = N / 2
test.eq(u1, u2)

-- N-152: `const` gives the same values.
const I = 7
const F = 2.5
const A1 float = 7 / 2
test.eq(3.5, A1)
const A2 float = -(7 / 2)
test.eq(-3.5, A2)
const B1 float = 7 / 2 + I / 2
test.eq(6.0, B1)
const C1 = 1.0 + 7 / 2
test.eq(4.5, C1)
const C2 = 7 / 2 + 1.0
test.eq(4.5, C2)
const D1 = 7 / 2 + F
test.eq(6.0, D1)
const D2 = F + 7 / 2
test.eq(6.0, D2)
const D3 = 7 / 2 == 3.5
test.eq(true, D3)
const E1 float = (1 << 3) / 16
test.eq(0.5, E1)
const G1 = g(7 / 2)
test.eq(1, G1)
const G2 = g(7 / 2 + 1.0)
test.eq(2, G2)
const H1 = half(7)
test.eq(3.0, H1)
test.eq(3.0, half(7))
const H2 = only(7 / 2)
test.eq(3.5, H2)
const F32 f32 = 0.1
const M1 = 0.1 == F32
test.eq(true, M1)
const M2 = 0.1 < F32
test.eq(false, M2)
const NT float = ~(7 % 4)
test.eq(-4.0, NT)
const OG = og(I)
test.eq(1, OG)
const K i8 = 3
const L = half(K)
test.eq(1.0, L)

--cytest: pass
