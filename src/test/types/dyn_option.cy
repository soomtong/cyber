use test

type Shape trait:
    fn area() -> float

type Sq:
    with Shape
    s float

fn (&Sq) area() -> float:
    return self.s * self.s

-- A `^T` of a type that implements the trait is a `?^Dyn[Shape]` too.
fn parse(text str) -> ?^Dyn[Shape]:
    n := float.parse(text) !else return none
    return ^Sq{s: n}

test.eq(parse('3').?.area(), 9.0)
-- `== none` reads the tag: `^Dyn[Shape]` has no `==`.
test.eq(parse('x') == none, true)
test.eq(parse('2') != none, true)

var opt ?^Dyn[Shape] = ^Sq{s: 2}
test.eq(opt.?.area(), 4.0)

--cytest: pass
