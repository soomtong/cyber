use test

-- Values of `never` that are not calls: a `never` parameter, field or case payload, `p.*` of a `Ptr[never]`, a
-- local given a call that does not return, a generic instance with `T = never`. Such a value can not exist, so the
-- code that reads it is never reached. These functions compile; the ones that would read one are not called. The
-- pointer of a read still runs: `c.!a` of another case panics.

type P:
    x int
    y int

type N:
    x never
    y int

type Ch enum:
    case a never
    case b int

type U cunion:
    case i int
    case n never

fn read_param(x never) -> int:
    return x

fn store_param(x never) -> int:
    p := P{x: 1, y: 2}
    p.x = x
    return p.x

fn in_literal(x never) -> int:
    v := [2]int{1, x}
    w := [..3]int{1, x}
    q := P{x: 1, y: x}
    return v[0] + w[0] + q.x

fn in_string(x never) -> str:
    return '%{x}'

fn in_union(x never) -> int:
    u := U.n(x)
    return u.i

fn field_cond(n N) -> int:
    if n.x:
        return 1
    return n.y

fn copy_field(n N) -> N:
    return N{x: n.x, y: 2}

fn deref_cond(p Ptr[never]) -> int:
    if p.*:
        return 1
    return 2

fn case_cond(c Ch) -> int:
    if c.!a:
        return 1
    return 2

fn local_never(on bool) -> int:
    if on:
        x := panic('local')
    return 1

fn keep(x %T) -> T:
    return x

fn generic_never(on bool) -> int:
    if on:
        _ = keep(panic('keep'))
    return 2

test.eq(local_never(false), 1)
test.eq(generic_never(false), 2)
_ = case_cond(Ch.b(5))

--cytest: panic
--panic: Expected a value with the choice tag `0`, found `1`.
--
--[trace]
--@MainPath():59:8 case_cond:
--    if c.!a:
--       ^
--@MainPath():78:5 main:
--_ = case_cond(Ch.b(5))
--    ^
