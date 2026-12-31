-- A call argument of an overloaded compile-time call runs once, whatever the order of the overloads, and its value
-- fits each candidate as the result of a call fits its target (N-274).
use test

fn bump(n &&int) -> int:
    n.* += 1
    return n.*

fn h1(a float) -> int:
    return -1
fn h1(a int) -> int:
    return a

fn h2(a int) -> int:
    return a
fn h2(a float) -> int:
    return -1

fn w1() -> int:
    n := 0
    x := h1(bump(&&n))
    return n * 100 + x

fn w2() -> int:
    n := 0
    x := h2(bump(&&n))
    return n * 100 + x

type P:
    x int
fn n3() -> int:
    return 3
fn ab() -> str:
    return 'a' + 'b'
fn mkp() -> P:
    return {x: 7}
fn f(a str) -> int:
    return 1
fn f(a float) -> int:
    return 2
fn o(a str) -> int:
    return 10
fn o(a ?int) -> int:
    return 11
fn q(a ?str) -> int:
    return 20
fn q(a int) -> int:
    return 21
fn pp(a int) -> int:
    return 30
fn pp(a P) -> int:
    return a.x
fn tt(a %T) -> int:
    return 40
fn tt(a str) -> int:
    return 41
fn ss(a int) -> str:
    return 'int'
fn ss(a str) -> str:
    return 'str ' + a

-- In parentheses, nested, and as the argument of a method.
fn wg() -> int:
    n := 0
    x := h1((bump(&&n)))
    return n * 100 + x

fn wn() -> int:
    n := 0
    x := h1(h1(bump(&&n)))
    return n * 100 + x

type Q:
    k int
fn (&Q) m(a float) -> int:
    return -1
fn (&Q) m(a int) -> int:
    return a + self.k

fn wm() -> int:
    n := 0
    q := Q{k: 10}
    x := q.m(bump(&&n))
    return n * 100 + x

-- The calls inside the argument match as usual: `1` takes the `float` parameter of `addf`.
fn addf(a int, b float) -> int:
    return a

fn wa() -> int:
    n := 0
    x := h1(addf(bump(&&n), 1))
    return n * 100 + x

-- Only template candidates: the first evaluates the argument, and each infers from its value (N-275).
fn t1(a %T) -> int:
    return 1
fn t1(a %T, b int) -> int:
    return 2

fn wt() -> int:
    n := 0
    x := t1(bump(&&n))
    return n * 100 + x

-- A call inside a larger argument runs once too, and a template candidate infers from its value (N-275).
fn tu(a str) -> int:
    return -1
fn tu(a %T) -> int:
    return 3
fn ut(a %T) -> int:
    return 4
fn ut(a str) -> int:
    return -1
type S2:
    name str
    tags [2]str
fn o4(a ?str) -> int:
    return 50
fn o4(a ?S2) -> int:
    return 2
fn bs(n &&int) -> str:
    n.* += 1
    return 'b'
fn hf(a float) -> int:
    return 1
fn hf(a str) -> int:
    return 2
fn wide() -> int:
    n := 0
    a := h1(bump(&&n) + 0)
    b := h1(-bump(&&n))
    c := pp(P{x: bump(&&n)})
    d := tu(bump(&&n))
    e := ut(bump(&&n))
    f := ss(ab() + 'cd')
    g := h1(mkp().x + bump(&&n))
    -- A literal in a field takes the type of the field.
    i := o4(S2{name: bs(&&n), tags: {bs(&&n), 'p'}})
    -- `as` without a type converts to each parameter, so it is matched by each candidate.
    j := hf(as mkp().x)
    return n * 1000 + a + b + c + d + e + f.len() + g + i + j

-- A `Code` parameter takes the expression, which is not evaluated.
fn c1(a Code) -> int:
    return 1
fn c1(a Code, b int) -> int:
    return 2
fn c2(a int, b Code) -> int:
    return 1
fn c2(a str, b Code) -> int:
    return 2

const W1 = w1()
const W2 = w2()
const WG = wg()
const WN = wn()
const WM = wm()
const WT = wt()
const WA = wa()
const WIDE = wide()
const C1 = c1(n3())
const C2 = c1(n3(), n3())
const C3 = c2(n3(), 1 + 2)
const C4 = c2('x', n3())
-- An `int` takes a `float` parameter, an `?int` one, and a `str` takes `?str`.
const A = f(n3())
const B = o(n3())
const C = q(ab())
const D = pp(mkp())
-- A template candidate infers from the value of the argument.
const E = tt(n3())
const F = tt(ab())
const G = ss(ab())

fn main():
    test.eq(101, W1)
    test.eq(101, w1())
    test.eq(101, W2)
    test.eq(101, w2())
    test.eq(101, WG)
    test.eq(101, wg())
    test.eq(101, WN)
    test.eq(101, wn())
    test.eq(111, WM)
    test.eq(111, wm())
    test.eq(wide(), WIDE)
    test.eq(8033, WIDE)
    test.eq(101, WA)
    test.eq(101, wa())
    test.eq(101, WT)
    test.eq(101, wt())
    test.eq(1, C1)
    test.eq(2, C2)
    test.eq(1, C3)
    test.eq(2, C4)
    test.eq(2, A)
    test.eq(11, B)
    test.eq(20, C)
    test.eq(7, D)
    test.eq(40, E)
    test.eq(41, F)
    test.eq('str ab', G)

--cytest: pass
