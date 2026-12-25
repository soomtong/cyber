-- A managed value written to a place that a call finds (`v[next()] = x`): the call runs once, and the old value is
-- destructed after the new one is in the place.
use t 'test'

global log []str = {}
global stop bool = false

type Res:
    id int
fn (&Res) @deinit():
    log << 'drop %{self.id}'
    if stop:
        suspend

type Ctr:
    n int
fn next(c ^Ctr) -> int:
    c.n += 1
    log << 'next %{c.n - 1}'
    return c.n - 1

type Pair:
    r ^Res
    k int
fn pick(c ^Ctr, scope v &&[2]^Res) -> scope &&^Res:
    _ = next(c)
    return &&v[0]

fn elems():
    c := ^Ctr{n: 0}
    v := [3]^Res{^Res{id: 1}, ^Res{id: 2}, ^Res{id: 3}}
    v[next(c)] = ^Res{id: 5}
    t.eq(v[0].id, 5)
    t.eq(v[1].id, 2)
    ps := [2]Pair{Pair{r: ^Res{id: 6}, k: 0}, Pair{r: ^Res{id: 7}, k: 1}}
    ps[next(c)].r = ^Res{id: 8}
    t.eq(ps[1].r.id, 8)
    c.n = 0
    s := [2]?str{'a', 'b'}
    s[next(c)] = 'x' + 'y'
    t.eq(s[0].?, 'xy')
    w := [2]^Res{^Res{id: 10}, ^Res{id: 11}}
    pick(c, &&w).* = ^Res{id: 12}
    t.eq(w[0].id, 12)
    t.eq(c.n, 2)
    -- The write through a pointer that the alias check holds (`rv[next()].*`).
    c.n = 0
    rv := [2]^Pair{^Pair{r: ^Res{id: 20}, k: 0}, ^Pair{r: ^Res{id: 21}, k: 1}}
    rv[next(c)].* = Pair{r: ^Res{id: 22}, k: 2}
    t.eq(rv[0].r.id, 22)
    t.eq(rv[1].r.id, 21)
    t.eq(c.n, 1)

elems()
t.eq(log, {'next 0', 'drop 1', 'next 1', 'drop 7', 'next 0', 'next 1', 'drop 10',
    'next 0', 'drop 20', 'drop 22', 'drop 21', 'drop 12', 'drop 11', 'drop 6', 'drop 8', 'drop 5', 'drop 2', 'drop 3'})

-- The old value's destructor suspends and the fiber is cancelled: the place holds the new value.
type S:
    name str
    r ^Res
fn set(p &&S, v S):
    p.* = v
fn w1():
    a := S{name: 'a-long-string-that-is-not-short', r: ^Res{id: 1}}
    set(&&a, S{name: 'b-long-string-that-is-not-short', r: ^Res{id: 2}})
fn w2():
    c := ^Ctr{n: 0}
    v := [2]^Res{^Res{id: 1}, ^Res{id: 2}}
    v[next(c)] = ^Res{id: 3}

-- A global (N-72).
global GS ?S = none
global GR ?^Res = none
fn w3():
    GS = S{name: 'c-long-string-that-is-not-short', r: ^Res{id: 4}}
fn w4():
    GR = none
-- A member that was moved out and is assigned again, while the old value's other members are destructed (N-72).
type T2:
    a S
    b S
type O:
    k int
    in T2
fn w5():
    h := O{k: 1, in: T2{a: S{name: 'd', r: ^Res{id: 5}}, b: S{name: 'e', r: ^Res{id: 6}}}}
    x := move h.in.a
    h.in = T2{a: S{name: 'f', r: ^Res{id: 7}}, b: S{name: 'g', r: ^Res{id: 8}}}
    t.eq(x.r.id + h.in.a.r.id, 12)
-- A call between the move and the assignment builds a cancel pad with the same live locals: the pad of the
-- assignment destructs the revived member, and that of a later call does not destruct the moved one.
fn nop():
    pass
fn w6():
    h := O{k: 1, in: T2{a: S{name: 'd', r: ^Res{id: 11}}, b: S{name: 'e', r: ^Res{id: 12}}}}
    x := move h.in.a
    nop()
    h.in = T2{a: S{name: 'f', r: ^Res{id: 13}}, b: S{name: 'g', r: ^Res{id: 14}}}
    t.eq(x.r.id + h.in.a.r.id, 24)
fn eat(s S):
    suspend
fn w7():
    h := O{k: 1, in: T2{a: S{name: 'd', r: ^Res{id: 15}}, b: S{name: 'e', r: ^Res{id: 16}}}}
    nop()
    eat(move h.in.a)

GS = S{name: 'h-long-string-that-is-not-short', r: ^Res{id: 9}}
GR = ^Res{id: 10}
for {w1, w2, w3, w4, w5, w6, w7} |w|:
    fb := fiber w()
    stop = true
    _ = fb.resume()
    _ = fb.cancel()
    stop = false
t.eq(GS.?.r.id, 4)
t.assert(GR == none)
GS = none

--cytest: pass
