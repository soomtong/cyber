-- Transfers that nest on one thread, boxes that a `@send` makes and frees, and a panic in the middle of a transfer.
use t 'test'
type Node:
    v int

-- Nested transfer: the result's @send spawns and awaits, then sends two fields that share one box.
type Out:
    a ^Node
    b ^Node
    k int
fn (&Out) @send(dst Thread) -> Out:
    extra := spawn other().await()
    return Out{a: dst.send(&self.a), b: dst.send(&self.b), k: self.k + extra.v}
fn (&Out) @deinit():
    pass
fn other() -> ^Node:
    return ^Node{v: 10}
fn mk() -> Out:
    n := ^Node{v: 1}
    return Out{a: n, b: n, k: 1}
o := spawn mk().await()
o.a.v = 5
t.eq(5, o.b.v)
t.eq(11, o.k)

-- Temporary boxes that a @send makes and frees: each element gets its own copy.
type E:
    v int
    n ^Node
fn (&E) @send(dst Thread) -> E:
    tmp := ^Node{v: self.v * 2}
    return E{v: self.v, n: dst.send(&tmp)}
fn total(es []E) -> int:
    s := 0
    for es |&e|:
        if e.n.v != e.v * 2:
            panic('wrong copy %{e.v}: %{e.n.v}')
        s += e.n.v
    return s
var es []E = {}
for 0..200 |i|:
    es += E{v: i, n: ^Node{v: 0}}
t.eq(39800, spawn total(es).await())

-- A result whose @send panics after it sent a box. The thread that receives it panics with the transfer open.
type Bad:
    a ^Node
    b ^Node
fn (&Bad) @send(dst Thread) -> Bad:
    a := dst.send(&self.a)
    if self.a.v > 0:
        panic('bad send')
    return Bad{a: a, b: dst.send(&self.b)}
fn mk_bad() -> Bad:
    n := ^Node{v: 1}
    return Bad{a: n, b: n}
fn middle() -> int:
    b := spawn mk_bad().await()
    return b.a.v

-- Arguments: the second argument's @send panics after the first sent a box.
fn take(a ^Node, b Bad) -> int:
    return a.v
fn middle_args() -> int:
    n := ^Node{v: 1}
    return spawn take(n, Bad{a: n, b: n}).await()

for 0..3:
    switch spawn middle().outcome():
        case .panicked |m| => t.eq(true, m.contains('bad send'))
        else => panic('expected a panic')
    switch spawn middle_args().outcome():
        case .panicked |m| => t.eq(true, m.contains('bad send'))
        else => panic('expected a panic')

-- Later transfers on main still share.
type Pair2:
    a ^Node
    b ^Node
fn same(p Pair2) -> bool:
    p.a.v = 9
    return p.b.v == 9
nn := ^Node{v: 0}
t.eq(true, spawn same(Pair2{a: nn, b: nn}).await())

-- A result's @send that takes a copy, drops it, and sends the same box again gets a new copy, not the freed one.
type Peek:
    a ^Node
    b ^Node
fn peek(dst Thread, n &^Node) -> int:
    c := dst.send(n)
    return c.v
fn (&Peek) @send(dst Thread) -> Peek:
    k := peek(dst, &self.a)
    x := ^Node{v: 77}
    r := Peek{a: dst.send(&self.a), b: dst.send(&self.b)}
    t.eq(78, x.v + k)
    return r
fn (&Peek) @deinit():
    pass
fn mk_peek() -> Peek:
    pn := ^Node{v: 1}
    return Peek{a: pn, b: pn}
pk := spawn mk_peek().await()
pk.a.v = 5
t.eq(5, pk.b.v)

--cytest: pass
