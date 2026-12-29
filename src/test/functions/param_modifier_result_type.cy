use test

-- A parameter after `sink`, `scope` or `const` is named like any other, also when its type starts with `!` or `?`
-- (`sink x !int`): the name did not end at the space, and the `!` made it a postfix operator (N-263).
type E error:
    case bad
type R:
    n int
fn a(sink x !int) -> int:
    return x !else 0
fn b(sink x E!int) -> int:
    return x !else 0
fn c(sink x ?int) -> int:
    return x ?else 0
fn d(sink x !int, sink y ?int) -> int:
    return (x !else 0) + (y ?else 0)
fn (&R) add(sink x !int) -> int:
    return self.n + (x !else 0)
fn R::make(sink x !int) -> R:
    return R{n: x !else 0}
fn e(const N !int) -> int:
    return 7
test.eq(3, a(3))
test.eq(0, a(error.bad))
test.eq(4, b(4))
test.eq(0, b(E.bad))
test.eq(5, c(5))
test.eq(0, c(none))
test.eq(9, d(4, 5))
r := R{n: 1}
test.eq(3, r.add(2))
test.eq(6, R.make(6).n)
f := fn(sink x !int) -> int:
    return x !else 0
test.eq(8, f(8))
g := fn(sink x ?int, sink y E!int) -> int:
    return (x ?else 0) + (y !else 0)
test.eq(3, g(1, 2))
fn sc(scope x !int) -> int:
    return (x !else 0) + 1
test.eq(3, sc(2))
fn ml(
    sink x !int,
    scope y ?int,
    const N int,
) -> int:
    return x !else 0
test.eq(4, ml(4, none, 0))
type Area trait:
    fn area(sink x !int) -> int
fn (&R) area(sink x !int) -> int:
    return x !else 0
test.eq(5, r.area(5))
var h fn(sink !int) -> int = a
test.eq(2, h(2))
var k fn(sink ?int) -> int = c
test.eq(1, k(1))
--cytest: pass
