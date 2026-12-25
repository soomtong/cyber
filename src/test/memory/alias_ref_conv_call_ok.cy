-- A reference that a call returns, converted to a borrow (`rdm(getg())`, `W{p: getg()}`), is released when the
-- statement ends (N-19). Fields read through a borrow field of a struct literal (`W{p: &m.*}.p.xs`) are not
-- released. A `scope` call that takes a struct literal with a borrow can be kept in a local.
type M:
    xs []str

global G ^M = ^M{xs: {'a'.repeat(30)}}

type W:
    p &M

fn getg() -> ^M:
    return G

fn mk() -> ^M:
    return ^M{xs: {'b'.repeat(20)}}

fn rd(w W) -> int:
    return w.p.xs[0].len()

fn rdm(p &M) -> int:
    return p.xs[0].len()

fn pick(scope w W) -> scope &M:
    return w.p

print(rd(W{p: getg()}))
print(rdm(getg()))
print(rdm(mk()))
print(rd(W{p: mk()}))
print(W{p: getg()}.p.xs.len())
m0 := G
print(W{p: &m0.*}.p.xs[0].len())
xs := W{p: &m0.*}.p.xs
print(xs.len())
m := G
r := pick(W{p: &m.*})
print(r.xs.len())

--cytest: pass
