-- Pre-existing (sema, both paths): `&&s.a` of a captured `^T` fails with 'Expected parent local.'.
-- The same expression compiles outside a lambda (see `direct`).
type Point:
    x int
    y int
type Pair:
    a Point
    b Point

fn swp(p &&Point) -> int:
    t := p.x
    p.x = p.y
    p.y = t
    return p.x

fn direct() -> int:
    s := ^Pair{a: Point{x: 1, y: 2}, b: Point{x: 3, y: 4}}
    return swp(&&s.a)

fn addr() -> int:
    s := ^Pair{a: Point{x: 1, y: 2}, b: Point{x: 3, y: 4}}
    f := fn() -> int:
        return swp(&&s.a)
    return f()
print(direct())
print(addr())
