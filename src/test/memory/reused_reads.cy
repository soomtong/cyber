use test

-- A place in memory that is read twice is read once (`mir_load.zig`) while nothing can have changed it. These are the
-- cases where the second read has to see a new value.
type Node:
    value int
    next Ptr[Node]

type Pair:
    a int
    b int

type Box:
    nodes []int
    n int

fn (&Box) swap(a int, b int):
    temp := self.nodes[a]
    self.nodes[a] = self.nodes[b]
    self.nodes[b] = temp

fn (&&Box) grow():
    self.nodes << self.nodes.len()
    self.n += 1

fn (&&Box) ends() -> int:
    if self.nodes.len() < 2:
        return -1
    first := self.nodes[0]
    self.grow()
    -- The call has changed the length and can have moved the buffer.
    return first * 100 + self.nodes[self.nodes.len() - 1]

-- The pointer points at a local that is written by its name.
fn by_name(n int) -> int:
    x := n
    p := *x
    a := p.*
    x = n + 5
    b := p.*
    return a * 100 + b

fn by_field(n int) -> int:
    s := Pair{a: n, b: n + 1}
    p := *s.b
    a := p.*
    s = Pair{a: 0, b: n + 7}
    return a * 100 + p.*

-- Two pointers to the same place.
fn by_alias(p Ptr[int], q Ptr[int]) -> int:
    a := p.*
    q.* = a + 1
    return a * 100 + p.*

-- The base of the place changes.
fn walk(first Ptr[Node]) -> int:
    at := first
    sum := at.value
    at = at.next
    sum = sum * 10 + at.value
    at = at.next
    return sum * 10 + at.value

fn branch(p Ptr[int], c bool) -> int:
    a := p.*
    if c:
        p.* = a * 2
    -- Two ways lead here, and one of them writes.
    return a * 100 + p.*

fn loop_(p Ptr[int], n int) -> int:
    sum := 0
    for 0..n:
        sum = sum * 10 + p.*
        p.* += 1
    return sum

type Outer:
    list []int
    out &&int

-- The element that is written is the length of another list.
fn (&&Outer) fill() -> int:
    before := self.out.*
    self.list[0] = before + 1
    self.out.* = self.list[0] + 1
    return before * 100 + self.out.*

box := Box{nodes: {4, 5, 6}, n: 0}
box.swap(0, 2)
test.eq(box.nodes[0] * 100 + box.nodes[1] * 10 + box.nodes[2], 654)
test.eq(box.ends(), 603)
test.eq(box.nodes.len() * 10 + box.n, 41)
test.eq(by_name(3), 308)
test.eq(by_field(3), 410)
fn aliases():
    v := 7
    test.eq(by_alias(*v, *v), 708)
    test.eq(branch(*v, false), 808)
    test.eq(branch(*v, true), 816)
    test.eq(loop_(*v, 3), 1600 + 170 + 18)
    c := Node{value: 3, next: none}
    b := Node{value: 2, next: *c}
    a := Node{value: 1, next: *b}
    test.eq(walk(*a), 123)
    n := 2
    o := Outer{list: {0}, out: &&n}
    test.eq(o.fill(), 204)
aliases()

--cytest: pass
