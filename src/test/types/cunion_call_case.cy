use test

-- A case of a `cunion` that is not a place (a call result) is read like a field of a struct result: indexed, passed
-- by value, borrowed for a method, and read through a chain of fields.

type P cstruct:
    x int
    y int

type U cunion:
    case v [3]i16
    case w i64
    case h i16
    case p P

fn mku() -> U:
    return U.w(0x0003_0002_0001)

fn mkp(x int) -> U:
    return U.p(P{x: x, y: x * 2})

fn id(n i16) -> i16:
    return n

fn sum(p &P) -> int:
    return p.x + p.y

fn read() -> int:
    a := mku().v[1]
    return a

test.eq(2, read())
test.eq(2, mku().v[1])
test.eq(3, mku().v.len())
test.eq(1, id(mku().h))
test.eq(1, id(mku().v[0]))
test.eq(9, mkp(3).p.y + mkp(3).p.x)
test.eq(15, sum(&mkp(5).p))

--cytest: pass
