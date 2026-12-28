-- `m[k] op= v` with a key that owns memory and a map with a user `hash`. The left side was analyzed once to look for an
-- `op=` method, and when there was none, the copy of the key that the map holds while it looks for the entry was left
-- in a statement that nothing took. Each statement leaked a copy of the key (N-181).
use t 'test'

type K:
    s str
    t []int

fn (&K) hash() -> int:
    return self.s.len()

type V:
    n int

type Box:
    m Map[K, int]

global G Map[K, int] = {}
global GV Map[K, V] = {}
global GS Map[K, str] = {}
global GL Map[K, []int] = {}

fn bump(b &&Box, k K):
    b.m[k] *= 3
    b.m[k] -= 1

for 0..3 |i|:
    k := K{s: 'key%{i}', t: {i}}
    G[k] = 1
    G[k] += 1
    G[k] += 1
    G[K{s: 'key%{i}', t: {i}}] += 1
    GV[k] = V{n: 1}
    GV[k].n += 1
    GS[k] = 'a%{i}'
    GS[k] += 'b'
    GL[k] = {i}
    GL[k] += {i + 1}
    m := Map[K, int]{}
    m[k] = 2
    m[k] += 2
    r := ^Map[K, int]{}
    r.*[k] = 1
    r.*[k] += 4
    b := Box{m: {}}
    b.m[k] = 1
    bump(&&b, k)
    t.eq(m[k], 4)
    t.eq(r.*[k], 5)
    t.eq(b.m[k], 2)

k1 := K{s: 'key1', t: {1}}
t.eq(G[k1], 4)
t.eq(GV[k1].n, 2)
t.eq(GS[k1], 'a1b')
t.eq(GL[k1].len(), 2)

--cytest: pass
