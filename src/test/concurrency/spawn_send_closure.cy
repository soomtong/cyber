-- A closure `Func[...]` is sent as a new function object that runs the same code, with copies of what it captured
-- (`project_closure_send.md`). Within one transfer, one object arrives as one object.
use t 'test'
use math

type Node:
    v int

fn plus_one(x int) -> int:
    return x + 1

fn call(f Func[fn(int) -> int], x int) -> int:
    return f(x)

-- A function without captures, and closures of a value, a string, a list and a box.
t.eq(3, spawn call(plus_one, 2).await())
k := 10
t.eq(12, spawn call(fn(x int) -> int => x + k, 2).await())
name := 'abc'.repeat(20)
t.eq(62, spawn call(fn(x int) -> int => x + name.len(), 2).await())
xs := ^Array[int]{4, 5}
t.eq(11, spawn call(fn(x int) -> int => x + xs.len() + xs[1], 4).await())
sl := []int{1, 2, 3}
t.eq(5, spawn call(fn(x int) -> int => x + sl.len(), 2).await())
node := ^Node{v: 7}
t.eq(9, spawn call(fn(x int) -> int => x + node.v, 2).await())

-- The box that a closure shares with this thread is a new box there: a change on that thread stays there.
fn bump(f Func[fn() -> int], n ^Node) -> int:
    n.v += 100
    return f()

t.eq(107, spawn bump(fn() -> int => node.v, node).await())
t.eq(7, node.v)

-- Closures in a list and in a record, one closure twice, and one that captures another closure.
type Job:
    name str
    run  Func[fn(int) -> int]

fn run_all(jobs Array[Job], same []Func[fn(int) -> int]) -> int:
    var n int = 0
    for jobs |j|:
        n += j.run(1)
    for same |f|:
        n += f(1)
    return n

add := fn(x int) -> int => x + k
twice := fn(x int) -> int => add(add(x))
var jobs Array[Job] = {}
jobs += Job{name: 'a', run: add}
jobs += Job{name: 'b', run: twice}
-- 11 + 21 + 11 + 11
t.eq(54, spawn run_all(move jobs, {add, add}).await())

-- A closure as a result.
fn make(n int) -> Func[fn(int) -> int]:
    base := 'xy'.repeat(n)
    return fn(x int) -> int => x + base.len()

f := spawn make(3).await()
t.eq(7, f(1))

-- A host function as a `Func`, as an argument and as a result.
fn callf(f Func[fn(float) -> float], x float) -> float:
    return f(x)

fn host() -> Func[fn(float) -> float]:
    return math.sqrt

t.eq(3.0, spawn callf(math.sqrt, 9.0).await())
sq := spawn host().await()
t.eq(4.0, sq(16.0))

-- A closure that came back from a thread is sent again.
t.eq(8, spawn call(spawn make(2).await(), 4).await())

-- A closure that captured a `^Func` cannot be sent, but the program can still send other closures.
type H:
    cb ^Func[fn(int) -> int]

h := H{cb: ^add}
local := fn(x int) -> int => h.cb.*(x)
t.eq(11, local(1))
t.eq(12, spawn call(fn(x int) -> int => x + k, 2).await())

--cytest: pass
