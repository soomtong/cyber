use test

-- The return slot of a call holds a borrow that the callee wrote before a destructor in its frame moved the stack.
-- The MIR call site did not mark the slot (`mir_bc.markSiteSlot`), so the borrow kept pointing into the freed stack.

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

type Noisy:
    n int

fn (&Noisy) @deinit():
    _ = rec(20000)

fn asdyn(scope s &Square) -> scope &Dyn[Shape]:
    n := ^Noisy{n: 1}
    return s

fn asint(scope s &Square) -> scope &int:
    n := ^Noisy{n: 1}
    return &s.side

fn f_rs() -> int:
    sq := Square{side: 3}
    s := asdyn(&sq)
    s.grow(1)
    return sq.side * 100 + s.area()

fn f_ri() -> int:
    sq := Square{side: 3}
    p := asint(&sq)
    sq.side = 4
    return p.*

test.eq(416, f_rs())
test.eq(4, f_ri())

--cytest: pass
