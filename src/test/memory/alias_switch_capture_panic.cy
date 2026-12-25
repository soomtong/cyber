-- A borrow capture of a `switch` case marks the payload until its last use (N-171).
type Ch enum:
    case s []int
    case n int

type B:
    with NoCopy
    c Ch

fn f(b ^B, c ^B):
    switch b.c:
        case .s |&x|:
            y := &x[0]
            c.c = Ch.n(5)
            print(y.*)
        else: pass

b := ^B{c: Ch.s({7, 8})}
f(b, b)

--cytest: panic
--panic: Cannot change `c.c` while a local borrows `b.c`, which shares its memory, because the borrow would point to freed memory. Change it after the last use of that local.
--
--[trace]
--@MainPath():14:13 f:
--            c.c = Ch.n(5)
--            ^
--@MainPath():19:1 main:
--f(b, b)
--^
