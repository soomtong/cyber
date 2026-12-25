-- A value of a map behind a reference, lent to a `scope` call at a key that owns memory. The marks read the path before the
-- call does. Each read takes a copy of the key, which was released twice before.
use t 'test'

type P:
    a str
type Text trait:
    fn text_ref() -> scope &str
    fn size_plus(n int) -> int
type N:
    with Text
    xs []str
    p P
    next ?^N
fn (scope &N) text_ref() -> scope &str:
    return &self.xs[0]
fn (&N) size_plus(n int) -> int:
    return self.xs.len() + n
-- A key type with its own `hash`.
type K:
    s str
fn (&K) hash() -> int:
    return self.s.len()
type H:
    m Map[str, ^N]
    k Map[K, ^N]
    d Map[str, ^Dyn[Text]]
fn chain(a int) -> ^N:
    last := ^N{xs: {'z%{a}'}, p: P{a: 'pz%{a}'}, next: none}
    mid := ^N{xs: {'y%{a}'}, p: P{a: 'py%{a}'}, next: last}
    return ^N{xs: {'x%{a}'}, p: P{a: 'px%{a}'}, next: mid}
global g ^H = ^H{m: {}, k: {}, d: {}}
g.m['a1'] = chain(1)
g.k[K{s: 'a1'}] = chain(2)
g.d['a1'] = chain(3)

fn one(s &str) -> str:
    return s.*
fn via(scope n &^N) -> scope &str:
    return &n.xs[0]
fn first(scope n &N) -> scope &str:
    return &n.xs[0]
fn go(scope n ^N) -> scope &str:
    return &n.xs[0]
fn gos(scope n ^N) -> scope Span[str]:
    return n.xs.span()
fn vias(scope n &^N) -> scope Span[str]:
    return n.xs.span()
fn name(scope p &P) -> scope &str:
    return &p.a

s := 'a%{1}'
t.eq(one(via(&g.m[s])), 'x1')
t.eq(one(via(&g.m['a%{1}'])), 'x1')
t.eq(one(go(g.m[s])), 'x1')
for gos(g.m[s]) |x|:
    t.eq(x, 'x1')
for vias(&g.m[s]) |x|:
    t.eq(x, 'x1')

-- More references after the key, also without a call that takes the result.
t.eq(one(via(&g.m[s].next.?)), 'y1')
t.eq(one(via(&g.m[s].next.?.next.?)), 'z1')
t.eq(one(first(g.m[s].next.?)), 'y1')
t.eq(one(first(&g.m[s].next.?.next.?.*)), 'z1')
t.eq(one(name(&g.m[s].next.?.p)), 'py1')
t.eq(first(g.m[s].next.?.next.?).len(), 2)
for vias(&g.m[s].next.?.next.?) |x|:
    t.eq(x, 'z1')

-- A borrow that a literal holds.
type W:
    p &P
fn wname(scope w W) -> scope &str:
    return &w.p.a
t.eq(one(wname(W{p: &g.m[s].next.?.next.?.p})), 'pz1')

-- A key type with a `hash`.
k := K{s: 'a%{1}'}
t.eq(one(via(&g.k[k])), 'x2')
t.eq(one(via(&g.k[K{s: 'a%{1}'}])), 'x2')
t.eq(one(first(g.k[k].next.?.next.?)), 'z2')
for vias(&g.k[k].next.?) |x|:
    t.eq(x, 'y2')

-- The receiver of a trait method.
t.eq(g.d[s].size_plus(1), 2)
t.eq(g.d[s].size_plus(g.d['a%{1}'].size_plus(1)), 3)
t.eq(g.d[s].text_ref().*, 'x3')
fn dyn_text(scope d ^Dyn[Text]) -> scope &str:
    return d.text_ref()
t.eq(dyn_text(g.d[s]).*, 'x3')

-- A reference as the key: the caller of the lookup releases it, so it is not copied.
type R:
    m Map[^P, ^N]
    d Map[^P, ^Dyn[Text]]
    xs Map[^P, []int]
global e ^R = ^R{m: {}, d: {}, xs: {}}
p := ^P{a: 'k%{1}'}
e.m[p] = chain(5)
e.d[p] = chain(6)
e.xs[p] = {1}
fn num(n int) -> int:
    return n
t.eq(one(via(&e.m[p])), 'x5')
t.eq(one(first(e.m[p].next.?.next.?)), 'z5')
for vias(&e.m[p].next.?) |x|:
    t.eq(x, 'y5')
t.eq(e.d[p].size_plus(1), 2)
e.xs[p].append(num(2))
t.eq(e.xs[p].len(), 2)
t.eq(p.a, 'k1')

-- The parts of a literal run in their order.
global order []str = {}
fn se(x str) -> str:
    order = order + {x}
    return x
type W3:
    n str
    p &P
fn wname3(scope w W3) -> scope &str:
    return &w.p.a
t.eq(one(wname3(W3{n: se('n%{1}'), p: &g.m[se(s)].next.?.p})), 'py1')
t.eq(order[0], 'n1')
t.eq(order[1], 'a1')

-- The key is still alive, and the marks ended with the statements.
t.eq(s, 'a1')
t.eq(k.s, 'a1')
g.m = {}
g.k = {}
g.d = {}

-- A local that keeps the borrow.
g.m['a1'] = chain(4)
r := via(&g.m[s])
t.eq(r.*, 'x4')
t.eq(s, 'a1')

--cytest: pass