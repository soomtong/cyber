-- A list copies an element with a `@copy` of the program by it, even when the element owns no memory, and copies it
-- once for each new list (N-246).
use t 'test'

global copies int = 0

type C:
    n int

fn (&C) @copy() -> C:
    copies += 1
    return C{n: self.n}

-- Borrows the elements, so it copies none.
fn ns(xs []C) -> str:
    s := ''
    for 0..xs.len() |i|:
        s += str(xs.span()[i].n)
    return s

fn take() -> int:
    n := copies
    copies = 0
    return n

xs := []C{C{n: 1}, C{n: 2}, C{n: 3}}
_ = take()

ys := xs.clone()
t.eq(take(), 3)
zs := xs + xs
t.eq(take(), 6)
ws := xs
ws.append(C{n: 4})
t.eq(take(), 3)
xs += C{n: 5}
t.eq(take(), 0)
xs << C{n: 6}
t.eq(take(), 0)
xs.append(C{n: 7})
t.eq(take(), 0)
t.eq(ns(xs), '123567')

a := xs.appended(C{n: 8})
t.eq(take(), 6)
b := xs.inserted(1, C{n: 9})
t.eq(take(), 6)
t.eq(ns(b), '1923567')
r := xs.removed(0)
t.eq(take(), 5)
t.eq(ns(r), '23567')
r2 := xs.removed(5)
t.eq(take(), 5)
t.eq(ns(r2), '12356')
f := []C(3, C{n: 4})
t.eq(take(), 3)
t.eq(ns(f), '444')

-- `insert` moves the elements after the index as bytes.
xs.insert(0, C{n: 0})
xs.insert(3, C{n: 9})
t.eq(take(), 0)
xs.insert(xs.len(), C{n: 8})
t.eq(take(), 0)
t.eq(ns(xs), '012935678')

-- Growing for a span moves the elements that are there and copies only the span.
gs := []C{C{n: 1}}
_ = take()
gs.append(ys.span())
t.eq(take(), 3)
gs.append(ys.span())
t.eq(take(), 3)
t.eq(ns(gs), '1123123')
gs.span()[0..3].set(ys.span())
t.eq(take(), 3)
gs.span()[3..].set(C{n: 0})
t.eq(ns(gs), '1230000')
_ = take()
t.eq(ns(ys), '123')
t.eq(ns(zs), '123123')
t.eq(ns(ws), '1234')
t.eq(ns(a), '1235678')

-- A shared buffer keeps its elements when the other list inserts.
ss := []str{'a', 'b'}
tt := ss
tt.insert(0, 'z')
tt.insert(2, 'y' + 'x')
t.eq(ss, {'a', 'b'})
t.eq(tt, {'z', 'a', 'yx', 'b'})
t.eq(tt.removed(1), {'z', 'yx', 'b'})
t.eq(tt.inserted(4, 'q'), {'z', 'a', 'yx', 'b', 'q'})

--cytest: pass
