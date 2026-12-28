-- The control reads a borrow out of a literal inside the literal (`V.r(W{p: &h.xs[0]}.p)`) (N-175).
type V enum:
    case r &int
    case n int
type W:
    p &int
type H:
    xs []int
global gh ^H = ^H{xs: {7, 8}}
fn g(h ^H):
    switch V.r(W{p: &h.xs[0]}.p):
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
