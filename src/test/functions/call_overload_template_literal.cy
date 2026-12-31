use test

-- A set with template overloads tries a literal in its second meaning last too (a one-char string as a rune, an
-- integer literal expression as a float), at the arguments whose parameter type every candidate declares (N-312).
type S:
    name str

fn v(a %T, b int) -> int:
    return 5
fn v(a %T, b str) -> int:
    return 6
fn v2(a %T, b str) -> int:
    return 6
fn v2(a %T, b int) -> int:
    return 5
fn g(a %T, x float) -> str:
    return 'float'
fn g(a %T, x int) -> str:
    return 'int'
fn k(a int, b int) -> str:
    return 'int,int'
fn k(a %T, b str) -> str:
    return 'T,str'
fn o(a %T, b int) -> str:
    return 'int'
fn o(a %T, b ?str) -> str:
    return '?str'
fn (&S) m(a %T, b int) -> str:
    return 'int'
fn (&S) m(a %T, b str) -> str:
    return 'str'
fn ct(%N int, b int) -> str:
    return 'int'
fn ct(%N int, b str) -> str:
    return 'str'

s := S{name: 'x'}
test.eq(6, v(s, 'y'))
test.eq(6, v(1, 'y'))
test.eq(6, v2(s, 'y'))
test.eq('int', g(1, 7 / 2))
test.eq('T,str', k(1, 'y'))
test.eq('?str', o(s, 'y'))
test.eq('str', s.m(1, 'y'))
test.eq('str', ct(3, 'y'))

-- The same at compile time.
const A = v(S{name: 'x'}, 'y')
const B = g(1, 7 / 2)
const C = k(1, 'y')
const D = o(1, 'y')
test.eq(6, A)
test.eq('int', B)
test.eq('T,str', C)
test.eq('?str', D)

-- A compile-time candidate that takes another number of arguments does not turn the rounds off.
fn x(a %T, b int) -> str:
    return 'int'
fn x(a %T, b str) -> str:
    return 'str'
fn x(t type) -> str:
    return 'type'
test.eq('str', x(1, 'y'))

-- Where a template infers the parameter type from the literal, the declaration order decides as before.
fn f(a int) -> str:
    return 'int'
fn f(a %T) -> str:
    return 'T'
fn f2(a %T) -> str:
    return 'T'
fn f2(a int) -> str:
    return 'int'
fn h(a %T, b T) -> str:
    return 'T'
fn h(a %T, b str) -> str:
    return 'str'
test.eq(47, byte('/'))
test.eq('int', f('y'))
test.eq('T', f2('y'))
test.eq('T', h(1, 'y'))

-- An exact candidate wins, and a rune is still taken when no candidate takes a string.
fn e(a int, b str) -> str:
    return 'int,str'
fn e(a %T, b int) -> str:
    return 'T,int'
fn r(a %T, b int) -> int:
    return b
fn r(a %T, b bool) -> int:
    return 0
test.eq('int,str', e(1, 'y'))
test.eq(121, r(s, 'y'))

-- Templates that take `?str` and `!str` are not checked for an ambiguous call: the first declared one is taken.
fn w(a %T, b ?str) -> str:
    return '?str'
fn w(a %T, b !str) -> str:
    return '!str'
test.eq('?str', w(s, 'y'))

--cytest: pass
