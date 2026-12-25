use test

-- A call that does not return where a value goes: a field write, a field of a literal, `^` and a literal under it,
-- a range bound, an `if` or `while` condition, a `never` parameter and string interpolation. The code after the call
-- is never reached, so nothing is written or made (`mir_lower.isNeverCall`). Each function runs once without the
-- call, then one panics.

type P:
    x int
    y int

type Q:
    p P
    z int

global log str = ''

type Named:
    name str
    n int

fn note(s str) -> int:
    log += s
    return 1

fn set_field(p &P, c bool) -> int:
    if c:
        p.x = panic('set_field')
    return p.x

fn set_deref(p Ptr[int], c bool) -> int:
    if c:
        p.* = panic('set_deref')
    return p.*

fn literal(c bool) -> int:
    if c:
        q := Q{p: P{x: note('a'), y: panic('literal')}, z: note('b')}
        return q.z
    return 0

fn lift(c bool) -> int:
    if c:
        r := ^panic('lift')
    return 0

fn lift_literal(c bool) -> int:
    if c:
        r := ^Q{p: P{x: 1, y: 2}, z: panic('lift_literal')}
        return r.z
    return 0

fn lift_managed(c bool) -> ^Named:
    if c:
        return ^Named{name: 'a%{note('c')}', n: panic('lift_managed')}
    return ^Named{name: 'b', n: 2}

fn range_bound(c bool) -> int:
    s := 0
    if c:
        for 0..panic('range_bound') |i|:
            s += i
    return s

fn if_cond(c bool) -> int:
    if c:
        if panic('if_cond'):
            return 1
    return 0

fn while_cond(c bool) -> int:
    s := 0
    if c:
        while panic('while_cond'):
            s += 1
    return s

fn take(x never) -> int:
    return 1

fn never_param(c bool) -> int:
    if c:
        return take(panic('never_param'))
    return 0

fn interpolate(c bool) -> str:
    if c:
        return 'a%{panic('interpolate')}'
    return 'b'

var p P = P{x: 1, y: 2}
var n int = 3
test.eq(set_field(&p, false), 1)
test.eq(set_deref(&n, false), 3)
test.eq(literal(false), 0)
test.eq(lift(false), 0)
test.eq(lift_literal(false), 0)
test.eq(lift_managed(false).n, 2)
test.eq(range_bound(false), 0)
test.eq(if_cond(false), 0)
test.eq(while_cond(false), 0)
test.eq(never_param(false), 0)
test.eq(interpolate(false), 'b')
_ = literal(true)

--cytest: panic
--panic: literal
--
--[trace]
--@MainPath():38:38 literal:
--        q := Q{p: P{x: note('a'), y: panic('literal')}, z: note('b')}
--                                     ^
--@MainPath():104:5 main:
--_ = literal(true)
--    ^
