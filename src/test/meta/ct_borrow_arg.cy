use test

-- `&x` and `&&x` as compile-time arguments: a borrow of a local, of a field of one, or of a temporary that lives to
-- the end of the statement. A span literal borrows a temporary vector of its elements.
type P:
    x int
    s str

type Wrap:
    p P

fn id(scope p &P) -> scope &P:
    return p

fn bump(p &&P):
    p.* = P{x: p.x + 1, s: p.s}

fn incr(n &&int):
    n.* += 10

fn read(n &int) -> int:
    return n.* + 1

fn sum(xs [&]int) -> int:
    t := 0
    for 0..xs.len() |i|:
        t += xs[i]
    return t

fn first(scope xs [&]int) -> int:
    return xs[0]

fn pair(xs [&const]int) -> int:
    return xs[0] * 10 + xs[1]

fn join(xs [&]str) -> str:
    return xs[0] + xs[1]

fn temp() -> int:
    return id(&P{x: 3, s: 'abc'}).x

fn local() -> int:
    p := P{x: 3, s: 'a'}
    bump(&&p)
    bump(&&p)
    n := 5
    incr(&&n)
    return p.x * 100 + n + read(&7) + read(&n)

fn field() -> int:
    o := Wrap{p: P{x: 1, s: 'b'}}
    bump(&&o.p)
    return o.p.x

fn temp_ex() -> int:
    p := P{x: 4, s: 'c'}
    bump(&&P{x: 4, s: 'c'})
    return p.x

fn spans() -> int:
    return sum({1, 2, 3}) + first({4, 5}) + pair({6, 7})

fn text() -> str:
    return join({'abcdefghijklmnopqrstuvwxyz', '1'})

type W:
    n int
    p P

-- A borrow of a field or an element that is not boxed changes it in place.
fn small_place() -> int:
    o := W{n: 1, p: P{x: 2, s: 'a'}}
    incr(&&o.n)
    incr(&&o.p.x)
    a := [3]int{1, 2, 3}
    incr(&&a[1])
    return o.n * 1000 + o.p.x * 10 + a[1]

-- A borrow in a local follows the slot: more locals after it, and a new value assigned to the borrowed local.
fn kept() -> int:
    n := 5
    a1 := 1
    a2 := 1
    a3 := 1
    a4 := 1
    a5 := 1
    r := &n
    a6 := 1
    a7 := 1
    p := P{x: 3, s: 'abcdefghijklmnopqrstuvwxyzabcdefghijklmnopqrstuvwxyz'}
    rp := &p
    p = P{x: 4, s: 'qqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqq'}
    return r.* + a1 + a2 + a3 + a4 + a5 + a6 + a7 + rp.x * 100

-- A span literal in a local lives as long as the block.
fn span_local() -> int:
    var xs [&]int = {1, 2, 3}
    ys := [3]int{7, 8, 9}
    t := 0
    for 0..2 |i|:
        var zs [&]int = {i, 10}
        t += zs[0] + zs[1]
    return xs[0] + xs[2] + ys[0] + t

fn rds(p &str) -> int:
    return p.len()

-- A text literal in a local is a `str` for a `&str` parameter.
fn text_local() -> int:
    s := 'hello'
    return rds(&s)

-- A borrow without a target type is a `&str` too, also when a borrow with one follows.
fn text_kept() -> int:
    s := 'hello-hello-hello-hello-hello-hello-hello-hello-hello-hello'
    r := &s
    n := rds(&s)
    t := 'zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz'
    return n + r.*.len() + rds(r) + t.len()

fn deref2(pp &(&int)) -> int:
    return pp.*.*

fn borrow_param(n &int) -> int:
    return deref2(&n)

fn borrow_borrow() -> int:
    x := 7
    return borrow_param(&x)

const A = temp()
const B = local()
const C = field()
const D = temp_ex()
const E = spans()
const F = text()
const G = id(&P{x: 8, s: 'abc'}).x
const H = sum({1, 2}) + read(&41)
test.eq({A, B, C, D, E, G, H}, {3, 539, 2, 4, 77, 8, 45})
test.eq(F, 'abcdefghijklmnopqrstuvwxyz1')
test.eq({temp(), local(), field(), temp_ex(), spans()}, {A, B, C, D, E})
test.eq(text(), F)

const I = small_place()
const J = kept()
const K = span_local()
const L = text_local()
const M = borrow_borrow()
const N = text_kept()
test.eq({I, J, K, L, M, N}, {11132, 412, 32, 5, 7, 251})
test.eq({small_place(), kept(), span_local(), text_local(), borrow_borrow(), text_kept()}, {I, J, K, L, M, N})

--cytest: pass
