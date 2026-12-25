-- Computes the area and perimeter of shapes, each a type that implements the trait `Shape`. A list of them is a
-- `[]^Dyn[Shape]`, so a call to `area()` reaches the method of each shape's own type. The shapes come from the command
-- line, one per argument, or a built-in set without them:
--   cyber examples/shapes.cy
--   cyber examples/shapes.cy 'circle 1.5' 'rect 3 4' 'square 2' 'triangle 3 4 5' 'polygon 6 1'
-- They are listed by area, with the totals.
use math
use os

type Shape trait:
    fn area() -> float
    fn perimeter() -> float
    fn name() -> str

    -- A default method: every shape gets it, written with the methods of the trait.
    fn describe() -> str:
        return '%{self.name()}: area %{self.area().fmt({places: 2})}, perimeter %{self.perimeter().fmt({places: 2})}'

type Circle:
    with Shape
    r float

fn (&Circle) area() -> float:
    return math.pi * self.r * self.r

fn (&Circle) perimeter() -> float:
    return 2 * math.pi * self.r

fn (&Circle) name() -> str:
    return 'circle r=%{self.r}'

type Rect:
    with Shape
    w float
    h float

fn (&Rect) area() -> float:
    return self.w * self.h

fn (&Rect) perimeter() -> float:
    return 2 * (self.w + self.h)

fn (&Rect) name() -> str:
    return if (self.w == self.h) 'square %{self.w}' else 'rect %{self.w}x%{self.h}'

-- A triangle by its three sides. Its area is Heron's formula.
type Triangle:
    with Shape
    a float
    b float
    c float

fn Triangle::make(a float, b float, c float) -> ?Triangle:
    if a <= 0 or b <= 0 or c <= 0 or a + b <= c or a + c <= b or b + c <= a:
        return none
    return Triangle{a: a, b: b, c: c}

fn (&Triangle) area() -> float:
    s := self.perimeter() / 2
    return math.sqrt(s * (s - self.a) * (s - self.b) * (s - self.c))

fn (&Triangle) perimeter() -> float:
    return self.a + self.b + self.c

fn (&Triangle) name() -> str:
    return 'triangle %{self.a}, %{self.b}, %{self.c}'

-- A regular polygon of `n` sides of length `side`.
type Polygon:
    with Shape
    n    int
    side float

fn (&Polygon) area() -> float:
    return float(self.n) * self.side * self.side / (4 * math.tan(math.pi / float(self.n)))

fn (&Polygon) perimeter() -> float:
    return float(self.n) * self.side

fn (&Polygon) name() -> str:
    return '%{self.n}-gon side %{self.side}'

type Kind enum:
    case circle
    case rect
    case square
    case triangle
    case polygon

-- The numbers that a shape of the kind takes.
fn (Kind) usage() -> str:
    return switch self:
        case .circle => 'circle <radius>'
        case .rect => 'rect <width> <height>'
        case .square => 'square <side>'
        case .triangle => 'triangle <a> <b> <c>'
        case .polygon => 'polygon <sides> <side>'

fn (Kind) arity() -> int:
    return switch self:
        case .circle, .square => 1
        case .rect, .polygon => 2
        case .triangle => 3

-- The shape that `text` names, such as `rect 3 4`. When it is not a shape, it says why on stderr and returns `none`.
fn parse(text str) -> ?^Dyn[Shape]:
    words := text.split()
    kind := (if (words.len() > 0) Kind.from_name(words[0]) else none) ?else:
        eprint('`%{text}` is not a shape. The shapes are:')
        for Kind.cases() |k|:
            eprint('  %{k.usage()}')
        return none
    if words.len() != kind.arity() + 1:
        eprint('Expected `%{kind.usage()}`, found `%{text}`.')
        return none
    n := [3]float(0)
    for words[1..] |i, w|:
        n[i] = float.parse(w) !else 0
        if n[i] <= 0 or !math.is_finite(n[i]):
            eprint('`%{w}` in `%{text}` is not a number above 0.')
            return none
    switch kind:
        case .circle: return ^Circle{r: n[0]}
        case .rect: return ^Rect{w: n[0], h: n[1]}
        case .square: return ^Rect{w: n[0], h: n[0]}
        case .triangle:
            t := Triangle.make(n[0], n[1], n[2]) ?else:
                eprint('`%{text}` is not a triangle: each side is shorter than the other two together.')
                return none
            return ^t
        case .polygon:
            sides := int.parse(words[1]) !else 0
            if sides < 3:
                eprint('A polygon has a whole number of sides, 3 or more, found `%{words[1]}`.')
                return none
            return ^Polygon{n: sides, side: n[1]}

const Sample = [_]str{'circle 1', 'square 2', 'rect 3 1.5', 'triangle 3 4 5', 'polygon 6 1', 'polygon 100 0.1'}

fn main():
    args := os.args()[1..]
    texts := if (args.len() > 0) args else Sample.to_slice()
    shapes := []^Dyn[Shape]{}
    for texts |t|:
        shapes += parse(t) ?else os.exit(1)
    shapes.sort_by_key(|s| s.area())
    area, perimeter := 0.0, 0.0
    for shapes |s|:
        print(s.describe())
        area += s.area()
        perimeter += s.perimeter()
    print('%{shapes.len()} shapes: area %{area.fmt({places: 2})}, perimeter %{perimeter.fmt({places: 2})}')
