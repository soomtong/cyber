use test

-- `.case(payload)` and `.func(args)` find the name in the target type, as `.case` does.
type Shape enum:
    case circle float
    case empty

fn make(r float) -> Shape:
    if r == 0.0:
        return .empty
    return .circle(r)

fn maybe(r float) -> ?Shape:
    return .circle(r)

test.eq(Shape.circle(2.0), make(2.0))
test.eq(Shape.empty, make(0.0))
test.eq(Shape.circle(1.0), maybe(1.0).?)
var s Shape = .circle(3.0)
test.eq(Shape.circle(3.0), s)
s = .circle(4.0)
test.eq(Shape.circle(4.0), s)
shapes := []Shape{.circle(1.0), .empty}
test.eq(Shape.circle(1.0), shapes[0])

-- An overload whose parameter type has no such case is skipped.
fn k(x int) -> str:
    return 'int'
fn k(s Shape) -> str:
    return 'shape'

test.eq('shape', k(.circle(2.0)))
test.eq('int', k(3))

--cytest: pass
