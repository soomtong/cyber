-- Values that hold a `&Dyn[T]` or a `^Dyn[T]` as arguments: the marks end with the call (N-43).
type Fst trait:
    fn items() -> scope [&]str
type H:
    with Fst
    xs []str
fn (scope &H) items() -> scope [&]str:
    return self.xs.span()
fn mk(c str) -> ^H:
    return ^H{xs: {c.repeat(30), c.repeat(20)}}
type W:
    d &Dyn[Fst]
    n int
type V:
    d ^Dyn[Fst]
fn n(w W) -> int: return w.d.items().len() + w.n
fn o(v V) -> int: return v.d.items().len()
fn one() -> int: return 1
fn loc() -> int:
    a := H{xs: {'q'}}
    w := W{d: &a, n: 2}
    return n(w) + n(W{d: &a, n: one()})
h := mk('a')
print(n(W{d: &h.*, n: 1}) + o(V{d: h}) + o(V{d: mk('b')}) + loc())
h.xs = {}
print(h.xs.len())

--cytest: pass
--12
--0
