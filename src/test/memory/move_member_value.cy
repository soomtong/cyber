-- A member that a move takes out of a local (`move w.a`) is a value, not a place in the local: a use that reads a part
-- of it (`(move w.a).n`, `(move w.o).?`, `&(move w.a)`) destructs it once after the read (N-253). Before, it was
-- inactive in the local and nothing destructed it.
use test

global live int = 0
type R:
    n int
fn (&R) @deinit():
    live -= 1
fn (&R) @copy() -> R:
    live += 1
    return R{n: self.n}
fn (&R) get() -> int:
    return self.n
fn (R) eat() -> int:
    return self.n
fn mkR(n int) -> R:
    live += 1
    return R{n: n}
type W:
    a R
    b R
    xs []R
    o ?R
    s str
fn mkw() -> W:
    return W{a: mkR(1), b: mkR(2), xs: {mkR(3), mkR(4)}, o: mkR(5), s: 'h%{1}'}
fn byref(r &R) -> int:
    return r.n
fn t(exp int, f Func[fn() -> int]):
    test.eq(exp, f())
    test.eq(0, live)
t(1, fn() -> int:
    w := mkw()
    return (move w.a).n)
t(1, fn() -> int:
    w := mkw()
    return (move w.a).get())
t(1, fn() -> int:
    w := mkw()
    return (move w.a).eat())
t(4, fn() -> int:
    w := mkw()
    return (move w.xs)[1].n)
t(2, fn() -> int:
    w := mkw()
    return (move w.xs).len())
t(5, fn() -> int:
    w := mkw()
    return (move w.o).?.n)
t(1, fn() -> int:
    w := mkw()
    x := move w.a
    return x.n)
t(2, fn() -> int:
    w := mkw()
    r := (fn(w2 W) -> R: return move w2.b)(move w)
    return r.n)
t(1, fn() -> int:
    w := mkw()
    return byref(&(move w.a)))
t(2, fn() -> int:
    w := mkw()
    return (move w.s).len())
t(1, fn() -> int:
    w := mkw()
    s := '%{(move w.a).n}'
    return s.len())
t(2, fn() -> int:
    w := mkw()
    xs := []R{move w.a, move w.b}
    return xs.len())
t(1, fn() -> int:
    w := mkw()
    ok := (move w.a).n == 1
    return if (ok) 1 else 0)

--cytest: pass
