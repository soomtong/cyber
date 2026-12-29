use t 'test'

-- A map whose key runs code of the program for `hash` and `==`: the entry is used in all the ways that an entry of
-- another map is, and the statement can change the map after the entry was found (N-142).
type K:
    id int

fn (&K) hash() -> int:
    return self.id % 2

fn (&K) `==`(o K) -> bool:
    return self.id == o.id

fn (&K) @deinit():
    pass
fn (&K) @copy() -> K:
    return K{id: self.id}

type V:
    n    int
    name str
    xs   []int
    in   ^Map[K, int]

fn k(id int) -> K:
    return K{id: id}

fn v(n int) -> V:
    return V{n: n, name: 'v%{n}', xs: {n}, in: ^Map[K, int]{}}

type H:
    with NoCopy
    m Map[K, V]

fn bump(x &&int) -> int:
    x.* += 1
    return x.*

fn (&V) sum() -> int:
    return self.n + self.xs.len()

fn first(scope m &H) -> scope &V:
    return &m.m[k(1)]

global g H = {m: {}}

fn size_of_g() -> int:
    return g.m.size()

-- Changes the map while the statement that calls it uses an entry.
fn grow() -> int:
    for 10..40 |i|:
        g.m[k(i)] = v(i)
    return g.m.size()

fn check(h &&H):
    h.m[k(1)] = v(1)
    h.m[k(2)] = v(2)
    h.m[k(3)] = v(3)
    h.m[k(1)].n = 10
    h.m[k(1)].n += h.m[k(2)].n
    h.m[k(1)].name = 'x' + h.m[k(3)].name
    h.m[k(1)].xs.append(5)
    h.m[k(1)].xs[0] = h.m[k(3)].xs[0]
    h.m[k(1)].in.*[k(7)] = 70
    h.m[k(1)].in.*[k(7)] += 1
    t.eq(h.m[k(1)].n, 12)
    t.eq(h.m[k(1)].name, 'xv3')
    t.eq(h.m[k(1)].xs, {3, 5})
    t.eq(h.m[k(1)].in.*[k(7)], 71)
    t.eq(bump(&&h.m[k(1)].n), 13)
    t.eq(h.m[k(1)].sum() + h.m[k(2)].sum(), 18)
    t.eq(first(&h.*).n, 13)
    p := &h.m[k(2)]
    t.eq(p.name, 'v2')
    for h.m[k(1)].xs |x|:
        t.eq(x > 2, true)
    h.m.get_or_put(k(4), v(4)).n += 1
    h.m.get_or_put(k(4), v(9)).xs.append(8)
    t.eq(h.m[k(4)].n, 5)
    t.eq(h.m[k(4)].xs, {4, 8})
    t.eq(if (h.m[k(1)].n > 3) h.m[k(1)].name else h.m[k(2)].name, 'xv3')

l := H{m: {}}
check(&&l)
r := ^H{m: {}}
check(&&r.*)
r.m[k(1)].n = 1
r.m[k(1)].xs.append(size_of_g())
t.eq(r.m[k(1)].xs, {3, 5, 0})
g.m[k(1)] = v(1)
g.m[k(1)].n = size_of_g() + g.m[k(1)].n
g.m[k(1)].xs.append(size_of_g())
g.m.get_or_put(k(2), v(2)).n = 6
t.eq(g.m[k(1)].n + g.m[k(2)].n, 8)
t.eq(g.m[k(1)].xs, {1, 1})
g.m[k(1)].xs.append(grow())
g.m[k(2)].n = grow()
t.eq(g.m[k(1)].xs, {1, 1, 32})
t.eq(g.m[k(2)].n, 32)

rk := ^K{id: 3}
refs := Map[^K, ^V]{}
refs[rk] = ^V{n: 1, name: 'r', xs: {}, in: ^Map[K, int]{}}
refs[rk].n += 1
refs.get_or_put(rk, ^V{n: 9, name: 's', xs: {}, in: ^Map[K, int]{}}).n += 1
t.eq(refs[rk].n, 3)
byid := Map[int, V]{}
byid.get_or_put(1, v(1)).n += 1
byid.get_or_put(1, v(5)).n += 1
t.eq(byid[1].n, 3)

ms := Array[Map[K, []int]]{}
ms.append({})
ms[0][k(1)] = {1}
ms[0][k(1)].append(2)
t.eq(ms[0][k(1)], {1, 2})

--cytest: pass
