-- A borrow of the payload of an option of a reference (`&n.next.?` of `next ?^N`) points at the option's memory
-- (N-13).
use t 'test'

type N:
    v int
    next ?^N

type W:
    o ?^N

n := ^N{v: 1, next: ^N{v: 2, next: ^N{v: 3, next: none}}}
nx := &n.next.?
t.eq(2, nx.v)
nx2 := &&n.next.?
nx2.v = 5
t.eq(5, n.next.?.v)
t.eq(3, (&n.next.?.next.?).v)

var o ?^N = ^N{v: 7, next: none}
r := &o.?
t.eq(7, r.v)

w := W{o: ^N{v: 9, next: none}}
t.eq(9, (&w.o.?).v)
ws := []W{W{o: none}, W{o: ^N{v: 4, next: none}}}
e := &ws[1].o.?
t.eq(4, e.v)

fn next_of(scope n &N) -> scope &^N:
    return &n.next.?
t.eq(5, next_of(n).v)

--cytest: pass
