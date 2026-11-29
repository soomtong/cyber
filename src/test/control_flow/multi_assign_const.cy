use test

-- A function with multiple assignments is evaluated at compile time for a `const`.
fn fib(n int) -> int:
    a, b := 0, 1
    for 0..n:
        a, b = b, a + b
    return a

const F = fib(10)
test.eq(55, F)
test.eq(55, fib(10))

-- Every right side is evaluated before the first value is stored: a swap.
fn swap_str() -> str:
    x, y := 'left', 'right'
    x, y = y, x
    return x + '|' + y

const S = swap_str()
test.eq('right|left', S)

-- A declaration reads the values stored by the assignment before it.
fn order() -> int:
    a, b := 1, 2
    a, b = b, a
    c, d := a + b, a
    return a * 1000 + b * 100 + c * 10 + d

const O = order()
test.eq(2132, O)

--cytest: pass
