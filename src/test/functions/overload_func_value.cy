-- An overloaded name as a value picks the overload whose signature fits the function type (N-26).
use t 'test'

fn twice(n int) -> int:
    return n * 2

fn twice(s str) -> str:
    return s + s

fn apply(f fn(str) -> str, s str) -> str:
    return f(s)

type Box struct:
    f fn(int) -> int

var f fn(int) -> int = twice
t.eq(8, f(4))
t.eq('abab', apply(twice, 'ab'))
b := Box{f: twice}
t.eq(6, b.f(3))
var o ?fn(int) -> int = twice
t.eq(10, o.?(5))

fn less(a, b int) -> bool:
    return a < b
fn less(a, b str) -> bool:
    return a < b
xs := []int{3, 1, 2}
xs.sort(less)
t.eq(1, xs[0])

--cytest: pass
