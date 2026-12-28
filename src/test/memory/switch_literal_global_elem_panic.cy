-- A literal that the `switch` reads borrows an element of a list that a global holds (`V.r(&G.xs[0])`). The case marks
-- the global (N-175).
type V enum:
    case r &int
    case n int
type H:
    xs []int
global G H = H{xs: {1, 2, 3}}
fn g():
    switch V.r(&G.xs[0]):
        case .r |r|:
            G.xs = {}
            print(r.*)
        else: pass
g()

--cytest: panic
--panic: Cannot change `G.xs` while a local borrows `G.xs[0]`, which shares its memory, because the borrow would point to freed memory. Change it after the last use of that local.
--
--[trace]
--@MainPath():12:13 g:
--            G.xs = {}
--            ^
--@MainPath():15:1 main:
--g()
--^
