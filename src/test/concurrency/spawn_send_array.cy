use t 'test'

-- An `Array` is sent to a spawned thread and back: its elements are copied into the heap of the other thread.
fn squares(n int) -> Array[int]:
    res := Array[int]{}
    for 0..n |i|:
        res.append(i * i)
    return res

fn sum(a Array[int]) -> int:
    n := 0
    for a |x|:
        n += x
    return n

sq := spawn squares(100).await()
t.eq(100, sq.len())
t.eq(9801, sq[99])
-- The copy has as much room as it has elements.
t.eq(100, sq.cap())
-- The copy grows as an `Array` of its own.
sq.append(1)
t.eq(101, sq.len())

-- An argument: an `Array` is `NoCopy`, so it moves into the call.
t.eq(328351, spawn sum(move sq).await())

-- Elements with references are sent one by one.
fn words(n int) -> Array[str]:
    res := Array[str]{}
    for 0..n |i|:
        res.append('ünï-' + i.fmt())
    return res

fn join(a Array[str]) -> str:
    res := ''
    for a |w|:
        res += w
    return res

ws := spawn words(3).await()
t.eq('ünï-2', ws[2])
t.eq('ünï-0ünï-1ünï-2', spawn join(move ws).await())

-- An empty list, and one that was emptied.
t.eq(0, spawn sum(Array[int]{}).await())
fn emptied() -> Array[str]:
    res := Array[str]{'a', 'b'}
    res.clear()
    return res
t.eq(0, spawn emptied().await().len())

-- A record that holds a list, and a list of records that hold lists and maps.
type Hit:
    name  str
    ports Array[int]
    tags  Map[str, int]

fn scan(n int) -> Array[Hit]:
    res := Array[Hit]{}
    for 0..n |i|:
        ports := Array[int]{}
        ports.append(i)
        ports.append(i + 1)
        res.append(Hit{name: 'h%{i}', ports: move ports, tags: {'n': i}})
    return res

hits := spawn scan(3).await()
t.eq(3, hits.len())
t.eq('h2', hits[2].name)
t.eq(3, hits[2].ports[1])
t.eq(2, hits[2].tags['n'])

-- A `Heap` is sent with the order of its elements, so it is still a heap there.
fn top(xs []int) -> Heap[int]:
    var h Heap[int] = {}
    for xs |x|:
        h.push(x)
    return h

h := spawn top({5, 1, 9, 3}).await()
t.eq(4, h.len())
fn drain(h Heap[int]) -> []int:
    var res []int = {}
    while h.pop() |x|:
        res += x
    return res
t.eq_slice({1, 3, 5, 9}, spawn drain(move h).await())

-- An element whose type has a `@send` is sent with it, even when it has no references. A slice does the same.
type Tag:
    v int

fn (&Tag) @send(dst Thread) -> Tag:
    return Tag{v: self.v + 100}

fn tags() -> Array[Tag]:
    return {Tag{v: 1}, Tag{v: 2}}

fn tag_slice() -> []Tag:
    return {Tag{v: 1}}

t.eq(102, spawn tags().await()[1].v)
t.eq(101, spawn tag_slice().await()[0].v)

-- Lists of lists, and an optional list.
fn grid() -> Array[Array[str]]:
    res := Array[Array[str]]{}
    for 0..2 |i|:
        row := Array[str]{}
        row.append('r%{i}')
        res.append(move row)
    return res

fn maybe(n int) -> ?Array[int]:
    if n == 0:
        return none
    return Array[int]{n}

t.eq('r1', spawn grid().await()[1][0])
t.eq(7, spawn maybe(7).await().?[0])
t.eq(true, spawn maybe(0).await() == none)

-- A type that holds itself through a list, and types that hold each other through lists and maps.
type Tree:
    v    int
    kids Array[Tree]

fn tree() -> Tree:
    kids := Array[Tree]{}
    kids.append(Tree{v: 2, kids: {}})
    return Tree{v: 1, kids: move kids}

t.eq(2, spawn tree().await().kids[0].v)

type A:
    m Map[str, B]

type B:
    m Map[str, A]
    xs Array[A]

-- The check of `spawn` looks through both maps and the list without nesting too deeply. (A map literal needs values
-- that can be copied, so the value here is `none`.)
fn pair() -> ?A:
    return none

t.eq(true, spawn pair().await() == none)

--cytest: pass
