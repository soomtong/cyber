use test

-- A `sink` parameter of a lambda owns its argument also for a type that the caller lends otherwise (`str`, `^T`,
-- `Func`): the lambda frees it, and nothing leaks or is freed twice (N-265).
type R:
    n int
global live int = 0
fn (&R) @deinit():
    live -= 1
fn mk(n int) -> R:
    live += 1
    return R{n: n}
fn run():
    -- str
    f := fn(sink s str) -> int:
        return s.len()
    a := 'abc'.concat('def')
    test.eq(6, f(a))
    test.eq(3, f('xyz'.concat('')))
    b := 'kk'.concat('k')
    test.eq(3, f(move b))
    keep := ^[]str{}
    ks := fn(sink s str) -> void:
        keep.* << s
    ks('one'.concat('1'))
    test.eq('one1', keep[0])
    -- ^T
    var g fn(sink ^int) -> int = fn(sink p ^int) => p.*
    test.eq(1, g(^1))
    q := ^5
    test.eq(5, g(q))
    -- ^R
    h := fn(sink p ^R) -> int:
        return p.n
    test.eq(2, h(^mk(2)))
    pr := ^mk(3)
    test.eq(3, h(pr))
    -- []str
    l := fn(sink xs []str) -> int:
        return xs.len()
    xs := []str{'a'.concat('b'), 'c'.concat('d')}
    test.eq(2, l(xs))
    -- ?str, !str
    o := fn(sink x ?str) => x ?else ''
    test.eq('zz', o('z'.concat('z')))
    test.eq('', o(none))
    e := fn(sink x !str) => x !else ''
    test.eq('ee', e('e'.concat('e')))
    -- Func captured
    fn_holder := fn(sink k Func[fn(int) -> int]) -> int:
        return k(1)
    base := 10
    test.eq(11, fn_holder(|n| n + base))
    -- no ret type, generic call
    m := fn(sink s str) => s.len() * 2
    test.eq(4, m('ab'.concat('')))
    -- early return
    er := fn(sink r R, early bool) -> int:
        if early:
            return 0
        return r.n
    test.eq(0, er(mk(4), true))
    test.eq(4, er(mk(4), false))
run()
test.eq(0, live)
--cytest: pass
