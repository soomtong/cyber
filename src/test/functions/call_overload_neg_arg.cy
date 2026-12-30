-- `-x` of an `int` is an `int` for an overload, like `x` (N-282). The exact pass converted the operand to the
-- parameter type, so `fn h(a float)` won when it came first.
use test

fn n() -> int:
    return 5
fn h(a float) -> int:
    return -1
fn h(a int) -> int:
    return 1
fn q(a ?int) -> int:
    return 3
fn q(a int) -> int:
    return 4
fn k(a int) -> str:
    return 'int'
fn k(a i32) -> str:
    return 'i32'

type V:
    a int

fn V :: @init(a float) -> V:
    return V{a: 1}
fn V :: @init(a int) -> V:
    return V{a: 2}

fn (&V) m(a float) -> str:
    return 'float'
fn (&V) m(a int) -> str:
    return 'int'

fn ret(a i32) -> int:
    return -a * 1000000000

fn w() -> int:
    y := 5
    return h(-y)
const W = w()

fn main():
    x := 5
    test.eq(1, h(-x))
    test.eq(1, h(-n()))
    test.eq(1, h(x))
    test.eq(-1, h(-2.5))
    test.eq(1, h(-5))
    test.eq(4, q(-x))
    v := V{a: 1}
    test.eq('int', v.m(-x))
    test.eq(2, V(-x).a)
    test.eq(1, h(-v.a))
    c := true
    test.eq(1, h(if (c) -x else 0))
    x32 := i32(7)
    test.eq('i32', k(-x32))
    test.eq(1, W)
    test.eq(1, h(- -x))
    test.eq(1, h(-(-x)))
    test.eq(1, h(~x))
    test.eq(1, h(-(x * 2)))
    -- Not in an overloaded call, the operand still takes the target.
    var b float = -x
    test.eq(-5.0, b)
    test.eq(-7.5, -x * 1.5)
    test.eq(-3.0, 2.0 + -x)
    -- A narrower operand is still widened by the target.
    var i int = -x32 * 1000000000
    test.eq(-7000000000, i)
    test.eq(-7000000000, ret(7))
    xb := byte(3)
    var j int = -xb + 1
    test.eq(-2, j)

--cytest: pass
