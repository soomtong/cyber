use t 'test'

-- Reading the payload of an option or a choice that holds borrows by value, or through a `&self` method that returns
-- no borrow of it, keeps no borrow of the payload (N-232 review).
type P2:
    a &int

fn (&P2) get() -> int:
    return self.a.*

type B enum:
    case r P2
    case n int

m := 5
var v ?[2]&int = [2]&int{&m, &m}
t.eq(v.?[0].*, 5)
x := v.?[1]
t.eq(x.*, 5)
t.eq(v.?.len(), 2)
var w ?P2 = P2{a: &m}
t.eq(w.?.get(), 5)
r := w?.get()
t.eq(r.?, 5)
var b B = B.r(P2{a: &m})
t.eq(b.!r.get(), 5)
switch b:
    case .r |p|:
        t.eq(p.get(), 5)
    else:
        t.fail()

--cytest: pass
