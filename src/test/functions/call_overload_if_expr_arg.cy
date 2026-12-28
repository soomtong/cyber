-- An `if` expression argument whose branch calls a function picks the overload that its branches fit. A branch that
-- does not fit the first candidate tries the next one, instead of a type error (N-214).
use t 'test'

fn g(x int) -> int:
    return x

fn pick(a int, b str) -> int:
    return 1

fn pick(a int, b int) -> int:
    return 2

fn cond() -> bool:
    return true

fn h3(a float) -> int:
    return 20

fn h3(a int) -> int:
    return 22

fn k1(a int) -> int:
    return 34

fn k1(a str) -> int:
    return 35

fn tt(a %T) -> int:
    return 50

fn tt(a float) -> int:
    return 51

fn gf(x float) -> float:
    return x

fn hs(a float) -> int:
    return 40

fn hs(a str) -> int:
    return 41

t.eq(2, pick(1, if (cond()) g(2) else 3))
t.eq(2, pick(1, if (cond()) 2 else 3))
t.eq(1, pick(1, if (cond()) 'a' else 'b'))
c := false
t.eq(2, pick(1, if (c) g(2) else 3))
t.eq(2, pick(1, if (cond()) (if (c) g(1) else 2) else 3))

-- The branches are matched like an argument in the exact pass: an integer literal or an `int` value takes `int` over
-- `float`, and a string literal takes `str` over a rune, whatever the order of the declarations (N-243).
t.eq(22, h3(1))
t.eq(22, h3(if (cond()) 1 else 2))
t.eq(22, h3(if (cond()) g(7) else 2))
t.eq(22, h3(if (cond()) (if (c) 1 else 2) else 3))
t.eq(35, k1('a'))
t.eq(35, k1(if (cond()) 'a' else 'b'))
-- Where no candidate fits exactly, the branches still convert.
t.eq(40, hs(if (cond()) 1 else 2))
t.eq(40, hs(if (cond()) g(1) else 2))
-- Only the first branch is exact: it gives the type of the expression, like the value of a local would.
fl := if (cond()) 1.5 else 2
t.eq(51, tt(fl))
t.eq(51, tt(if (cond()) 1.5 else 2))
t.eq(51, tt(if (cond()) gf(1.5) else 2))
-- A call at compile time is matched the same way.
const K1 = k1(if (true) 'a' else 'b')
const H1 = h3(if (true) 1 else 2)
t.eq(35, K1)
t.eq(22, H1)

--cytest: pass
