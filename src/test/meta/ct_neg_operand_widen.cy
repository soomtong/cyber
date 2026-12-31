use test

-- The operand of a `-` or a `~` takes the expected number type at compile time as at runtime (N-316).
fn g32() -> i32:
    return 3
fn gb() -> byte:
    return 3
fn k(a int) -> int:
    return a
fn k(a str) -> int:
    return 2
fn kf(a float) -> float:
    return a
fn h(a float) -> int:
    return 1
fn h(a i32) -> int:
    return 2

fn w1() -> int:
    return k(-g32() * 1000000000)
fn w2() -> int:
    return k(~g32() * 1000000000)
fn w3() -> int:
    return k((-g32()) * 1000000000 + -gb() * 3)
fn w4() -> float:
    return kf(-g32()) + kf(-gb())
fn w5() -> int:
    -- The argument of the exact pass is not converted: `-g32()` is an `i32`.
    return h(-g32())

fn w6(i i32) -> int:
    -- A parameter in parentheses is the argument of the exact pass too.
    return h((-i)) * 1000 + h(((- -i))) * 100 + h(-(-i)) * 10 + h(- - -i)
fn w7() -> int:
    m := i32(-2147483647) - 1
    return - -m
fn w8() -> float:
    return kf(1.5 * -gb()) + kf(- -gb())

const W1 = w1()
const W2 = w2()
const W3 = w3()
const W4 = w4()
const W5 = w5()
test.eq(-3000000000, W1)
test.eq(W1, w1())
test.eq(-4000000000, W2)
test.eq(W2, w2())
test.eq(-3000000009, W3)
test.eq(W3, w3())
test.eq(-6.0, W4)
test.eq(W4, w4())
test.eq(2, W5)
test.eq(W5, w5())
const W6 = w6(3)
const W7 = w7()
const W8 = w8()
test.eq(W6, w6(3))
test.eq(-2147483648, W7)
test.eq(W7, w7())
test.eq(-1.5, W8)
test.eq(W8, w8())

--cytest: pass
