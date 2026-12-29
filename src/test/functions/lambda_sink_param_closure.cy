use test

-- A capturing lambda with a `sink` parameter held in a `Func`, called again and again, frees or keeps each argument
-- once (N-265).
type R:
    n int
global live int = 0
fn (&R) @deinit():
    live -= 1
fn mk(n int) -> R:
    live += 1
    return R{n: n}
fn callf(f Func[fn(sink ^R) -> int], n int) -> int:
    t := 0
    for 0..n |i|:
        t += f(^mk(i))
    return t
fn run():
    base := 10
    var f Func[fn(sink ^R) -> int] = fn(sink p ^R) => p.n + base
    test.eq(11, f(^mk(1)))
    test.eq(12, f(^mk(2)))
    q := ^mk(3)
    test.eq(13, f(q))
    test.eq(0, live)
    test.eq(33, callf(f, 3))
    test.eq(0, live)
    test.eq(3, callf(|p| p.n, 3))
    test.eq(33, callf(|p| p.n + base, 3))
    test.eq(0, live)
    -- capturing, keeps
    keep := ^Array[^R]{}
    var g Func[fn(sink ^R) -> int] = fn(sink p ^R) -> int:
        keep.* << p
        return keep.len()
    test.eq(1, g(^mk(1)))
    test.eq(2, g(^mk(1)))
    test.eq(2, live)
    -- capturing str
    acc := ^Array[str]{}
    var s Func[fn(sink str) -> int] = fn(sink x str) -> int:
        acc.* << x
        return acc.len()
    test.eq(1, s('a'.concat('b')))
    y := 'c'.concat('d')
    test.eq(2, s(y))
    test.eq('cd', acc[1])
    -- unused sink in closure
    var u Func[fn(sink ^R) -> int] = fn(sink p ^R) => base
    test.eq(10, u(^mk(1)))
    test.eq(2, live)
    -- sink R in Func via infer
    var v Func[fn(sink R) -> int] = |r| r.n + base
    test.eq(15, v(mk(5)))
    test.eq(2, live)
run()
test.eq(0, live)
--cytest: pass
