-- Borrows wrapped in value arguments: calls that do not change the place, places of locals, and `none`.
type M:
    xs []str

global G ^M = ^M{xs: {'a'.repeat(30)}}

type W:
    p &M

type X:
    p &&M

fn readw(w W) -> int:
    return w.p.xs[0].len()

fn two(a W, b W) -> int:
    return a.p.xs.len() + b.p.xs.len()

fn usex(x X) -> int:
    x.p.xs = {'q'}
    return x.p.xs.len()

fn useo(n ?&M) -> int:
    if n |q|:
        return q.xs.len()
    return 0

m := G
print(readw(W{p: &m.*}))
print(readw(W{p: m}))
print(readw(W{p: &G.*}))
print(two(W{p: &m.*}, W{p: &m.*}))
print(useo(&m.*))
print(useo(none))
print(usex(X{p: &&m.*}))
lm := M{xs: {'b'}}
print(readw(W{p: &lm}))
print(usex(X{p: &&lm}))
-- A call before the borrow is fine when the reference is a local.
fn one() -> int:
    return 1

type W2:
    k int
    p &M

fn two(w W2) -> int:
    return w.p.xs.len() + w.k

print(two(W2{k: one(), p: &m.*}))
-- A raw pointer is not a borrow.
fn usep(p Ptr[M]) -> int:
    G.xs = {'zz'}
    return 0

print(usep(as[Ptr[M]] m))
-- A branch value kept in a local first.
c := true
w := if (c) W{p: &m.*} else W{p: m}
print(readw(w))

--cytest: pass
