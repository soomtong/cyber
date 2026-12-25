use test

type Pt:
    x int
    y int

type Shape enum:
    case none
    case mid int
    case big str
    case pt Pt
    case opt ?str

type Outer:
    tag int
    s   Shape

type Nest enum:
    case one Shape
    case two int

-- A choice value can be a constant: a case with a payload, nested in a struct, a choice or an array.
const A = Shape.mid(7)
const B = Shape.big('hello')
const C = Shape.pt(Pt{x: 1, y: 2})
const D = Shape.none
const E = Outer{tag: 1, s: Shape.big('in')}
const F = Nest.one(Shape.mid(3))
const G = [2]Shape{Shape.mid(1), Shape.big('z')}
const I = Shape.opt(none)

fn mk(n int) -> Shape:
    if n > 2:
        return Shape.big('many')
    return Shape.mid(n)

-- A compile-time call that returns a choice.
const J = mk(5)
const K = mk(1)

test.eq(true, A == Shape.mid(7))
test.eq(true, B == Shape.big('hello'))
test.eq(true, C == Shape.pt(Pt{x: 1, y: 2}))
test.eq(true, D == Shape.none)
test.eq(1, E.tag)
test.eq(true, E.s == Shape.big('in'))
test.eq(true, F == Nest.one(Shape.mid(3)))
test.eq(true, G[0] == Shape.mid(1))
test.eq(true, G[1] == Shape.big('z'))
test.eq(true, I == Shape.opt(none))
test.eq(true, J == Shape.big('many'))
test.eq(true, K == Shape.mid(1))

switch B:
    case .big |s|: test.eq(5, s.len())
    else: test.fail()

-- A use is a new value.
m := A
m = Shape.none
test.eq(true, m == Shape.none)
test.eq(true, A == Shape.mid(7))

-- A typed constant of a choice or an option without heap values.
type Small enum:
    case none
    case mid int

type Res[T Any] enum:
    case ok T
    case err str

const S Small = Small.mid(1)
const N ?int = 3
const R = Res[int].ok(3)
const Str str = 'q'
const O = Shape.opt(Str)
test.eq(true, S == Small.mid(1))
test.eq(3, N.?)
test.eq(true, R == Res[int].ok(3))
test.eq(true, O == Shape.opt('q'))

--cytest: pass
