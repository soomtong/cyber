-- A box `^T` is sent as a copy in the heap of the other thread. Within one transfer (the arguments of one `spawn`, or
-- one result), a box that is seen again gets the same copy, so references that shared one object still share one there.
-- The threads do not share the object itself.
use t 'test'

type Node:
    v    int
    name str
    next ?^Node

fn mk(n int) -> ?^Node:
    var head ?^Node = none
    for 0..n |i|:
        head = ^Node{v: i, name: 'n%{i}', next: head}
    return head

fn sum(h ?^Node) -> int:
    total := 0
    var cur ?^Node = h
    while cur |c|:
        total += c.v
        cur = c.next
    return total

l := spawn mk(5).await()
t.eq(10, sum(l))
t.eq('n4', l.?.name)
t.eq(10, spawn sum(l).await())

-- Sharing within one transfer.
type Pair:
    a ^Node
    b ^Node

fn same(p Pair) -> bool:
    p.a.v = 99
    return p.b.v == 99

shared := ^Node{v: 1, name: 's', next: none}
t.eq(true, spawn same(Pair{a: shared, b: shared}).await())
t.eq(1, shared.v)

fn same2(a ^Node, b ^Node) -> bool:
    a.v = 7
    return b.v == 7

t.eq(true, spawn same2(shared, shared).await())
t.eq(false, spawn same2(shared, ^Node{v: 1, name: 'x', next: none}).await())

-- A result that shares.
fn mkpair() -> Pair:
    n := ^Node{v: 5, name: 'p', next: none}
    return Pair{a: n, b: n}

p := spawn mkpair().await()
p.a.v = 6
t.eq(6, p.b.v)

-- Boxes in containers.
fn boxes() -> []^Node:
    n := ^Node{v: 3, name: 'q', next: none}
    return {n, n, ^Node{v: 4, name: 'r', next: none}}

bs := spawn boxes().await()
bs[0].v = 30
t.eq(30, bs[1].v)
t.eq(4, bs[2].v)

fn ints(b ^int) -> int:
    return b.* + 1
t.eq(42, spawn ints(^41).await())

-- The result of `outcome`, the threads of a `scope`, and a long list.
-- outcome() path
fn one() -> ^Node:
    return ^Node{v: 2, name: 'o', next: none}

switch spawn one().outcome():
    case .done |n| => t.eq(2, n.v)
    else => panic('x')

-- scope spawn
fn sh(a ^Node, b ^Node) -> !void:
    a.v = 50
    if b.v != 50:
        return error.InvalidArgument

shared2 := ^Node{v: 1, name: 's2', next: none}
scope |s|:
    f := s.spawn(sh, {shared2, shared2})
    f.await()!
t.eq(1, shared2.v)

-- deep list
fn long(n int) -> ?^Node:
    var head ?^Node = none
    for 0..n |i|:
        head = ^Node{v: 1, name: '', next: head}
    return head
fn count(h ?^Node) -> int:
    c := 0
    var cur ?^Node = h
    while cur |x|:
        c += 1
        cur = x.next
    return c
t.eq(20000, count(spawn long(20000).await()))

-- A ring of boxes is copied as a ring, and the copy ends. The thread breaks its copy, and main breaks its own.
fn ring_len(a ^Node) -> int:
    n := 1
    var cur ?^Node = a.next
    while cur |c|:
        if c.v == a.v:
            break
        n += 1
        cur = c.next
    a.next = none
    return n

ra := ^Node{v: 1, name: 'a', next: none}
rb := ^Node{v: 2, name: 'b', next: ra}
rc := ^Node{v: 3, name: 'c', next: rb}
ra.next = rc
t.eq(3, spawn ring_len(ra).await())
ra.next = none

-- A `@send` of the program sends a box field with `dst.send(&field)`.
type W:
    n    ^Node
    k    int
fn (&W) @send(dst Thread) -> W:
    return W{n: dst.send(&self.n), k: self.k}
fn (&W) @deinit():
    pass
fn get(w W) -> int:
    return w.n.v + w.k
t.eq(3, spawn get(W{n: ^Node{v: 1, name: 'w', next: none}, k: 2}).await())

-- Each `spawn` is a transfer of its own: one box sent to two threads gets two copies.
fn bump(n ^Node) -> int:
    n.v += 1
    return n.v
once := ^Node{v: 1, name: 'once', next: none}
f1 := spawn bump(once)
f2 := spawn bump(once)
t.eq(2, f1.await())
t.eq(2, f2.await())
t.eq(1, once.v)

-- Boxes of other payloads: a box of a box, a string, a big struct, and boxes shared through a map.
type Big:
    a int
    b int
    c int
    d int
    e int
    f int
    s str
fn boxes2(bb ^^int, bs ^str, big ^Big, m Map[str, ^Big]) -> int:
    m['x'].a = 100
    if m['y'].a != 100:
        return -1
    return bb.*.* + bs.len() + big.f
big := ^Big{a: 1, b: 2, c: 3, d: 4, e: 5, f: 6, s: 'big'.repeat(20)}
var m Map[str, ^Big] = {}
m['x'] = big
m['y'] = big
t.eq(4 + 3 + 6, spawn boxes2(^^4, ^'abc', big, m).await())
t.eq(1, big.a)

--cytest: pass
