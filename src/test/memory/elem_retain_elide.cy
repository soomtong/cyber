use test

-- `mir_elem.zig` removes the `retain` of an element that `for xs |x|` copies out of a list and the `drop`s of the copy,
-- while the loop marks the list's buffer. These are the cases where the copy keeps the element past the mark or gives
-- its reference away, and the cases where nothing changes.

type Shape trait:
    fn area() -> int

type Sq:
    with Shape
    side int

fn (&Sq) area() -> int:
    return self.side * self.side

type Box:
    n int

fn (&Box) get() -> int:
    return self.n

fn make_fns() -> []Func[fn(int) -> int]:
    fns := []Func[fn(int) -> int]{}
    for 1..4 |k|:
        fns += fn(x int) -> int => x + k * 10
    return fns

fn make_boxes() -> []^Box:
    boxes := []^Box{}
    for 1..4 |k|:
        boxes += ^Box{n: k}
    return boxes

fn take(f Func[fn(int) -> int]) -> int:
    return f(1)

-- The capture is only called: the pair goes.
fn call_all(fns &[]Func[fn(int) -> int]) -> int:
    x := 0
    for fns |f|:
        x = f(x)
    return x

-- The copy is kept after a `break`, and read after the loop.
fn keep_found(fns &[]Func[fn(int) -> int]) -> int:
    var found ?Func[fn(int) -> int] = none
    i := 0
    for fns |f|:
        if i == 1:
            found = f
            break
        i += 1
    if found |g|:
        return g(0)
    return -1

-- The copy is the result.
fn first_over(boxes &[]^Box, n int) -> ?^Box:
    for boxes |b|:
        if b.get() > n:
            return b
    return none

-- The copy goes to a call by value.
fn pass_on(fns &[]Func[fn(int) -> int]) -> int:
    sum := 0
    for fns |f|:
        sum += take(f)
    return sum

-- A closure captures the copy.
fn wrap_all(fns &[]Func[fn(int) -> int]) -> []Func[fn(int) -> int]:
    out := []Func[fn(int) -> int]{}
    for fns |f|:
        out += fn(x int) -> int => f(x) * 2
    return out

-- The copy is put in another list.
fn copy_out(boxes &[]^Box) -> []^Box:
    out := []^Box{}
    for boxes |b|:
        out += b
    return out

-- The capture is given another value.
fn swap_in(fns &[]Func[fn(int) -> int], other Func[fn(int) -> int]) -> int:
    x := 0
    for fns |f|:
        if x > 15:
            f = other
        x = f(x)
    return x

-- A loop in the body, and a loop over the same list in it.
fn nested(boxes &[]^Box) -> int:
    sum := 0
    for boxes |a|:
        for 0..2:
            sum += a.get()
        for boxes |b|:
            sum += a.get() * b.get()
    return sum

-- Objects behind a trait.
fn areas(shapes &[]^Dyn[Shape]) -> int:
    sum := 0
    for shapes |s|:
        sum += s.area()
    return sum

-- The copy is kept in a local of the body and changed through its pointer.
fn bump(boxes &[]^Box) -> int:
    for boxes |b|:
        c := b
        c.n += 100
    return boxes.*[0].n

-- A method that gives back its receiver: the copy `d` takes the reference of the call's result, which is not a
-- copy of the capture, so its drop stays.
fn (^Box) own() -> ^Box:
    return self

fn owned_sum(boxes &[]^Box) -> int:
    sum := 0
    for boxes |b|:
        d := b.own()
        sum += d.n
    return sum

-- A local list that a value capture goes over.
fn local_list() -> int:
    boxes := make_boxes()
    sum := 0
    for boxes |b|:
        sum += b.get()
    return sum

fn main():
    fns := make_fns()
    test.eq(call_all(&fns), 60)
    test.eq(keep_found(&fns), 20)
    boxes := make_boxes()
    found := first_over(&boxes, 1).?
    boxes[1] = ^Box{n: 50}
    test.eq(found.n, 2)
    test.eq(pass_on(&fns), 63)
    wrapped := wrap_all(&fns)
    fns[0] = fn(x int) -> int => x
    test.eq(wrapped[0](1), 22)
    out := copy_out(&boxes)
    boxes[0] = ^Box{n: 70}
    test.eq(out[0].n, 1)
    test.eq(swap_in(&fns, fn(x int) -> int => x + 1), 21)
    test.eq(nested(&boxes), 70 * 2 + 50 * 2 + 3 * 2 + 123 * 123)
    shapes := []^Dyn[Shape]{^Sq{side: 2}, ^Sq{side: 3}}
    test.eq(areas(&shapes), 13)
    test.eq(bump(&boxes), 170)
    test.eq(local_list(), 6)
    test.eq(owned_sum(&boxes), boxes[0].n + boxes[1].n + boxes[2].n)
    print('ok')

--cytest: pass
