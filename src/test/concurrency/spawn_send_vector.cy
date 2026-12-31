use t 'test'

-- A vector `[N]T` or a partial vector `[..N]T` is sent element by element, so its elements can hold references.
fn lens(xs [3]str) -> int:
    return xs[0].len() + xs[1].len() + xs[2].len()

t.eq(9, spawn lens([_]str{'a%{1}', 'bb%{2}', 'ccc%{3}'}).await())

-- Two elements that hold one box arrive as one object there, and the box here does not change.
type Big:
    a int
    s str

fn same(xs [2]^Big) -> bool:
    xs[0].a = 7
    return xs[1].a == 7

b := ^Big{a: 1, s: 'x%{1}'}
t.eq(true, spawn same([_]^Big{b, b}).await())
t.eq(1, b.a)

-- Only the elements up to the length of a partial vector are sent.
fn total(xs [..4]str) -> int:
    n := 0
    for 0..xs.len() |i|:
        n += xs[i].len()
    return n

var pv [..4]str = {}
pv << 'ab%{1}'
pv << 'cd%{2}'
t.eq(6, spawn total(pv).await())

-- A result.
fn mk(n int) -> [3]?str:
    return [_]?str{'r%{n}', none, 'q%{n}'}

r := spawn mk(5).await()
t.eq('r5', r[0].?)
t.eq(true, r[1] == none)
t.eq('q5', r[2].?)

fn boxes() -> [..3]^Big:
    var out [..3]^Big = {}
    out << ^Big{a: 9, s: 's%{1}'}
    return out

bs := spawn boxes().await()
t.eq(1, bs.len())
t.eq(9, bs[0].a)

-- A field of a record, a vector of vectors, and a vector of closures.
type P:
    name str
    pts  [2]^Big

fn sum_p(p P) -> int:
    return p.pts[0].a + p.pts[1].a

t.eq(5, spawn sum_p(P{name: 'n%{1}', pts: [_]^Big{^Big{a: 2, s: ''}, ^Big{a: 3, s: ''}}}).await())

fn nested(xs [2][2]str) -> str:
    return xs[1][0]

t.eq('c1', spawn nested([_][2]str{[_]str{'a%{1}', 'b'}, [_]str{'c%{1}', 'd'}}).await())

fn calls(fs [2]Func[fn(int) -> int]) -> int:
    return fs[0](1) + fs[1](2)

k := 10
f1 := fn(x int) -> int:
    return x + k
f2 := fn(x int) -> int:
    return x * k
t.eq(31, spawn calls([_]Func[fn(int) -> int]{f1, f2}).await())

-- A vector of no elements.
fn none_len(xs [0]str) -> int:
    return xs.len()

t.eq(0, spawn none_len([0]str{}).await())

fn none_res() -> [0]str:
    return {}

t.eq(0, spawn none_res().await().len())

-- A vector of `NoCopy` elements moves into the call.
fn count(ms [2]Map[str, int]) -> int:
    return ms[0]['a'] + ms[1]['b']

var ms [2]Map[str, int] = {Map[str, int]{}, Map[str, int]{}}
ms[0]['a'] = 1
ms[1]['b'] = 2
t.eq(3, spawn count(move ms).await())

-- Elements with a `@send` of the program, and a `@send` that sends a vector field with `dst.send`.
type W:
    s str
    v [..2]str

fn (&W) @send(dst Thread) -> W:
    return W{s: dst.send(&self.s), v: dst.send(&self.v)}

fn ws() -> [..2]W:
    var v [..2]str = {}
    v << 'v%{1}'
    var out [..2]W = {}
    out << W{s: 'w%{1}', v: v}
    return out

w := spawn ws().await()
t.eq('w1', w[0].s)
t.eq('v1', w[0].v[0])

--cytest: pass
