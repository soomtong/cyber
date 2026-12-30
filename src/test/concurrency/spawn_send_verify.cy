-- The check of the copies that a `@send` of an argument made (N-298). A spawned thread whose `spawn` panics there
-- leaves its thread behind, and the program goes on. A `@send` that only sends its parts passes.
use t 'test'

type Node:
    v    int
    next ?^Node

type Keep:
    n ^Node

fn (&Keep) @send(dst Thread) -> Keep:
    c := dst.send(&self.n)
    -- Kept in the original: the copy escapes.
    self.n.next = c
    return Keep{n: c}

fn (&Keep) @deinit():
    pass

fn use_keep(k Keep) -> int:
    return k.n.v

fn bad_spawn() -> int:
    n := ^Node{v: 1, next: none}
    return spawn use_keep(Keep{n: n}).await()

switch spawn bad_spawn().outcome():
    case .panicked |m| => t.eq(true, m.contains('kept a copy'))
    else => panic('expected a panic')

-- A good `@send`: shared parts, a map of boxes, a static string and a copy that it drops.
type Good:
    a ^Node
    b ^Node
    m Map[str, ^Node]
    s str
    lit str

fn (&Good) @send(dst Thread) -> Good:
    _ = dst.send(&self.s)
    a := dst.send(&self.a)
    return Good{a: a, b: a, m: dst.send(&self.m), s: dst.send(&self.s), lit: 'static'}

fn (&Good) @deinit():
    pass

fn use_good(g Good) -> int:
    g.a.v = 10
    return g.b.v + g.m['k'].v + g.s.len() + g.lit.len()

n := ^Node{v: 2, next: none}
for 0..3:
    var m Map[str, ^Node] = {}
    m['k'] = n
    t.eq(10 + 10 + 40 + 6, spawn use_good(Good{a: n, b: n, m: move m, s: 's'.repeat(40), lit: 'x'}).await())
t.eq(2, n.v)

-- A vector of copies, and a sub-slice of a copy, whose other elements live on in its buffer.
type Vec:
    xs [2]^Node
    sl []^Node

fn (&Vec) @send(dst Thread) -> Vec:
    c := dst.send(&self.sl)
    return Vec{xs: [2]^Node{dst.send(&self.xs[0]), dst.send(&self.xs[1])}, sl: c[1..]}

fn (&Vec) @deinit():
    pass

fn use_vec(v Vec) -> int:
    return v.xs[0].v + v.xs[1].v + v.sl.len()

a, b := ^Node{v: 3, next: none}, ^Node{v: 4, next: none}
t.eq(3 + 4 + 2, spawn use_vec(Vec{xs: [2]^Node{a, b}, sl: {a, b, a}}).await())

--cytest: pass
