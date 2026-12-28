-- The key of `m[k] op= y` that is a place and calls a function is evaluated once (N-236). It is copied into a hidden
-- local, so the read and the write find the same entry.
use t 'test'

global N int = 0

fn pick(scope ss &[]str) -> scope &str:
    N += 1
    return &ss[0]

fn f() -> int:
    N += 1
    return 0

type P:
    n int

fn pickp(scope ps &[]P) -> scope &P:
    N += 1
    return &ps[0]

fn pickn(scope xs &[]int) -> scope &int:
    N += 1
    return &xs[0]

fn grow(ss &&[]str) -> int:
    ss.append('b0')
    return 1

ss := []str{'a0'}
m := Map[str, int]{}
m['a0'] = 1

N = 0
m[pick(&ss).*] += 1
t.eq(1, N)
t.eq(2, m['a0'])

N = 0
m[ss[f()]] -= 1
t.eq(1, N)
t.eq(1, m['a0'])

xs := []int{2, 5}
ps := []P{{n: 0}}
N = 0
xs[pickp(&ps).n] *= 3
t.eq(1, N)
t.eq(6, xs[0])

ys := []int{1}
N = 0
xs[pickn(&ys).*] += 1
t.eq(1, N)
t.eq(6, xs[1])

-- The right side changes what the key was read from. The key is a copy, so it stays.
N = 0
m[pick(&ss).*] += grow(&&ss)
t.eq(1, N)
t.eq(2, m['a0'])
t.eq(2, ss.len())

-- A key read out of the list that the statement changes.
xs2 := []int{1, 0}
N = 0
xs2[pickn(&xs2).*] += 5
t.eq(1, N)
t.eq(5, xs2[1])

-- A struct key with its own copy and release. The key is copied into the hidden local, and a leak would fail the test.
global C int = 0
global D int = 0
type K:
    a int

fn (&K) @copy() -> K:
    C += 1
    return {a: self.a}

fn (&K) @deinit():
    D += 1

fn (&K) hash() -> int:
    return self.a

fn (&K) `==`(o &K) -> bool:
    return self.a == o.a

fn pickk(scope ks &[]K) -> scope &K:
    N += 1
    return &ks[0]

fn keyed():
    ks := []K{{a: 1}}
    km := Map[K, int]{}
    km[K{a: 1}] = 1
    N = 0
    km[pickk(&ks).*] += 1
    t.eq(1, N)
    t.eq(2, km[K{a: 1}])

C = 0
D = 0
keyed()
t.eq(true, C >= 1)

--cytest: pass
