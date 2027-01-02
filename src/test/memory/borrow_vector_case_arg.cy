use t 'test'

-- A borrow into a case payload of a vector element passed to a call is marked only while the call runs, and a write of
-- another element or a reorder after the call is fine (N-366).
type C2 enum:
    case s str
    case n int

fn len_of(x &str, a &[2]C2) -> int:
    return x.len() + a.len()

var arr [2]C2 = {C2.s('abc'), C2.n(4096)}
t.eq(len_of(&arr[0].!s, &arr), 5)
arr.reverse()
switch arr[1]:
    case .s |&x|: t.eq(x.*, 'abc')
    else: t.fail()

--cytest: pass
