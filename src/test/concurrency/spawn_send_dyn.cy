-- A trait object `^Dyn[T]` is sent by the `@sendObject` of the type of its object (`project_dyn_send.md`). The object
-- arrives as a new object of the same type, and one object that a transfer sees twice, also as `^S` and as `^Dyn[T]`,
-- arrives as one.
use t 'test'

type Shape trait:
    fn area() -> int
    fn grow()

type Sq:
    with Shape
    s int

fn (&Sq) area() -> int:
    return self.s * self.s

fn (&Sq) grow():
    self.s += 1

type Named:
    with Shape
    name str
    parts Array[^Sq]

fn (&Named) area() -> int:
    var n int = 0
    for self.parts |p|:
        n += p.area()
    return n + self.name.len()

fn (&Named) grow():
    for self.parts |p|:
        p.grow()

-- A type with a `@send` of the program behind a trait object.
type Res:
    with Shape
    with NoCopy
    v int

fn (&Res) @send(dst Thread) -> Res:
    return Res{v: self.v + 100}

fn (&Res) @deinit():
    pass

fn (&Res) area() -> int:
    return self.v

fn (&Res) grow():
    pass

fn total(xs Array[^Dyn[Shape]]) -> int:
    var n int = 0
    for xs |x|:
        n += x.area()
    return n

fn grow_all(xs []^Dyn[Shape], sq ^Sq) -> int:
    for xs |x|:
        x.grow()
    return sq.s

fn back() -> ^Dyn[Shape]:
    return ^Sq{s: 7}

sq := ^Sq{s: 2}
named := ^Named{name: 'abc', parts: {sq, ^Sq{s: 1}}}
var xs Array[^Dyn[Shape]] = {}
xs += sq
xs += named
xs += ^Res{v: 1}
-- 4 + (4 + 1 + 3) + 101
t.eq(113, spawn total(move xs).await())

-- `sq` is reached three times in the arguments: as `^Dyn`, inside `named` and as `^Sq`. The thread grows its one copy
-- twice, and the original stays.
t.eq(4, spawn grow_all({as[^Dyn[Shape]] sq, as[^Dyn[Shape]] named}, sq).await())
t.eq(2, sq.s)

-- A result.
r := spawn back().await()
t.eq(49, r.area())

-- In an option and in a choice.
type Slot enum:
    case shape ^Dyn[Shape]
    case empty

fn opt_area(o ?^Dyn[Shape], slot Slot) -> int:
    var n int = 0
    if o |x|:
        n += x.area()
    switch slot:
        case .shape |x|:
            n += x.area()
        case .empty:
            pass
    return n

t.eq(9 + 16, spawn opt_area(as[^Dyn[Shape]] ^Sq{s: 3}, Slot.shape(as[^Dyn[Shape]] ^Sq{s: 4})).await())

--cytest: pass
