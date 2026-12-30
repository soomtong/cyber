use * 'a.cy'

fn pick(a int) -> str:
    return 'int'

fn pick(a float) -> str:
    return 'float'

fn id(x %T) -> T:
    return x

const Limit = 3
const Name = 'mod'

global count int = 1

fn bump():
    count += 1

type Point:
    x int

type Pos = Point

type Box[T Any]:
    v T

type Color enum:
    case red
    case green

type Shape trait:
    fn sides() -> int

type Square:
    with Shape
    side int

fn (&Square) sides() -> int:
    return 4
