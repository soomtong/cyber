use test

-- Trait objects made and called in functions (with `-Dno-inline` the code generated through the MIR,
-- `src/mir_bc.zig`): `&Dyn[T]` of a local, `^Dyn[T]` of a reference, trait objects as locals, parameters,
-- results and fields, and calls of their methods with results of every size.

type Shape trait:
    fn area() -> int
    fn grow(n int)
    fn corner() -> Point
    fn name() -> str
    fn half() -> !int

    -- A default method calls the methods of the trait on `self`.
    fn describe() -> str:
        return '%{self.name()}:%{self.area()}'

type Point:
    x int
    y int

type Square:
    with Shape
    side int

fn (&Square) area() -> int:
    return self.side * self.side

fn (&Square) grow(n int):
    self.side += n

fn (&Square) corner() -> Point:
    return Point{x: self.side, y: -self.side}

fn (&Square) name() -> str:
    return 'square'

fn (&Square) half() -> !int:
    if self.side % 2 != 0:
        return error.Odd
    return self.side / 2

type Rect:
    with Shape
    w int
    h int

fn (&Rect) area() -> int:
    return self.w * self.h

fn (&Rect) grow(n int):
    self.w += n
    self.h += n

fn (&Rect) corner() -> Point:
    return Point{x: self.w, y: self.h}

fn (&Rect) name() -> str:
    return 'rect'

fn (&Rect) half() -> !int:
    return self.w * self.h / 2

-- A borrow of a local as a trait object.
fn borrowed() -> int:
    sq := Square{side: 3}
    var s &Dyn[Shape] = &sq
    s.grow(1)
    return s.area() * 100 + sq.side

-- A trait object passed on, and the results of its methods.
fn measure(s &Dyn[Shape]) -> str:
    p := s.corner()
    h := s.half() !else -1
    return '%{s.describe()} %{p.x},%{p.y} %{h}'

fn measured() -> str:
    sq := Square{side: 4}
    r := Rect{w: 2, h: 3}
    return measure(&sq) + ' ' + measure(&r)

-- `^Dyn[T]` of a reference: the trait object holds a count of it.
fn counted() -> int:
    r := ^Rect{w: 1, h: 2}
    var s ^Dyn[Shape] = r
    s.grow(2)
    return s.area() * 10 + r.w

-- A trait object returned, kept in a field and in a list.
fn pick(big bool) -> ^Dyn[Shape]:
    if big:
        return ^Rect{w: 5, h: 6}
    return ^Square{side: 2}

type Holder:
    shape ^Dyn[Shape]
    n     int

fn held() -> int:
    h := Holder{shape: pick(true), n: 1}
    h.shape.grow(h.n)
    total := h.shape.area()
    h.shape = pick(false)
    return total * 100 + h.shape.area()

fn listed() -> str:
    shapes := []^Dyn[Shape]{pick(true), pick(false), ^Rect{w: 1, h: 1}}
    out := ''
    for shapes |s|:
        out += s.describe() + ';'
    return out

-- The result of a method that is an error.
fn halves() -> str:
    odd := ^Square{side: 3}
    var s ^Dyn[Shape] = odd
    v := s.half() !else |err|:
        return 'error %{err}'
    return 'value %{v}'

-- The trait object is evaluated before the arguments.
fn ordered() -> int:
    sq := ^Square{side: 1}
    var s ^Dyn[Shape] = sq
    s.grow(bump(sq))
    return sq.side

fn bump(sq ^Square) -> int:
    sq.side += 10
    return 1

test.eq(1604, borrowed())
test.eq('square:16 4,-4 2 rect:6 2,3 3', measured())
test.eq(123, counted())
test.eq(4204, held())
test.eq('rect:30;square:4;rect:1;', listed())
test.eq('error error.Odd', halves())
test.eq(12, ordered())

--cytest: pass
