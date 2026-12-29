-- Compile-time calls that are not ambiguous by design, checked like calls at run time (N-272).
use test

fn h(a int) -> int:
    return 1
fn h(a float) -> int:
    return 2
fn f(a str) -> int:
    return 3
fn f(a ?str) -> int:
    return 4
fn g(a ?str) -> int:
    return 5
fn g(a ??str) -> int:
    return 6
fn k(a int) -> int:
    return 7
fn k(a ?str) -> int:
    return 8
fn t(a type) -> int:
    return 9
fn t(a int) -> int:
    return 10
fn n() -> int:
    return 3

const A = h(1)
const B = h(1.5)
const C = f('x')
const D = g('x')
const E = k('a')
const F = k(if (true) 'a' else 'b')
const G = t(int)
const H = t(3)
const I = h(n())
-- An argument with a call is not evaluated by the check: the call runs as often as without it.
fn bump(n &&int) -> int:
    n.* += 1
    return n.*
fn w() -> int:
    n := 0
    x := h(bump(&&n))
    y := h(if (bump(&&n) > 0) 1 else 2)
    return n * 100 + x + y
const W = w()

fn main():
    test.eq(202, W)
    test.eq(202, w())
    test.eq(1, A)
    test.eq(2, B)
    test.eq(3, C)
    test.eq(5, D)
    test.eq(8, E)
    test.eq(8, F)
    test.eq(9, G)
    test.eq(10, H)
    test.eq(1, I)
    const L = f('y')
    test.eq(3, L)

--cytest: pass
