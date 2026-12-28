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

t.eq(2, pick(1, if (cond()) g(2) else 3))
t.eq(2, pick(1, if (cond()) 2 else 3))
t.eq(1, pick(1, if (cond()) 'a' else 'b'))
c := false
t.eq(2, pick(1, if (c) g(2) else 3))
t.eq(2, pick(1, if (cond()) (if (c) g(1) else 2) else 3))

--cytest: pass
