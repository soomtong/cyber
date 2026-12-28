-- A literal that the `switch` reads holds a borrow (`V.r(&h.xs[0])`). The case marks the place as a local that keeps
-- the literal does (N-175).
type V enum:
    case r &int
    case n int
type H:
    with NoCopy
    xs []int
global gh ^H = ^H{xs: {7, 8}}
fn g(h ^H):
    switch V.r(&h.xs[0]):
        case .r |r|:
            gh.xs = {}
            print(r.*)
        else: pass
g(gh)


--cytest: panic
--panic: Cannot change `gh.xs` while a local borrows `h.xs[0]`, which shares its memory, because the borrow would point to freed memory. Change it after the last use of that local.
--
--[trace]
--@MainPath():13:13 g:
--            gh.xs = {}
--            ^
--@MainPath():16:1 main:
--g(gh)
--^
