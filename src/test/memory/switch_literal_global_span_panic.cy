-- A literal that the `switch` reads holds a span of a list in a global (`HP{s: G.xs.span()}`). The case marks the
-- global (N-175).
type HP:
    s [&]int
type E enum:
    case h HP
    case n int
type H:
    xs []int
global G H = H{xs: {1, 2}}
fn g():
    switch E.h(HP{s: G.xs.span()}):
        case .h |hp|:
            G.xs = {}
            print(hp.s[0])
        else: pass
g()

--cytest: panic
--panic: Cannot change `G.xs` while a local borrows `G.xs.span()`, which shares its memory, because the borrow would point to freed memory. Change it after the last use of that local.
--
--[trace]
--@MainPath():14:13 g:
--            G.xs = {}
--            ^
--@MainPath():17:1 main:
--g()
--^
