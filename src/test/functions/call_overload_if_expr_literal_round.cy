-- An `if` expression argument, or a literal in parentheses, is tried in the round of its first branch, like the literal
-- alone: a string literal takes `?str` before a rune for `int`, whatever the order of the declarations (N-244).
use t 'test'

fn q(a int) -> int:
    return 1

fn q(a ?str) -> int:
    return 2

fn h(a int) -> int:
    return 10

fn h(a float) -> int:
    return 20

fn cond() -> bool:
    return true

c := cond()
d := !c
t.eq(2, q('a'))
t.eq(2, q(if (c) 'a' else 'b'))
t.eq(2, q(if (c) 'a' else if (d) 'b' else 'c'))
t.eq(2, q(('a')))
t.eq(2, q((if (c) 'a' else 'b')))
s := 'x'
u := 'y'
t.eq(2, q(if (c) s else u))
-- A number literal expression is checked like a literal: `int` and `float` are not ambiguous by design.
t.eq(10, h(-1))
t.eq(10, h(if (c) -1 else 2))
t.eq(10, h((7 / 2)))
t.eq(20, h(if (c) 1.5 else 2))
-- A method takes it the same way.
type T:
    v int

fn (&T) m(a int) -> int:
    return 1

fn (&T) m(a ?str) -> int:
    return 2

tv := T{v: 1}
t.eq(2, tv.m(if (c) 'a' else 'b'))
t.eq(2, tv.m(('a')))
-- A value that a branch moves is checked against each candidate and moved once, by the call.
type R:
    v int

global deinits int = 0

fn (&R) @deinit():
    deinits += 1

fn g(n int, a R) -> int:
    return a.v

fn g(n float, a R) -> int:
    return a.v + 10

fn run_moves() -> int:
    r1 := R{v: 1}
    r2 := R{v: 2}
    return g(-1, if (cond()) r1 else r2)

t.eq(1, run_moves())
t.eq(2, deinits)
-- A call at compile time is matched the same way.
const Q1 = q(if (true) 'a' else 'b')
t.eq(2, Q1)

--cytest: pass
