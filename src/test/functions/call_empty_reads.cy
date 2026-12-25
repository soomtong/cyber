use test

-- Values with no size that only run their code: a global read, `^e` of a local, a capture, and a C union whose
-- cases have no size (`mir_lower.isVoid`).

global Count int = 0

fn note():
    Count += 1

type Empty:
    nothing void

type Holder:
    e Empty

type V cunion:
    case a Empty
    case b [0]int

global GE Empty = Empty{nothing: note()}
global GH Holder = Holder{e: Empty{nothing: note()}}
global GV V = V.a(Empty{nothing: note()})

fn pass_e(e Empty) -> Empty:
    note()
    return e

fn pass_v(v V) -> V:
    note()
    return v

fn reads() -> int:
    e := GE
    f := GH.e
    g := pass_e(GE)
    return 1

fn boxed() -> int:
    e := Empty{nothing: note()}
    r := ^e
    return 2

fn captured() -> int:
    e := Empty{nothing: note()}
    f := fn() => e
    g := f()
    return 3

fn unions() -> int:
    v := V.a(Empty{nothing: note()})
    w := pass_v(v)
    u := pass_v(GV)
    return 4

test.eq(Count, 3)
test.eq(reads(), 1)
test.eq(Count, 4)
test.eq(boxed(), 2)
test.eq(Count, 5)
test.eq(captured(), 3)
test.eq(Count, 6)
test.eq(unions(), 4)
test.eq(Count, 9)
--cytest: pass
