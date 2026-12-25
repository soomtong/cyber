-- The value of a `switch` expression that borrows from a capture keeps the payload marked (N-171).
type Ch enum:
    case s []int
    case n int

type B:
    with NoCopy
    c Ch

global K int = 3

fn f(b ^B, c ^B):
    y := switch b.c:
        case .s |&x| => &x[0]
        else => &K
    c.c = Ch.n(5)
    print(y.*)

b := ^B{c: Ch.s({7, 8})}
f(b, b)

--cytest: panic
--panic: Cannot change `c.c` while a local borrows `b.c`, which shares its memory, because the borrow would point to freed memory. Change it after the last use of that local.
--
--[trace]
--@MainPath():16:5 f:
--    c.c = Ch.n(5)
--    ^
--@MainPath():20:1 main:
--f(b, b)
--^
