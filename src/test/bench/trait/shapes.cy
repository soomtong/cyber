use os

-- Sums the areas of 1,000 shapes of three types 300 times. Each call goes through the vtable of the trait.
type Shape trait:
    fn area() -> float

type Square:
    with Shape
    side float

fn (&Square) area() -> float:
    return self.side * self.side

type Rect:
    with Shape
    w    float
    h    float

fn (&Rect) area() -> float:
    return self.w * self.h

type Circle:
    with Shape
    r    float

fn (&Circle) area() -> float:
    return 3.0 * self.r * self.r

fn make_shapes() -> []^Dyn[Shape]:
    shapes := []^Dyn[Shape]{}
    for 0..1000 |i|:
        n := float(i % 10)
        switch i % 3:
            case 0: shapes += ^Square{side: n}
            case 1: shapes += ^Rect{w: n, h: 2}
            else: shapes += ^Circle{r: n}
    return shapes

fn run(shapes &[]^Dyn[Shape]) -> str:
    sum := 0.0
    for 0..300:
        for shapes |shape|:
            sum += shape.area()
    return sum.fmt({places: 1})

shapes := make_shapes()

var first float = 0
var best float = 0
result := ''
for 0..10 |round|:
    start := os.now()!
    result = run(&shapes)
    ms := float(os.now()! - start) / 1000000
    if round == 0:
        first = ms
        best = ms
    if ms < best:
        best = ms

print('time: %{first}')
print('best: %{best}')
print(result)
