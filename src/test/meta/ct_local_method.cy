use test

type P:
    x int

fn (&P) get() -> int:
    return self.x * 2

fn (&P) reset():
    self.* = P{x: 0}

fn (P) twice() -> int:
    return self.x * 2

-- A method on a compile-time local.
fn churn(n int) -> int:
    s := 'ab'
    t := ''
    for 0..n |i|:
        t = s + s
    return t.len()

-- A `str` parameter has the methods of a string literal.
fn plen(s str) -> int:
    return s.len()

-- `&self` changes the local, `self` gets a copy.
fn reset() -> int:
    p := P{x: 5}
    n := p.get()
    p.reset()
    return n + p.x

fn copies() -> int:
    p := P{x: 5}
    q := p
    return p.twice() + q.twice()

-- A parameter is a variable as at run time.
fn add3(x int) -> int:
    x = x + 3
    return x

fn bump(p P) -> int:
    p.reset()
    return p.x

fn set1(a [3]int, n int) -> int:
    a[1] = n
    n += 1
    return a[1] + n

-- The right side declares compile-time names while `x` is assigned.
type Tag enum:
    case a int
    case b str

fn sw(x int, c Tag, p1 int, p2 int, p3 int, p4 int) -> int:
    x = switch c:
        case .a |v| => v + x
        case .b |s| => 0
    return x + p1 + p2 + p3 + p4

-- `s[i]`, and `str` methods written in Cyber that take `&str` (`last`).
fn at(s str) -> byte:
    return s[1]

const A = churn(3)
const B = plen('hello')
const C = reset()
const D = copies()
test.eq(4, A)
test.eq(5, B)
test.eq(10, C)
test.eq(20, D)

const E = add3(1)
const F = bump(P{x: 5})
const G = at('abc')
const I = set1([3]int(0), 4)
const J = sw(1, Tag.a(9), 1, 1, 1, 1)
const H = 'abc'.last()
test.eq(4, E)
test.eq(0, F)
test.eq(bump(P{x: 5}), F)
test.eq(byte('b'), G)
test.eq(9, I)
test.eq(14, J)
test.eq(byte('c'), H)

--cytest: pass
