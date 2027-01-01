use t 'test'

-- A span field of a literal of the statement can be read, and its element lent to a call, without keeping a borrow
-- (N-233).
type W:
    s [&][]int

fn rd(p &int) -> int:
    return p.*

cs := [][]int{{1, 2, 3}, {2}}
x := W{s: cs.span()}.s[0][1]
t.eq(x, 2)
t.eq(rd(&W{s: cs.span()}.s[0][2]), 3)
w := W{s: cs.span()}
p := &w.s[1][0]
t.eq(p.*, 2)

--cytest: pass
