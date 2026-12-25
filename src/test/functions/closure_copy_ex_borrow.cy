use t 'test'

-- An exclusive borrow of a copy that a lambda keeps changes the copy, not the local.
type Acc:
    total int
    items []int

type Outer:
    acc Acc
    tag str

fn (&&Acc) add(n int):
    self.total += n
    self.items.append(n)

fn bump(a &&Acc):
    a.total += 10

acc := Acc{total: 0, items: {}}
o := Outer{acc: Acc{total: 100, items: {}}, tag: 't'}
f := fn(x int) -> int:
    acc.add(x)
    bump(&&acc)
    o.acc.add(x)
    bump(&&o.acc)
    return acc.total + o.acc.total + acc.items.len()
t.eq(f(3), 127)
-- The copy keeps the changes from one call to the next.
t.eq(f(3), 154)
t.eq(acc.total, 0)
t.eq(acc.items.len(), 0)
t.eq(o.acc.total, 100)

-- A borrow of the local itself is no borrow of the copy.
r := &acc
g := fn() -> int:
    acc.add(5)
    return acc.total
t.eq(g(), 5)
t.eq(r.total, 0)

--cytest: pass
