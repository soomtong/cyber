use t 'test'

-- What a borrow local given a value out of its own borrow can still do (N-370): read it, take a part of a span, and
-- take another branch value.
fn idi(scope e &int) -> scope &int:
    return e

n := ^N{v: 1, next: ^N{v: 2, next: none}}
var cur ?^N = n
sum := 0
while cur |c|:
    sum += c.v
    cur = c.next
t.eq(sum, 3)
xs := []int{4, 5}
var r &int = &xs[0]
r = idi(r)
t.eq(r.*, 4)
var s [&]int = xs.span()
s = s[1..]
t.eq(s[0], 5)
y := 9
r = if (y > 0) r else &y
t.eq(r.*, 4)

type N:
    v int
    next ?^N

--cytest: pass
