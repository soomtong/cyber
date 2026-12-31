use test

-- The right side of an assignment can replace the object or the list that holds the place. The keys of the place are
-- evaluated first, then the right side, then the place is found, so the value goes to the new object (N-79).
type N:
    v int
    s str
    xs []int
    o ?int
    n ?^N

fn mk(v int) -> ^N:
    return ^N{v: v, s: 'n%{v}', xs: {v, v}, o: none, n: none}

global R ^N = mk(1)

fn swap() -> int:
    R = mk(200)
    return 7

fn swap_str() -> str:
    return 'k%{swap()}'

-- A field, through a global reference.
R.v = swap()
test.eq(R.v, 7)
test.eq(R.s, 'n200')
R.v += swap()
test.eq(R.v, 14)
R.s = swap_str()
test.eq(R.s, 'k7')
R.o = swap()
test.eq(R.o.?, 7)

-- An element of a list in the object.
R.xs[0] = swap()
test.eq(R.xs, []int{7, 200})
R.xs[swap() - 6] = 9
test.eq(R.xs, []int{200, 9})

-- The value behind the reference itself.
global RI ^int = ^1
fn swap_int() -> int:
    RI = ^50
    return 7
RI.* = swap_int()
test.eq(RI.*, 7)

global RL ^[]int = ^[]int{1, 2}
fn swap_list() -> int:
    RL = ^[]int{8, 8}
    return 7
RL[0] = swap_list()
test.eq(RL.*, []int{7, 8})

-- A method reads its borrowed receiver after the call on the right. The left operand of an operator is read at its
-- turn when it is a `str` behind a reference (N-80).
R = mk(1)
test.eq(R.s + swap_str(), 'n1k7')
R = mk(1)
test.eq(R.s.replace('n', swap_str()), 'k7200')

-- An optional reference in the path.
a := mk(1)
a.n = mk(2)
b := a
fn swap_next(n ^N) -> int:
    n.n = mk(300)
    return 7
a.n.?.v = swap_next(b)
test.eq(a.n.?.v, 7)
a.n.?.v += swap_next(b)
test.eq(a.n.?.v, 14)

-- An element of a list that the right side replaces.
type E:
    v int
    s str

fn es(v int) -> []E:
    return []E{E{v: v, s: 'e%{v}'}, E{v: v + 1, s: 'f%{v}'}}

fn grow(xs &&[]E) -> int:
    xs.* = es(70)
    return 7

xs := es(1)
xs[0].v = grow(&&xs)
test.eq(xs[0].v, 7)
test.eq(xs[0].s, 'e70')

p := ^[]E{}
q := p
fn reset(p ^[]E) -> int:
    p.* = es(80)
    return 5
p.* = es(1)
p[0].v = reset(q)
test.eq(p[0].v, 5)
p[1].v += reset(q)
test.eq(p[1].v, 86)

global M Map[str, E] = {a: E{v: 1, s: 'x'}}
fn new_map() -> int:
    M = {a: E{v: 100, s: 'y%{1}'}}
    return 7
M['a'].v = new_map()
test.eq(M['a'].v, 7)
test.eq(M['a'].s, 'y1')

type V:
    a [2]int
global W ^V = ^V{a: {1, 2}}
fn new_vec() -> int:
    W = ^V{a: {8, 9}}
    return 1
W.a[0] = new_vec()
test.eq(W.a[0], 1)
test.eq(W.a[1], 9)

-- The keys run before the right side, for a value that owns memory too.
var log []str = {}
fn note(log &&[]str, s str, i int) -> int:
    log.append(s)
    return i
ys := es(1)
ys[note(&&log, 'key', 0)].v = note(&&log, 'right', 5)
ys[note(&&log, 'key', 1)].s = 'v%{note(&&log, "right", 6)}'
test.eq(log, []str{'key', 'right', 'key', 'right'})
test.eq(ys[0].v, 5)
test.eq(ys[1].s, 'v6')

-- Through an option, with one evaluation of the key for `+=` (N-73).
type D:
    o ?E
ds := []D{D{o: E{v: 1, s: 'd'}}}
log = {}
ds[note(&&log, 'key', 0)].o.?.v = note(&&log, 'right', 5)
ds[note(&&log, 'key', 0)].o.?.s = 'v%{note(&&log, "right", 6)}'
ds[note(&&log, 'key', 0)].o.?.v += note(&&log, 'right', 1)
ds[note(&&log, 'key', 0)].o.?.s += 'w'
test.eq(log, []str{'key', 'right', 'key', 'right', 'key', 'right', 'key'})
test.eq(ds[0].o.?.v, 6)
test.eq(ds[0].o.?.s, 'v6w')

-- Keys that are calls, below a global reference.
type G:
    m Map[str, D]
    l []D
fn mkg(v int) -> ^G:
    return ^G{m: {'a1': D{o: E{v: v, s: 'm%{v}'}}}, l: {D{o: E{v: v, s: 'l%{v}'}}}}
global GG ^G = mkg(1)
fn swapg(v int) -> int:
    GG = mkg(v)
    return 7
fn key(i int) -> str:
    return 'a%{i}'
fn zero() -> int:
    return 0
GG.l[zero()].o.?.v = swapg(10)
test.eq(GG.l[0].o.?.v, 7)
GG.l[zero()].o.?.s = 's%{swapg(20)}'
test.eq(GG.l[0].o.?.s, 's7')
GG.m[key(1)].o.?.v += swapg(30)
test.eq(GG.m['a1'].o.?.v, 27)
-- The old value is read first, like the `int` above (N-80), and the result goes to the new place.
GG.m[key(1)].o.?.s += 's%{swapg(40)}'
test.eq(GG.m['a1'].o.?.s, 'm30s7')
GG.m[key(swapg(50) - 6)].o.?.s = 'k'
test.eq(GG.m['a1'].o.?.s, 'k')
-- The left `str` is read at its turn, before the right operand replaces `GG` (N-80).
test.eq(GG.l[swapg(60) - 7].o.?.s + GG.m[key(swapg(61) - 6)].o.?.s, 'l60m61')

-- A list below a key that is a call: the key is taken once by each use of the place.
type L:
    ys []int
    zs [2]int
fn mkl(v int) -> ^Map[str, L]:
    m := Map[str, L]{}
    m['a1'] = L{ys: {v}, zs: {v, v}}
    return ^m
global LL ^Map[str, L] = mkl(1)
fn swapl(v int) -> int:
    LL = mkl(v)
    return 7
LL.*[key(1)].ys[0] += 1
LL.*[key(1)].zs[zero()] += 1
test.eq(LL.*['a1'].ys, []int{2})
test.eq(LL.*['a1'].zs[0], 2)
LL.*[key(1)].zs[0] = swapl(4)
test.eq(LL.*['a1'].zs[0], 7)
LL.*[key(1)].ys << 5
test.eq(LL.*['a1'].ys, []int{4, 5})
LL.*[key(1)].ys << swapl(6)

-- A managed value in an element of a list below such a key.
fn elem_below_key():
    var le Map[str, []E] = {a1: {E{s: 'e%{1}', v: 1}}}
    le[key(1)][0].s = 'q%{1}'
    test.eq(le['a1'][0].s, 'q1')
    le[key(1)][0].s += 'r%{2}'
    test.eq(le['a1'][0].s, 'q1r2')
    le[key(1)][0].v += 2
    test.eq(le['a1'][0].v, 3)
    var ml Map[str, []str] = {a1: {'l%{1}'}}
    ml[key(1)][0] = 'v%{1}'
    ml[key(1)][zero()] += 'w%{2}'
    test.eq(ml['a1'][0], 'v1w2')
elem_below_key()

-- A local reference that the right side replaces.
fn renew(p &&^N) -> int:
    p.* = mk(100)
    return 7
fn local_ref():
    var p ^N = mk(1)
    p.v = renew(&&p)
    test.eq(p.v, 7)
    p = mk(1)
    p.xs[0] = renew(&&p)
    test.eq(p.xs, []int{7, 100})
    p = mk(1)
    -- The left `str` behind the reference is read at its turn (N-80). The method below reads its receiver after.
    test.eq(p.s + 'k%{renew(&&p)}', 'n1k7')
    p = mk(1)
    test.eq(p.xs.contains(renew(&&p)), false)
local_ref()

-- A cancelled right side destructs the key once.
fn pause() -> int:
    suspend
    return 3
fn paused():
    GG.m[key(1)].o.?.v = pause()
fb := fiber paused()
_ = fb.resume()
_ = fb.cancel()

-- An error of the right side leaves the place alone.
fn fail() -> !int:
    return error.Bad
fn try_store(ys &&[]E, k str) -> !void:
    ys[k.len()].s = 'v%{fail()!}'
try_store(&&ys, 'a') !else |e|:
    test.eq(e, error.Bad)
test.eq(ys[1].s, 'v6')
--cytest: pass
