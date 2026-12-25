use t 'test'

-- Slices of values that can be sent, and plain records of them, go to a spawned thread and come back without a
-- `@send` of their own: each is copied into the heap of the thread that receives it.
type Found:
    port  int
    name  str
    notes []str
    seen  ?[]int

fn total(xs []int) -> int:
    t := 0
    for xs |x|:
        t += x
    return t

fn find(from int, n int) -> []Found:
    var res []Found = {}
    for from..from + n |p|:
        res += Found{port: p, name: 'p%{p}', notes: {'a', 'é%{p}'}, seen: if (p % 2 == 0) []int{p, p} else none}
    return res

fn grid(n int) -> [][]str:
    var rows [][]str = {}
    for 0..n |r|:
        var row []str = {}
        for 0..n |c|:
            row += '%{r}.%{c}'
        rows += row
    return rows

fn maybe(n int) -> ?[]str:
    return if (n > 0) []str{'x'} else none

fn fails(n int) -> ![]Found:
    if n < 0:
        return error.InvalidArgument
    return find(n, 1)

fn first_name(xs []Found) -> str:
    return xs[0].name

t.eq(6, spawn total({1, 2, 3}).await())
t.eq(0, spawn total({}).await())
big := []int(10000, 1)
t.eq(10000, spawn total(big).await())
-- A sub-slice sends its own elements alone.
t.eq(3, spawn total(big[5..8]).await())

found := spawn find(80, 3).await()
t.eq(3, found.len())
t.eq('p81', found[1].name)
t.eq('é82', found[2].notes[1])
t.eq(true, found[1].seen == none)
t.eq(82, found[2].seen.?[1])
t.eq('p80', spawn first_name(found).await())

rows := spawn grid(3).await()
t.eq('2.1', rows[2][1])
t.eq('x', spawn maybe(1).await().?[0])
t.eq(true, spawn maybe(0).await() == none)
t.eq(5, spawn fails(5).await()![0].port)
t.eq(error.InvalidArgument, spawn fails(-1).await().unwrap_error())

-- A type that holds itself through a slice, also two that hold each other.
type Tree:
    name str
    kids []Tree

fn build(depth int) -> Tree:
    var kids []Tree = {}
    if depth > 0:
        kids += build(depth - 1)
        kids += build(depth - 1)
    return Tree{name: 'd%{depth}', kids: kids}

fn count(t Tree) -> int:
    n := 1
    for t.kids |k|:
        n += count(k)
    return n

t.eq(15, count(spawn build(3).await()))
t.eq(7, spawn count(build(2)).await())

type A:
    bs []B
type B:
    all []A
    n  int

fn mk_a() -> A:
    return A{bs: {B{all: {}, n: 5}}}
t.eq(5, spawn mk_a().await().bs[0].n)

-- Bytes go as one copy.
bytes := []byte(1 << 20, 7)
fn sum_bytes(b []byte) -> int:
    t := 0
    for b |x|:
        t += x
    return t
t.eq(7 << 20, spawn sum_bytes(bytes).await())

--cytest: pass
