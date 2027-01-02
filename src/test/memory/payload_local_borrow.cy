use t 'test'

-- A local can keep a borrow of a case payload of a vector or list element (`p := &arr[0].!s`, N-368). It was refused
-- with a message about a reference.
type C2 enum:
    case s str
    case n int

var arr [2]C2 = {C2.s('abc' + 'def'), C2.n(4096)}
p := &arr[0].!s
t.eq(p.*, 'abcdef')
xs := []C2{C2.s('x' + 'y')}
q := &xs[0].!s
t.eq(q.*, 'xy')

--cytest: pass
