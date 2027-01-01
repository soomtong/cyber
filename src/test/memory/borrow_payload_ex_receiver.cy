use t 'test'

-- A method that takes `&&self` and is not `scope` keeps no borrow of the payload after the call, so it can take a
-- payload in place of a choice that holds borrows, also one of plain data (`b.!n.bump()`, N-232 review).
type PN:
    k int

fn (&&PN) bump():
    self.k += 4095

type B enum:
    case r &int
    case n PN

var b B = B.n(PN{k: 1})
b.!n.bump()
t.eq(b.!n.k, 4096)

--cytest: pass
