use test

-- A compile-time call picks the overload that a runtime call picks: the one that does not wrap the argument in an
-- option, and a string literal as a string before a rune, in either declaration order.
fn f(a ?str) -> int:
    return 1
fn f(a str) -> int:
    return 2
fn k(a ?int) -> int:
    return 1
fn k(a int) -> int:
    return 2
fn m(a ?str) -> int:
    return 1
fn m(a int) -> int:
    return 2

fn w() -> int:
    s := 'x'
    return f(s) + f('x') * 10

const A = f('x')
const B = k(3)
const C = m('x')
const D = m(3)
const W = w()
test.eq(f('x'), A)
test.eq(k(3), B)
test.eq(m('x'), C)
test.eq(m(3), D)
test.eq(w(), W)
test.eq(22, W)

-- The other order: the string overload before the rune one.
fn f2(a int) -> int:
    return 1
fn f2(a str) -> int:
    return 2
fn m2(a int) -> int:
    return 2
fn m2(a ?str) -> int:
    return 1
fn p2(a ?str, b int) -> int:
    return 1
fn p2(a ?str, b str) -> int:
    return 2
const A2 = f2('x')
const C2 = m2('x')
const P2 = p2('x', 'y')
test.eq(f2('x'), A2)
test.eq(m2('x'), C2)
test.eq(p2('x', 'y'), P2)

-- The body of the picked overload wraps its own arguments as usual.
fn g(a ?str) -> int:
    return 7
fn q(a ?str) -> int:
    return 1
fn q(a str) -> int:
    return g('abc')
const Q = q('x')
test.eq(7, Q)

-- An overload after the one that matches is not resolved: its signature can name the constant.
fn r(a str) -> int:
    return 2
fn r(a ?[RN]int) -> int:
    return 1
const RN = r('x')
test.eq(2, RN)

-- A constant goes to the overload that its literal goes to.
const S = 'abc'
const T str = 'x'
const I int = 3
test.eq(2, f(S))
test.eq(2, f(T))
test.eq(2, k(I))
test.eq(2, f(T) + 0 * f(S))
const FS = f(S)
test.eq(2, FS)

--cytest: pass
