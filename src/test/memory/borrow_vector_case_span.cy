use t 'test'

-- A span of a fixed-size array whose elements hold a case still reads and reorders them (N-233).
type C2 enum:
    case s str
    case n int

var arr [3]C2 = {C2.s('abc'), C2.n(1), C2.n(2)}
sp := arr[..]
sp.reverse()
t.eq(sp.len(), 3)
switch sp[0]:
    case .n |n|: t.eq(n, 2)
    else: t.fail()
switch arr[2]:
    case .s |&x|: t.eq(x.*, 'abc')
    else: t.fail()

-- Through an exclusive borrow, a function can reorder the vector and take a span of it.
fn flip(a &&[3]C2):
    a.reverse()
    s := a[..]
    s.reverse()
    a.reverse()

flip(&&arr)
switch arr[0]:
    case .s |&x|: t.eq(x.*, 'abc')
    else: t.fail()

--cytest: pass
