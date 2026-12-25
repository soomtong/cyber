-- A multiple assignment or declaration binds a borrow of a global like a single one (N-58).
use t 'test'

type H:
    xs []str
    n  int

global G H = H{xs: {'g'.repeat(30)}, n: 1}
global K H = H{xs: {'k'.repeat(30)}, n: 2}

fn f():
    var g &H = &K
    var n int = 0
    g, n = &G, 1
    t.eq(g.n + n, 2)
    t.eq(g.xs[0], 'g'.repeat(30))
    G.xs = {'h'}
    t.eq(G.xs.len(), 1)

fn h():
    g, n := &K, 3
    t.eq(g.n + n, 5)
    var a &H = &G
    var b &H = &K
    a, b = b, a
    t.eq(a.n, 2)
    t.eq(b.n, 1)

f()
h()

--cytest: pass
