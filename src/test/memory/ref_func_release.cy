use t 'test'

-- A `^Func` box releases the `Func` in it, wherever the box is held (N-109).
type F = Func[fn(int) -> int]

type Holder:
    f ^F

fn mk(n int) -> ^F:
    var f F = |x| x + n
    return ^f

-- A local, shared by two names.
a := mk(1)
b := a
b.* = |x| x * 100
t.eq(a.*(2), 200)

-- A field, a list and a map.
h := Holder{f = mk(2)}
t.eq(h.f.*(1), 3)
xs := []^F{mk(3), mk(4)}
t.eq(xs[1].*(1), 5)
m := Map[str, ^F]{}
m['x'] = mk(7)
t.eq(m['x'].*(1), 8)

-- An option set to `none`.
var o ?^F = mk(5)
t.eq(o.?.*(1), 6)
o = none

-- Captured by a lambda.
c := mk(3)
var g F = |x| c.*(x) * 2
t.eq(g(1), 8)

-- A box of a `^Func`, which has a mark of its own.
fn mk2(n int) -> ^^F:
    return ^mk(n)
aa := mk2(1)
t.eq(aa.*.*(1), 2)
type Holder2:
    f ^^F
h2 := Holder2{f = mk2(2)}
t.eq(h2.f.*.*(1), 3)

fn box(x %T) -> ^T:
    return ^x
var f F = |x| x + 1
t.eq(box(box(f)).*.*(1), 2)

-- An `Object` of a box of a `Func` downcasts to it.
o1 := Object(mk(1))
t.eq(o1.downcast(^F).*(1), 2)
o2 := Object(^^f)
t.eq(o2.downcast(^^F).*.*(1), 2)

--cytest: pass
