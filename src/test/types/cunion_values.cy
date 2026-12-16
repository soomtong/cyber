use test

-- C unions, choice tags and structs with no size in functions (with `-Dmir -Dno-inline` the code generated
-- through the MIR, `src/mir_bc.zig`): a `cunion` made, passed, returned, changed in place and kept in a global,
-- the tag of a choice read as its enum, and `^T{}` of a struct with no size whose fields still run in order.

type P cstruct:
    x int
    y int

type U cunion:
    case w i64
    case b byte
    case f float
    case p P

global G U = U.w(3)

fn make(n int) -> U:
    return U.p(P{x=n, y=n + 1})

fn sum(u U) -> int:
    return u.p.x + u.p.y

fn widen(u U) -> U:
    v := u
    v.b = 0xff
    return v

type Empty:
    pass_none void

type Inner:
    e Empty

global log str = ''

fn note(s str):
    log += s

type Shape trait:
    fn name() -> str

type Dot:
    with Shape

fn (&Dot) name() -> str:
    return 'dot'

type C enum:
    case one int
    case two str
    case nothing

fn tag(c C) -> int:
    switch c:
        case .one: return 1
        case .two: return 2
        case .nothing: return 3

test.eq(7, sum(make(3)))
test.eq(0x1ff, widen(U.w(0x100)).w)
test.eq(3, G.w)
G = make(5)
test.eq(11, sum(G))

d := ^Dot{}
test.eq('dot', d.name())
var s ^Dyn[Shape] = d
test.eq('dot', s.name())

e := ^Empty{pass_none=note('a')}
i := ^Inner{e=Empty{pass_none=note('b')}}
test.eq('ab', log)

test.eq(1, tag(C.one(1)))
test.eq(2, tag(C.two('x')))
test.eq(3, tag(C.nothing))

--cytest: pass
