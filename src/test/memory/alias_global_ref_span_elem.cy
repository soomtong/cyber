use t 'test'

-- Borrows of an element of a span of a list behind a global reference, given to calls that do not change the list.
type N:
    xs []str
type E:
    s str
    n int
    r ^N
type H:
    xs []str
    ks []int
    es []E
    rows [][]str
    next ^N
    m Map[str, ^N]
type S:
    es []E
type W:
    p &str

fn (&E) name() -> str: return self.s

global g ^H = ^H{
    xs   = {'a', 'b'},
    ks   = {1, 2},
    es   = {E{s='x', n=7, r=^N{xs={'p', 'q'}}}},
    rows = {{'c', 'd'}, {'e'}},
    next = ^N{xs={'m', 'n'}},
    m    = {'k'=^N{xs={'w'}}},
}
global gs S = S{es={E{s='y', n=8, r=^N{xs={'u', 'v'}}}}}
global gl ^[][]str = ^[][]str{{'i', 'j'}}
global go ?^H = g
global calls int = 0

fn one(a &str) -> str: return a.*
fn num(a &int) -> int: return a.*
fn mid(n int, a &str, m int) -> str: return '%{n}%{a.*}%{m}'
fn all(s [&]str) -> str: return s[0]
fn usew(w W) -> str: return w.p.*
fn opt(a ?&str) -> str: return a.?.*
fn first(scope a &str) -> scope &str: return a
fn zero() -> int:
    calls += 1
    return 0

t.eq(one(&g.xs.span()[0]), 'a')
t.eq(num(&g.ks.span()[1]), 2)
t.eq(mid(zero(), &g.xs.span()[1], 2), '0b2')
t.eq(calls, 1)

-- A range, a field and a method of the element.
t.eq(one(&g.xs.span()[1..][0]), 'b')
t.eq(all(g.xs.span()[1..]), 'b')
t.eq(one(&g.es.span()[0].s), 'x')
t.eq(num(&g.es.span()[0].n), 7)
t.eq(g.es.span()[0].name(), 'x')

-- A span of an element, and references on the way.
t.eq(one(&g.rows.span()[0].span()[1]), 'd')
t.eq(one(&g.rows[1].span()[0]), 'e')
t.eq(one(&g.next.xs.span()[0]), 'm')
t.eq(one(&g.es.span()[0].r.xs.span()[1]), 'q')
t.eq(one(&gs.es.span()[0].r.xs.span()[0]), 'u')
t.eq(one(&gl[0].span()[1]), 'j')
t.eq(one(&go.?.xs.span()[0]), 'a')
t.eq(one(&g.m['k'].xs.span()[0]), 'w')

-- An index that calls runs once.
t.eq(one(&g.es[zero()].r.xs.span()[0]), 'p')
t.eq(calls, 2)

-- A value that holds the borrow, and a borrow that a call returns.
t.eq(usew(W{p=&g.xs.span()[0]}), 'a')
t.eq(opt(&g.xs.span()[1]), 'b')
t.eq(one(first(&g.xs.span()[0])), 'a')

out := ''
for g.rows.span()[0].span() |x|:
    out += x
for g.es.span()[0].r.xs.span() |x|:
    out += x
t.eq(out, 'cdpq')

-- A call that replaces the reference: the old target lives until the call ends.
fn swap(a &str) -> str:
    g.next = ^N{xs={'z'}}
    return a.*
t.eq(swap(&g.next.xs.span()[0]), 'm')
t.eq(swap(&g.next.xs.span()[0]), 'z')

-- The marks end with the statement.
g.xs = {}
g.es = {}
g.rows = {}

--cytest: pass
