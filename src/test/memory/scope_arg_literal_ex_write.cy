-- Writes through a borrow that a call returns from its `scope` argument, when that argument holds no shared borrow that
-- the result can be reached through (N-225).
use t 'test'

type H:
    xs []str
    n int

type W:
    p &H

type X:
    a &&H
    b &H

type Tok:
    s []str
    n int

type P:
    toks []Tok
    names &[]str

type V:
    p &H
    tag []str

type L:
    next ?&&L
    a &&H

fn pl(scope x L) -> scope &&H:
    return &&x.a.*

fn pw2(n int, scope w W) -> scope &H:
    return w.p

-- The result is exclusive, so it comes from `a` and not from the shared `b`.
fn px(scope x X) -> scope &&H:
    return &&x.a.*

fn cur(scope p &&P) -> scope &&Tok:
    return &&p.toks[0]

fn f(h &&H, k &H):
    px(X{a: h, b: k}).xs = {'x%{1}'}
    x := X{a: h, b: k}
    px(x).n = 3

h := H{xs: {'aa%{1}', 'bb%{2}'}, n: 1}
-- A shared borrow of a local is checked against the other borrows of `h`.
pw2(1, W{p: &h}).xs = {'cc%{2}'}
t.eq(h.xs[0], 'cc2')
k := H{xs: {}, n: 0}
f(&&h, &k)
t.eq(h.xs[0], 'x1')
t.eq(h.n, 3)

ns := {'a'}
p := P{toks: {Tok{s: {'q%{1}'}, n: 1}}, names: &ns}
cur(&&p).s = {'w%{2}'}
t.eq(p.toks[0].s[0], 'w2')

-- An element of a vector is a place in the vector, not a borrow that it holds.
ws := [2]V{V{p: &h, tag: {}}, V{p: &h, tag: {}}}
ws[1].tag = {'v%{3}'}
ws[0].tag.append('q')
t.eq(ws[1].tag[0], 'v3')
t.eq(ws[0].tag.len(), 1)

-- A type that holds itself.
h2 := H{xs: {}, n: 0}
l := L{next: none, a: &&h2}
pl(l).xs = {'l%{5}'}
t.eq(h2.xs[0], 'l5')

--cytest: pass
