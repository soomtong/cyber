use test

-- A member moved after another member of the same local is a whole value (N-254): its parts can be read, borrowed or
-- passed in the same statement, in an index and in a later argument. Each value is destructed once.
global live int = 0

type R:
    n int
fn (&R) @deinit():
    live -= 1
fn (&R) @copy() -> R:
    live += 1
    return R{n: self.n}
fn mk(n int) -> R:
    live += 1
    return R{n: n}

type W:
    a R
    b R
type B:
    rs []R

fn mkw() -> W:
    return W{a: mk(5), b: mk(6)}
fn sidx(i int) -> int:
    return i
fn take(r R) -> int:
    return r.n
fn takeb3(xs &&[]R, r R, ok bool) -> int:
    if ok: return r.n + xs.len()
    return 0
fn peek(r &R) -> int:
    return r.n
fn o3(r R, n int, i int) -> int:
    return r.n + n + i

fn t(exp int, f Func[fn() -> int]):
    test.eq(exp, f())
    test.eq(0, live)

t(11, fn() -> int:
    w := mkw()
    x := move w.a
    y := (move w.b).n
    return x.n + y)
t(11, fn() -> int:
    w := mkw()
    return take(move w.a) + (move w.b).n)
t(11, fn() -> int:
    w := mkw()
    x := move w.a
    return x.n + peek(&(move w.b)))
t(5, fn() -> int:
    w := mkw()
    b := []B{B{rs: {mk(1)}}}
    x := move w.a
    b[sidx(0)].rs[(move w.b).n - 6] = mk(2)
    return x.n)
t(7, fn() -> int:
    w := mkw()
    b := []B{B{rs: {mk(1)}}}
    return takeb3(&&b[sidx(0)].rs, move w.a, (move w.b).n == 6) + 1)
t(12, fn() -> int:
    w := mkw()
    return o3(move w.a, (move w.b).n, sidx(1)))

-- A member whose own member moved is whole again once that member is assigned, and moves as a whole.
type V:
    w W
    k int
t(13, fn() -> int:
    v := V{w: mkw(), k: 1}
    x := move v.w.a
    v.w.a = mk(2)
    y := move v.w
    return x.n + y.a.n + y.b.n)

--cytest: pass
