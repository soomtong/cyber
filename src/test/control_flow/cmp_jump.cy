use test

-- A comparison before a jump is one instruction with the jump, forward for a branch and backward at the end of a loop.
-- Each condition is tested with both outcomes, as a branch and as a value, with registers and with constants.
fn text(xs []bool) -> str:
    res := ''
    for xs |x|:
        res = res + if (x) '1' else '0'
    return res

fn ints(a int, b int) -> str:
    res := []bool{}
    r := false
    r = false
    if a < b:
        r = true
    res.append(r)
    r = false
    if a <= b:
        r = true
    res.append(r)
    r = false
    if a > b:
        r = true
    res.append(r)
    r = false
    if a >= b:
        r = true
    res.append(r)
    r = false
    if a == b:
        r = true
    res.append(r)
    r = false
    if a != b:
        r = true
    res.append(r)
    return text(res)

test.eq('110001', ints(-2, 1))
test.eq('001101', ints(1, -2))
test.eq('010110', ints(-7, -7))
test.eq('110001', ints(-9223372036854775807 - 1, 9223372036854775807))

-- The constants around the ends of the 16-bit immediate. `<=` and `>` use the constant plus one.
fn edges(a int) -> str:
    res := []bool{}
    r := false
    r = false
    if a < 32767:
        r = true
    res.append(r)
    r = false
    if a <= 32767:
        r = true
    res.append(r)
    r = false
    if a > 32766:
        r = true
    res.append(r)
    r = false
    if a > 32767:
        r = true
    res.append(r)
    r = false
    if a >= 32768:
        r = true
    res.append(r)
    r = false
    if a == 32768:
        r = true
    res.append(r)
    r = false
    if a < -32768:
        r = true
    res.append(r)
    r = false
    if a <= -32769:
        r = true
    res.append(r)
    r = false
    if a != -32768:
        r = true
    res.append(r)
    r = false
    if -32768 == a:
        r = true
    res.append(r)
    r = false
    if 5 < a:
        r = true
    res.append(r)
    r = false
    if 5 >= a:
        r = true
    res.append(r)
    return text(res)

test.eq('110000001010', edges(32766))
test.eq('011000001010', edges(32767))
test.eq('001111001010', edges(32768))
test.eq('110000000101', edges(-32768))
test.eq('110000111001', edges(-32769))
test.eq('110000001001', edges(5))
test.eq('110000001010', edges(6))

-- A comparison with a NaN is false, also when the jump tests the opposite.
fn floats(a float, b float) -> str:
    res := []bool{}
    r := false
    r = false
    if a < b:
        r = true
    res.append(r)
    r = false
    if a <= b:
        r = true
    res.append(r)
    r = false
    if a > b:
        r = true
    res.append(r)
    r = false
    if a >= b:
        r = true
    res.append(r)
    r = false
    if a == b:
        r = true
    res.append(r)
    r = false
    if a != b:
        r = true
    res.append(r)
    r = false
    if not (a < b):
        r = true
    res.append(r)
    r = false
    if not (a >= b):
        r = true
    res.append(r)
    return text(res)

nan := 0.0 / 0.0
test.eq('11000101', floats(1.5, 2))
test.eq('00110110', floats(2, 1.5))
test.eq('01011010', floats(0.0, -0.0))
test.eq('00000111', floats(nan, 1))
test.eq('00000111', floats(1, nan))
test.eq('00000111', floats(nan, nan))

fn small(a i8, b i8, c i16, d i32) -> str:
    res := []bool{}
    r := false
    r = false
    if a < b:
        r = true
    res.append(r)
    r = false
    if a == b:
        r = true
    res.append(r)
    r = false
    if a == -1:
        r = true
    res.append(r)
    r = false
    if a < 0:
        r = true
    res.append(r)
    r = false
    if c >= -300:
        r = true
    res.append(r)
    r = false
    if c == -300:
        r = true
    res.append(r)
    r = false
    if d > 70000:
        r = true
    res.append(r)
    r = false
    if d == -5:
        r = true
    res.append(r)
    return text(res)

test.eq('10111100', small(-1, 1, -300, 70000))
test.eq('01000001', small(100, 100, -301, -5))
test.eq('00001010', small(1, -1, 5, 70001))

-- A register of a small type can hold bits above the type.
fn wrapped(a i8, b i8) -> bool:
    sum := as[i8] (as[r8] a + as[r8] b)
    if sum < 0:
        return true
    return false
test.eq(true, wrapped(127, 1))
test.eq(false, wrapped(-128, -1))

fn raws(a r8, b r64) -> str:
    res := []bool{}
    r := false
    r = false
    if a == 0xff:
        r = true
    res.append(r)
    r = false
    if a != 'a':
        r = true
    res.append(r)
    r = false
    if b == 0xffffffffffffffff:
        r = true
    res.append(r)
    r = false
    if b == 0xffff:
        r = true
    res.append(r)
    return text(res)
test.eq('1110', raws(0xff, 0xffffffffffffffff))
test.eq('0001', raws('a', 0xffff))

-- Loops: the test at the end, `break`, `continue`, and a body that does not run.
fn loops(n int) -> int:
    sum := 0
    i := 0
    while i < n:
        i += 1
        if i == 3:
            continue
        if i > 7:
            break
        sum += i
    while sum > 1000:
        sum -= 1
    f := 0.0
    while f < 2.5:
        f += 1
        sum += 100
    done := false
    while not done:
        sum += 1000
        done = sum > 3000
    for 0..n |j|:
        for j..n |k|:
            sum += k
    return sum
test.eq(3300, loops(0))
test.eq(3305, loops(2))
test.eq(3565, loops(9))

--cytest: pass
