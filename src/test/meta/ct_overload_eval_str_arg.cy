-- An overloaded compile-time call with a string literal for an `EvalStr` parameter. The argument was freed twice:
-- by the parameter of the body and by the call (N-276).
use test

fn k(x EvalStr) -> int:
    return x.len()
fn k(x int) -> int:
    return 2

fn m(x EvalStr) -> EvalStr:
    return x + 'z'
fn m(x int) -> int:
    return 2

-- The first candidate takes the first argument and fails on the second.
fn j(x EvalStr, y int) -> int:
    return 1
fn j(x EvalStr, y EvalStr) -> int:
    return x.len() + y.len()

const A = k('ab')
const B = m('ab')
const C = j('ab', 'cde')
const D = k(3)

fn b(x EvalStr) -> EvalStr:
    return x
const E = j(b('ab'), b('cde'))

fn main():
    test.eq(2, A)
    test.eq('abz', B)
    test.eq(5, C)
    test.eq(2, D)
    test.eq(5, E)

--cytest: pass
