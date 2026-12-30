-- A typed const declared before its type: the type is resolved before the const is checked. A Debug build panicked
-- with 'Expected resolved type Box.' (N-280).
use test

const A Box = Box{a: N}
const N int = 1
const L [2]Box = {{a: 1}, {a: 2}}
const O ?Box = none
const C Ch = Ch.a(Box{a: 3})

type Box:
    a int

type Ch enum:
    case a Box
    case b

fn main():
    test.eq(1, A.a)
    test.eq(2, L[1].a)
    test.eq(true, O == none)

--cytest: pass
