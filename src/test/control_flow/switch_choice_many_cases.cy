use t 'test'

-- A case of a `switch` on a choice can name several cases, with a capture when their payloads have one type.
type V enum:
    case a
    case b str
    case c int
    case d int
    case e str
    case f float

fn (&V) both() -> str:
    switch self.*:
        case .b, .e |s|: return 'text ' + s
        case .c, .d |n|: return 'int ' + str(n)
        case .a, .f: return 'other'

fn weigh(v V) -> int:
    return switch v:
        case .a, .b, .f => 1
        case .c, .d |x| => x * 10
        else => 0

-- A borrow of the payload writes into the choice.
fn grow(v &&V):
    switch v.*:
        case .c, .d |&n|: n.* += 1
        case .a, .b, .e, .f: pass

-- A case without a body goes to the next one, and to its capture.
fn fall(v V) -> int:
    switch v:
        case .c
        case .d |n|: return n
        case .a
        case .b, .e, .f: return -1

t.eq(fall(.c(5)), 5)
t.eq(fall(.d(6)), 6)
t.eq(fall(.a), -1)
t.eq(V.a.both(), 'other')
t.eq(V.b('x').both(), 'text x')
t.eq(V.c(3).both(), 'int 3')
t.eq(V.d(4).both(), 'int 4')
t.eq(V.e('yy').both(), 'text yy')
t.eq(V.f(1.5).both(), 'other')
t.eq(weigh(.a), 1)
t.eq(weigh(.f(2.0)), 1)
t.eq(weigh(.d(4)), 40)
t.eq(weigh(.e('q')), 0)
var v V = .d(6)
grow(&&v)
t.eq(v.both(), 'int 7')

--cytest: pass
