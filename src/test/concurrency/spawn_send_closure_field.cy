-- A record with a closure field is sent with a copy of the closure, as its other fields are.
use t 'test'

type Node:
    v    int
    next ?^Node
    f    Func[fn() -> int]

fn mk(k int) -> Node:
    return Node{v: 1, next: ^Node{v: 2, next: none, f: fn() -> int => k * 2}, f: fn() -> int => k}

n := spawn mk(5).await()
t.eq(5, n.f())
t.eq(10, n.next.?.f())

--cytest: pass
