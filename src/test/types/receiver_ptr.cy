use t 'test'

-- A method that takes the receiver by pointer.
type Node:
    value int

fn (Ptr[Node]) inc(n int):
    self.value += n

type Box[T Any]:
    x T

fn (Ptr[Box[]]) get() -> T:
    return self.x

n := Node{value: 1}
p := *n
p.inc(2)
n.value += 10
t.eq(13, n.value)

b := Box[int]{x: 5}
q := *b
t.eq(5, q.get())

--cytest: pass
