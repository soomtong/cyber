-- Borrows of a trait object that a `scope` function can return: through its `scope` parameter (N-160).
type Fst trait:
    fn items() -> scope [&]str
type H:
    with Fst
    xs []str
fn (scope &H) items() -> scope [&]str:
    return self.xs.span()
fn mk(c str) -> ^H:
    return ^H{xs: {c.repeat(30), c.repeat(20)}}
type T2 trait:
    fn its() -> scope [&]str
    fn first() -> scope &str: 
        return &self.its()[0]
    fn all() -> scope [&]str: 
        return self.its()
type G:
    with T2
    xs []str
fn (scope &G) its() -> scope [&]str: return self.xs.span()
fn viab(scope d &Dyn[T2]) -> scope [&]str: return d.its()
fn viab2(scope d &Dyn[T2]) -> scope [&]str: return d.its()[1..]
fn viar(scope d &^Dyn[T2]) -> scope [&]str: return d.*.its()
fn viar2(scope d ^Dyn[T2]) -> scope [&]str: return d.its()
fn viaif(scope d &Dyn[T2], c bool) -> scope [&]str:
    return if (c) d.its() else d.its()[1..]
g := G{xs: {'p', 'q'}}
var r ^Dyn[T2] = ^G{xs: {'r', 's'}}
print(viab(&g)[0] + viab2(&g)[0] + viar(&r)[0] + viaif(&g, false)[0])
print(g.all()[0])
g.xs = {'n'}
print(viab(&g)[0])

--cytest: pass
--pqrq
--p
--n
