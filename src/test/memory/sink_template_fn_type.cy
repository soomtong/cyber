use test

-- A local passed to a `sink` parameter of a template moves, as for a plain function.
fn big(n int, c str) -> str:
    r := ''
    for 0..n |i|:
        r += c
    return r

fn eatg(sink x %T) -> int:
    return 1
fn eatd[T Any](sink x T) -> int:
    return 2
type Box[T Any]:
    v T
fn (sink Box[]) take() -> T:
    return self.v

s := big(2, 's')
test.eq(eatg(s), 1)
t := big(2, 't')
test.eq(eatd[str](t), 2)
b := Box[str]{v: big(2, 'b')}
test.eq(b.take(), 'bb')

-- A member or an element is copied.
xs := []str{big(2, 'x')}
test.eq(eatg(xs[0]) + eatd[str](xs[0]), 3)
test.eq(xs[0], 'xx')

-- An overload that does not match does not move the local.
fn ov(sink x %T, y int) -> int:
    return 1
fn ov(x str, y str) -> int:
    return 2
u := big(2, 'u')
test.eq(ov(u, 'k'), 2)
test.eq(u, 'uu')

-- A function type keeps `sink`: `fn(sink str) -> int` is another type than `fn(str) -> int`.
type FnS = fn(sink str) -> int
type Rec:
    name str
fn eats(sink s str) -> int:
    return s.len()
fn keep(sink s str) -> int:
    return s.len() * 10
fn call(f FnS, r Rec) -> int:
    return f(r.name) + f(r.name)
fn call_inline(f fn(sink str) -> int) -> int:
    return f(big(2, 'a'))
r := Rec{name: big(3, 'r')}
test.eq(call(eats, r), 6)
test.eq(call_inline(eats), 2)
test.eq(r.name, 'rrr')
fs := []FnS{eats, keep}
test.eq(fs[1](r.name), 30)
fn mk() -> Func[fn(sink str) -> int]:
    base := 100
    return |x| x.len() + base
cl := mk()
test.eq(cl(r.name), 103)
v := big(2, 'v')
test.eq(cl(v), 102)

-- A move into a `sink` parameter is checked as `move`: from one branch, or out of a loop that gives the local a
-- value again.
fn eats_branch(n int) -> int:
    w := big(2, 'w')
    if n > 1:
        return eatg(w) + eats(w2(n))
    return 0
fn w2(n int) -> str:
    return big(n, 'z')
test.eq(eats_branch(1), 0)
test.eq(eats_branch(3), 4)
y := big(2, 'y')
i := 0
while i < 2:
    _ = eats(y)
    y = big(2, 'n')
    i += 1
test.eq(y, 'nn')

--cytest: pass
