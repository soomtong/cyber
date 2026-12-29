use t 'test'

-- Keys and values with a `@deinit`, and a `HashMap` with functions of the program: `m[k]` and `get_or_put` drop each
-- once and the statement can change the map after the entry was found (N-142).
type K:
    id int
type V:
    n int
global drops int = 0
fn (&K) hash() -> int:
    return self.id
fn (&&K) @deinit():
    drops += 1
fn (&K) @copy() -> K:
    return K{id: self.id}
fn (&&V) @deinit():
    drops += 1
fn (&V) @copy() -> V:
    return V{n: self.n}
fn my_hash(k int) -> int:
    return k % 3
fn my_eq(a int, b int) -> bool:
    return a == b
global g HashMap[int, []int, my_hash, my_eq] = {}
fn grow() -> int:
    for 10..40 |i|: g[i] = {i}
    return g.size()
m := Map[K, int]{}
m[K{id: 1}] = 1
m[K{id: 1}] += 4
m.get_or_put(K{id: 2}, 7).* += 1
m.get_or_put(K{id: 2}, 9).* += 1
t.eq(m[K{id: 1}] * 100 + m[K{id: 2}], 509)
mv := Map[K, V]{}
mv.get_or_put(K{id: 1}, V{n: 1}).n += 1
mv.get_or_put(K{id: 1}, V{n: 5}).n += 1
t.eq(mv[K{id: 1}].n, 3)
sv := Map[str, V]{}
sv.get_or_put('a', V{n: 1}).n += 1
sv.get_or_put('a', V{n: 5}).n += 1
t.eq(sv['a'].n, 3)
g[1] = {1}
g[1].append(grow())
t.eq(g[1], {1, 31})

-- A receiver that a lambda captured: its own copy of the reference gets no mark.
type N:
    with NoCopy
    c Map[K, V]
    l []int

fn first(scope n &N) -> scope &int:
    return &n.l[0]

fn sorted(n ^N) -> []int:
    ks := []int{1, 2, 3}
    ks.sort_by_key(|r| -n.c[K{id: r}].n * first(n).*)
    return ks

n := ^N{c: {}, l: {1}}
for {1, 2, 3} |i|:
    n.c[K{id: i}] = V{n: i}
t.eq(sorted(n), {3, 2, 1})

--cytest: pass
