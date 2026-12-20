use t 'test'

-- A lambda that captures a `Func` keeps it like a `^T` and is a `Func` itself (N-110): it can be returned.
type F = Func[fn(int) -> int]

fn compose(f F, g F) -> F:
    return |x| g(f(x))

fn twice(f F) -> F:
    return compose(f, f)

var inc F = |x| x + 1
t.eq(twice(inc)(1), 3)
t.eq(compose(inc, twice(twice(inc)))(0), 5)

-- The lambda keeps the value from when it was created.
fn early() -> int:
    var f F = |x| x + 1
    var h F = |x| f(x) * 10
    f = |x| x + 100
    return h(1)
t.eq(early(), 20)

-- Each lambda made in a loop keeps its own.
fs := []F{}
for 0..3 |i|:
    var k F = |x| x + i
    fs += |x| k(x)
t.eq(fs[0](10), 10)
t.eq(fs[2](10), 12)

-- With a borrow too, the lambda is still pinned.
fn mixed(xs []int, f F) -> int:
    b := &xs
    g := fn(i int) -> int: return f(b[0] + i)
    return g(2)
t.eq(mixed({1, 2}, inc), 4)

--cytest: pass
