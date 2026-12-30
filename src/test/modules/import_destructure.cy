use {
    pick, id, Limit, Name, count, bump,
    Point, Pos, Box, Color, Shape, Square,
} from 'test_mods/destructure.cy'
use { cos, pi } from 'math'
use test

-- Every overload comes with the name.
test.eq('int', pick(1))
test.eq('float', pick(1.0))
test.eq(7, id(7))

-- Constants, also in a compile-time context.
const Double = Limit * 2
test.eq(6, Double)
test.eq('mod', Name)
test.eq(-1.0, cos(pi))

-- A global is the global of the module.
test.eq(1, count)
bump()
test.eq(2, count)
count = 5
bump()
test.eq(6, count)

-- Types, a type alias, a template, an enum and a trait.
p := Point{x: 1}
q := Pos{x: 2}
test.eq(3, p.x + q.x)
b := Box[int]{v: 4}
test.eq(4, b.v)
test.eq(Color.green, Color.green)

sq := Square{side: 1}
test.eq(4, sq.sides())

-- An imported trait is implemented here.
type Triangle:
    with Shape
    base int

fn (&Triangle) sides() -> int:
    return 3

t := Triangle{base: 1}
test.eq(3, t.sides())

--cytest: pass
