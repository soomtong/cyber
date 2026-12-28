-- A write through the borrow that a `scope` call of the program returns (`@index_addr`, `first(&G).*`) on a global, a
-- place behind a reference or a list element. The statement marks the receiver for the call, and the write is the use
-- of that borrow, not a change behind it (N-249).
use test

type It:
    s  str
    n  int
    xs []str

type Box:
    v []str
fn (scope &Box) @index_addr(i int) -> scope &str:
    return &self.v[i]

type BoxI:
    w [2]It
fn (scope &BoxI) @index_addr(i int) -> scope &It:
    return &self.w[i]

type BoxL:
    v [1][]str
fn (scope &BoxL) @index_addr(k str) -> scope &[]str:
    return &self.v[0]

type BoxO:
    v [1]BoxI
fn (scope &BoxO) @index_addr(k str) -> scope &BoxI:
    return &self.v[0]

type W:
    b BoxI

fn first(scope b &Box) -> scope &str:
    return &b.v[0]
fn mk(n int) -> str:
    return 'x%{n}y'
fn it(n int) -> It:
    return It{s: 'q%{n}', n: n, xs: {'e%{n}'}}

global GB Box = Box{v: {'a', 'b'}}
global GI BoxI = BoxI{w: {it(1), it(2)}}
global GL BoxL = BoxL{v: {{'a'}}}
global GO BoxO = BoxO{v: {BoxI{w: {it(1), it(2)}}}}
global GR ^Box = ^Box{v: {'a', 'b'}}
global GLB []Box = {}
global GMB Map[int, Box] = {}

-- An element, a field of an element, and the whole element.
fn assign():
    GB[0] = mk(1)
    test.eq('x1y', GB.v[0])
    GI[0].s = mk(2)
    GI[1].n = mk(3).len()
    GI[1].xs = {mk(4)}
    test.eq('x2y', GI.w[0].s)
    test.eq(3, GI.w[1].n)
    test.eq('x4y', GI.w[1].xs[0])
    GI[0] = it(5)
    test.eq('q5', GI.w[0].s)
    GI[0].xs[0] = mk(6)
    test.eq('x6y', GI.w[0].xs[0])
    k := mk(0)
    GO[k][1].s = mk(7)
    test.eq('x7y', GO.v[0].w[1].s)
    for 0..2 |i|:
        GB[i] = mk(i)
    test.eq('x1y', GB.v[1])

-- The right side reads through a `scope` call on the same global, and `op=` reads the place first.
fn reads():
    GB[0] = GB[1]
    test.eq('x1y', GB.v[0])
    GB[1] = first(&GB).*
    GB[0] += 'z'
    test.eq('x1yz', GB.v[0])
    first(&GB).* = mk(8)
    test.eq('x8y', GB.v[0])
    GI[0].s += 'w'
    GI[0].n += 2
    test.eq('q5w', GI.w[0].s)
    test.eq(7, GI.w[0].n)
    GI[1].s = GI[0].s
    test.eq('q5w', GI.w[1].s)

-- A method that changes the element in place, which takes the value out of the global while it runs.
fn calls():
    GL[mk(1)].append(mk(2))
    GL[mk(1)] += {mk(3)}
    test.eq(3, GL.v[0].len())
    test.eq('x3y', GL.v[0][2])
    GI[0].xs.append(mk(4))
    test.eq('x4y', GI.w[0].xs[1])

-- A global reference, a list and a map that hold the receiver.
fn holders():
    GR[0] = mk(1)
    test.eq('x1y', GR.v[0])
    GR.*[1] = mk(2)
    GR[1] += 'z'
    test.eq('x2yz', GR.v[1])
    GLB.append(Box{v: {'a'}})
    GMB[1] = Box{v: {'a'}}
    GLB[0][0] = mk(3)
    GMB[1][0] = mk(4)
    GLB[0][0] += 'l'
    test.eq('x3yl', GLB[0].v[0])
    test.eq('x4y', GMB[1].v[0])

-- A field of a local reference and an element of a local list.
fn locals():
    p := ^W{b: BoxI{w: {it(1), it(2)}}}
    p.b[0].s = mk(1)
    p.b[0].s += 'z'
    p.b[1] = it(3)
    test.eq('x1yz', p.b.w[0].s)
    test.eq('q3', p.b.w[1].s)
    ws := []W{W{b: BoxI{w: {it(1), it(2)}}}}
    ws[0].b[0].s = mk(2)
    ws[0].b[1].xs.append(mk(3))
    test.eq('x2y', ws[0].b.w[0].s)
    test.eq('x3y', ws[0].b.w[1].xs[1])
    q := ^Box{v: {'a'}}
    q[0] = mk(4)
    test.eq('x4y', q.v[0])

assign()
reads()
calls()
holders()
locals()

--cytest: pass
