-- Calls that only read the borrows that struct literals lend, and `scope` calls that keep their references (N-20).
type M:
    xs []str

type H:
    m ^M

type W:
    p &M

type O:
    o ?&M

type VS:
    sp [&]str

type W3:
    p &M
    q &M

global G ^M = ^M{xs: {'a'.repeat(30)}}
global GH ^H = ^H{m: ^M{xs: {'c'.repeat(33)}}}

fn rdm(p &M) -> int:
    return p.xs[0].len()

fn rds(xs &[]str) -> int:
    return xs[0].len()

fn rdsp(sp [&]str) -> int:
    return sp[0].len()

fn (&W) first() -> int:
    return self.p.xs[0].len()

fn idb(scope p &M) -> scope &M:
    G.xs = {'b'.repeat(5)}
    return p

fn id(scope p &M) -> scope &M:
    return p

m := G
k := 1
print(rdm(O{o: &m.*}.o.?))
print(W{p: &m.*}.first())
print(rds(&W{p: &m.*}.p.xs))
print(rdm([2]W{W{p: &m.*}, W{p: &m.*}}[k].p))
print(rdsp(VS{sp: m.xs.span()}.sp[..]))
h := GH
r := idb(&h.m.*)
print(r.xs[0].len())
r2 := id(&G.*)
print(r2.xs[0].len())
var t int = 0
t += rdm(W3{p: &m.*, q: &m.*}.p)
t += rdm([2]W{W{p: &m.*}, W{p: &m.*}}[k].p)
t += rdm([2]W{W{p: &m.*}, W{p: &m.*}}[1].p)
print(t)

--cytest: pass
