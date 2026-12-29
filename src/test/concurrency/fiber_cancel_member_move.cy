-- A member that a call argument moves out of a local (`move w.a`) is alive until the call takes it. A fiber cancelled
-- in a later argument, or in a later argument of an outer call, destructs it once (N-252). Before, it was in neither the
-- local nor a hidden local, and it leaked. A moved local (`move q`) was already held.
use test
global live int = 0
type R:
    n int
fn (&R) @deinit():
    live -= 1
fn (&R) @copy() -> R:
    live += 1
    return R{n: self.n}
fn mkR(n int) -> R:
    live += 1
    return R{n: n}
type W:
    a R
    b R
    c R
fn sidx(i int) -> int:
    suspend
    return i
fn swrap(r R) -> R:
    suspend
    return move r
fn outer(r R, i int) -> int:
    return r.n + i
fn take(rs &&[]R, r R) -> int:
    rs.append(move r)
    return 0
fn tk3(rs &&[]R, a R, b R) -> int:
    rs.append(move a)
    rs.append(move b)
    return 0
fn tki(rs &&[]R, a R, i int) -> int:
    rs.append(move a)
    return i
fn mkw() -> W:
    return W{a: mkR(1), b: mkR(2), c: mkR(3)}
fn c0():
    w := mkw()
    _ = outer(move w.a, sidx(1))
fn c1():
    w := mkw()
    b := []R{}
    _ = tki(&&b, move w.a, sidx(2))
fn c2():
    w := mkw()
    b := []R{}
    _ = tk3(&&b, move w.c, swrap(mkR(4)))
fn c3():
    w := mkw()
    q := mkR(9)
    _ = outer(move q, sidx(1))
fn c4():
    w := mkw()
    bb := [][]R{{}}
    _ = outer(move w.a, take(&&bb[sidx(0)], mkR(5)))
fn c5():
    w := mkw()
    bb := [][]R{{}}
    _ = tk3(&&bb[sidx(0)], move w.c, swrap(mkR(6)))
fn c6():
    w := mkw()
    v := W{a: move w.a, b: swrap(mkR(5)), c: mkR(6)}
fn c7():
    w := mkw()
    xs := []R{move w.a, swrap(mkR(5)), move w.b}
fn c8():
    w := mkw()
    _ = outer(move w.a, outer(move w.b, sidx(1)))
fn c9():
    w := mkw()
    bb := [][]R{{}}
    bb[0].append(move w.a)
    _ = tki(&&bb[0], move w.b, sidx(3))
    _ = outer(move w.c, 1)
fn work(n int):
    switch n:
        case 0: c0()
        case 1: c1()
        case 2: c2()
        case 3: c3()
        case 4: c4()
        case 5: c5()
        case 6: c6()
        case 7: c7()
        case 8: c8()
        else: c9()
-- The error return of a later argument destructs the member too.
fn bad(n int) -> !int:
    if n > 0: return error.Bad
    return n
fn err_arg(n int) -> !int:
    w := mkw()
    x := outer(move w.a, bad(n)!)
    return x
_ = err_arg(1) !else 0
test.eq(0, live)
test.eq(1, err_arg(0)!)
test.eq(0, live)

for 0..10 |n|:
    done := false
    steps := 0
    while !done:
        f := fiber work(n)
        for 0..steps + 1:
            if f.status() != .done: _ = f.resume()
        if f.status() == .done:
            done = true
        else:
            test.eq(true, f.cancel())
        test.eq(0, live)
        steps += 1

--cytest: pass
