use test

-- N-86. A `&Dyn[T]` of a stack value: the receiver is a borrow in the second register of the trait object.
-- The frame pointer layouts did not mark it, so after the stack moved it still pointed into the freed stack.

type Shape trait:
    fn area() -> int
    fn grow(n int)

type Square:
    with Shape
    side int

fn (&Square) area() -> int:
    return self.side * self.side

fn (&Square) grow(n int):
    self.side += n

fn rec(n int) -> int:
    if n == 0: return 0
    k := 0
    while k < 1:
        k += 1
    return rec(n - 1) + k

fn hold() -> int:
    sq := Square{side: 3}
    var s &Dyn[Shape] = &sq
    _ = rec(20000)
    s.grow(1)
    return sq.side * 100 + s.area()

test.eq(416, hold())

-- A parameter, and a trait call whose argument moves the stack.
fn passed(s &Dyn[Shape]) -> int:
    _ = rec(20000)
    s.grow(rec(20000) - 19999)
    return s.area()

fn caller() -> int:
    sq := Square{side: 4}
    return passed(&sq) * 100 + sq.side

test.eq(2505, caller())

sq := Square{side: 2}
var s &Dyn[Shape] = &sq
_ = rec(20000)
s.grow(5)
test.eq(7, sq.side)

--cytest: pass
