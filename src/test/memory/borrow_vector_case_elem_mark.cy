use t 'test'

-- The marks of borrows into case elements of a vector stay on what is borrowed and end with it (N-366 review):
-- - an argument at a computed index compiles, and its mark covers the vector while the call runs
-- - a kept local marks its element, so a reorder of other elements is fine
-- - a kept mark ends at the last use of the local
-- - a borrow local assigned in an inner block keeps working
type C2 enum:
    case s str
    case n int

fn show(x &str) -> int:
    return x.len()

fn pay(scope e &C2) -> scope &str:
    return &e.*.!s

var arr [2]C2 = {C2.s('abc' + 'def'), C2.n(4096)}
var i int = 0
t.eq(show(&arr[i + 0].!s), 6)

var os [3]?str = {'abc' + 'def', none, 'x'}
e := &os[0]
os[1..].reverse()
t.eq(e.*.?, 'abcdef')

fn last_use():
    var vs [2]C2 = {C2.s('abc' + 'def'), C2.n(4096)}
    p := pay(&vs[0])
    t.eq(p.*, 'abcdef')
    vs.reverse()
    t.eq(vs[1].!s, 'abcdef')

last_use()

var os2 [2]?str = {'abc' + 'def', 'x'}
var r &?str = &os2[0]
if os2.len() == 2:
    r = &os2[1]
t.eq(r.*.?, 'x')

--cytest: pass
