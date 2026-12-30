use unit './unit.cy'

type Shape trait:
    fn area() -> int

type Square:
    with Shape
    side int

fn (&Square) area() -> int:
    return self.side * self.side

type Rect:
    with Shape
    w int
    h int

fn (&Rect) area() -> int:
    return self.w * self.h

fn widest(r &Rect) -> int:
    sq := Square{side: unit.double(r.w + 1)}
    return sq.area()

var shape ^Dyn[Shape] = ^Square{side: 2}
print(shape.area())
print(widest(&Rect{w: 2, h: 3}))
