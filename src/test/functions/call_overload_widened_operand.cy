use test

-- The parameter type widens the operand of `~`, and of `-` below a binary expression. Such an argument is matched
-- by each overload as before: it is not checked for an ambiguous call by its own type (N-310), and a compile-time
-- call evaluates it for each overload (N-275).
fn gb() -> byte:
    return 3
fn g32() -> i32:
    return 3
fn k(a ?byte) -> int:
    return 2
fn k(a int) -> int:
    return a
fn m(a ?i32) -> int:
    return 2
fn m(a int) -> int:
    return a
test.eq(-4, k(~gb()))
test.eq(-3000000000, m(-g32() * 1000000000))
test.eq(-2, m(-g32() + 1))
test.eq(-6, m(2 * -g32()))

fn s(a int) -> int:
    return a
fn s(a str) -> int:
    return 0
fn w() -> int:
    return s(~gb())
const W = w()
test.eq(-4, w())
test.eq(-4, W)

--cytest: pass
