use test

-- The arguments of an inlined call are evaluated into its parameters from left to right: an argument is read
-- before the arguments after it run (with `-Dmir` the MIR evaluates each one into its parameter,
-- `mir_lower.lowerInline`).

fn setp(p &&int, v int) -> int:
    p.* = v
    return 3

fn two(a int, b int) -> int:
    return a * 1000 + b

fn order() -> int:
    x := 1
    return two(x, setp(&&x, 7))

test.eq(order(), 1003)
test.eq(order(), 1003)

-- A large struct read before a call that changes it.
type Big:
    a int
    b int
    c int
    d int
    e int
    f int

fn setb(p &&Big) -> int:
    p.a = 100
    return 1

fn sum(b Big, k int) -> int:
    return b.a + b.f + k

fn big_order() -> int:
    b := Big{a=1, b=2, c=3, d=4, e=5, f=6}
    return sum(b, setb(&&b)) * 1000 + b.a

test.eq(big_order(), 8100)

-- A string made for the parameter and a pointer that becomes a `&T`.
fn count(s str, n &int) -> int:
    return s.len() + n.*

fn strs() -> int:
    n := 2
    return count('ab' + 'cd', &n)

test.eq(strs(), 6)

-- A struct of one field passes its value on.
type Wrap:
    v int

fn wrap(v int) -> Wrap:
    return Wrap{v=v}

fn unwrap(w Wrap) -> int:
    return w.v

fn wraps() -> int:
    acc := 0
    for 0..10 |i|:
        acc += unwrap(wrap(i))
    return acc

test.eq(wraps(), 45)

--cytest: pass
