use test

-- A type with a `@deinit` and no `@copy` is `NoCopy` (N-260): a local, a field of a local and a value that a call
-- returns move where a copy would be made, so each value is destructed once. A copy of such a type used to be a copy
-- byte for byte, and both values ran the `@deinit`.
global live int = 0

type R:
    n int
fn (&R) @deinit():
    live -= 1
fn mk(n int) -> R:
    live += 1
    return R{n: n}

type W:
    r R
    k int

type C enum:
    case one R
    case nothing

fn eat(r R) -> int:
    return r.n

fn t(exp int, f Func[fn() -> int]):
    live = 0
    test.eq(exp, f())
    test.eq(0, live)

-- A local moves into another local, a parameter, a field, a box and a list that moves its elements.
t(1, fn() -> int:
    x := mk(1)
    z := x
    return z.n)
t(2, fn() -> int:
    x := mk(2)
    return eat(x))
t(3, fn() -> int:
    x := mk(3)
    w := W{r: x, k: 0}
    return w.r.n)
t(4, fn() -> int:
    x := mk(4)
    b := ^x
    return b.n)
t(5, fn() -> int:
    a := Array[R]{}
    x := mk(5)
    a.append(x)
    return a[0].n)
-- A field of a local moves out of it, and a struct with such a field moves as a whole.
t(6, fn() -> int:
    w := W{r: mk(6), k: 0}
    z := w.r
    return z.n)
t(7, fn() -> int:
    w := W{r: mk(7), k: 0}
    v := w
    return v.r.n)
t(8, fn() -> int:
    c := C.one(mk(8))
    d := c
    return d.!one.n)
-- A part of a temporary: a field of a literal, and a field of a moved local.
t(9, fn() -> int:
    return W{r: mk(9), k: 0}.r.n)
t(10, fn() -> int:
    w := W{r: mk(10), k: 0}
    return (move w).r.n)

-- `@copy` makes the type copyable again: each copy is its own value with its own `@deinit`.
type P:
    n int
fn (&P) @deinit():
    live -= 1
fn (&P) @copy() -> P:
    live += 1
    return P{n: self.n}
fn mkP(n int) -> P:
    live += 1
    return P{n: n}

t(11, fn() -> int:
    x := mkP(11)
    z := x
    return x.n + z.n - 11)
t(12, fn() -> int:
    xs := []P{mkP(12)}
    s := 0
    for xs |p|:
        s += p.n
    return s)
t(13, fn() -> int:
    m := Map[str, P]{'a': mkP(13)}
    return m['a'].n)

--cytest: pass
