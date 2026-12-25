use test

-- A declaration after a local's last use does not keep its borrow alive, even when it names a local of the same
-- name (N-44).
type H:
    xs []str

h := ^H{xs: {'a'.repeat(30)}}
h2 := h
r := &h.xs[0]
test.eq('a'.repeat(30), r.*)
h2.xs = {'b'}
test.eq('b', h2.xs[0])

fn later():
    r := 5
    test.eq(5, r)

type T:
    n int

fn (&T) get() -> int:
    r := self.n
    return r

type Box[T Any]:
    r T

const K = 'r'.len()

global g str = 'not r'

--cytest: pass
