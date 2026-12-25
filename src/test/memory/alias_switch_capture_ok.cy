-- The mark of a borrow capture ends after the last statement that names it, and a case without one marks nothing (N-171).
use t 'test'

type Ch enum:
    case s []int
    case n int

type B:
    with NoCopy
    c Ch

global K int = 3

fn after_use(b ^B, c ^B):
    switch b.c:
        case .s |&x|:
            n := x[0]
            c.c = Ch.n(n)
        else: pass

fn unused(b ^B, c ^B):
    switch b.c:
        case .s |&x|: c.c = Ch.n(1) -- x is not used
        else: pass

fn other_case(b ^B):
    switch b.c:
        case .s |&x|: t.eq(3, x[0])
        case .n |n|: b.c = Ch.s({n})

fn value(b ^B, c ^B) -> int:
    y := switch b.c:
        case .s |&x| => &x[0]
        else => &K
    n := y.*
    c.c = Ch.n(5)
    return n

fn num(b ^B) -> int:
    return switch b.c:
        case .n |n| => n
        case .s |&x| => x[0] + 100

b := ^B{c: Ch.s({7, 8})}
after_use(b, b)
t.eq(7, num(b))
b.c = Ch.s({9})
unused(b, b)
t.eq(1, num(b))
b.c = Ch.n(3)
other_case(b)
t.eq(103, num(b))
t.eq(3, value(b, b))
t.eq(5, num(b))

-- The object of an element stays while the case runs.
global bs []^B = {}
fn drop_list(i int) -> int:
    switch bs[i].c:
        case .s |&x|:
            bs = {}
            return x[0]
        else: return 0
bs.append(^B{c: Ch.s({7, 8})})
t.eq(7, drop_list(0))

--cytest: pass
