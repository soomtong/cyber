-- A compile-time struct with an `error` or `symbol` field. Making one panicked: 'Unsupported: error .raw' (N-281).
use test

type S:
    e error
    s symbol
    x int

fn f() -> int:
    s := S{e: error.Oops, s: symbol.foo, x: 1}
    q := [2]S{{e: error.A, s: symbol.a, x: 2}, {e: error.B, s: symbol.b, x: 3}}
    if q[1].e != error.B: return 0
    if q[0].s != symbol.a: return 0
    return s.x + q[1].x

const A = f()

fn main():
    test.eq(4, A)

--cytest: pass
