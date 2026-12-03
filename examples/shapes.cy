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
        return '%{self.name()}: area %{self.area().fmt({places=2})}, perimeter %{self.perimeter().fmt({places=2})}'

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

fn Triangle :: make(a float, b float, c float) -> ?Triangle:
    if a <= 0 or b <= 0 or c <= 0 or a + b <= c or a + c <= b or b + c <= a:
        return none
    return Triangle{a=a, b=b, c=c}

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

-- The numbers each kind of shape takes.
fn form(kind str) -> ?str:
    return switch kind:
        case 'circle' => 'circle <radius>'
        case 'rect' => 'rect <width> <height>'
        case 'square' => 'square <side>'
        case 'triangle' => 'triangle <a> <b> <c>'
        case 'polygon' => 'polygon <sides> <side>'
        else => none

-- A shape from words such as `rect 3 4`. A shape that is not one is told on stderr.
fn parse(text str) -> ?^Dyn[Shape]:
    words := text.split()
    if words.len() == 0:
        eprint('An empty shape.')
        return none
    kind := words[0]
    usage := form(kind) ?else:
        eprint('`%{kind}` is not a shape: circle, rect, square, triangle or polygon.')
        return none
    nums := []float{}
    for words[1..] |w|:
        n := float.parse(w) !else 0.0
        if n <= 0:
            eprint('`%{w}` in `%{text}` is not a number above 0.')
            return none
        nums += n
    if nums.len() != usage.split().len() - 1:
        eprint('Expected `%{usage}`, found `%{text}`.')
        return none
    switch kind:
        case 'circle': return ^Circle{r=nums[0]}
        case 'rect': return ^Rect{w=nums[0], h=nums[1]}
        case 'square': return ^Rect{w=nums[0], h=nums[0]}
        case 'triangle':
            t := Triangle.make(nums[0], nums[1], nums[2]) ?else:
                eprint('No triangle has the sides %{words[1..].join(', ')}: each side is shorter than the other two together.')
                return none
            return ^t
        else:
            if nums[0] < 3 or nums[0] != math.floor(nums[0]):
                eprint('A polygon has a whole number of sides, 3 or more, found `%{words[1]}`.')
                return none
            return ^Polygon{n=int(nums[0]), side=nums[1]}

const Sample = [_]str{'circle 1', 'square 2', 'rect 3 1.5', 'triangle 3 4 5', 'polygon 6 1', 'polygon 100 0.1'}

fn main():
    args := os.args()[1..]
    texts := if (args.len() > 0) args else Sample.to_slice()
    shapes := []^Dyn[Shape]{}
    for texts |t|:
        shapes += parse(t) ?else os.exit(1)
    shapes.sort_by_key(|s| s.area())
    total_area, total_perimeter := 0.0, 0.0
    for shapes |s|:
        print(s.describe())
        total_area += s.area()
        total_perimeter += s.perimeter()
    print('%{shapes.len()} shapes: area %{total_area.fmt({places=2})}, perimeter %{total_perimeter.fmt({places=2})}')
