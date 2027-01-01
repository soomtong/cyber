-- A function, a lambda and a closure for an option of a function union (`?Func[F]`): each becomes the closure and
-- then the payload, as a value becomes that of a `?T`.
use t 'test'

fn f(x int) -> int:
    return x
fn g(x int) -> !int:
    return x
type O:
    cb ?Func[fn(int) -> !int] = none
var a ?Func[fn(int) -> int] = f
k := 10
var c ?Func[fn(int) -> int] = fn(x int) -> int => x + k
t.eq(1, a.?(1))
t.eq(11, c.?(1))
o := O{cb: g}
t.eq(5, o.cb.?(5)!)
o3 := O{cb: fn(x int) -> !int => x * 2}
t.eq(14, o3.cb.?(7)!)
fn ret() -> ?Func[fn(int) -> int]:
    return f
t.eq(8, ret().?(8))
var none_f ?Func[fn(int) -> int] = none
t.assert(none_f == none)

--cytest: pass
