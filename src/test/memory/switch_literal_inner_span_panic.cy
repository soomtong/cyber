-- A literal holds a span of a literal inside it (`V.s(HP{s: h.xs.span()}.s[0..])`). The case marks what the inner
-- literal borrows (N-175).
type V enum:
    case s [&]int
    case n int
type HP:
    s [&]int
type H:
    xs []int
global gh ^H = ^H{xs: {7, 8}}
global G H = H{xs: {1, 2}}
fn g(h ^H):
    switch V.s(HP{s: h.xs.span()}.s[0..]):
        case .s |s|:
            gh.xs = {}
            print(s[0])
        else: pass
g(gh)

--cytest: panic
--panic: Cannot change `gh.xs` while a local borrows `h.xs`, which shares its memory, because the borrow would point to freed memory. Change it after the last use of that local.
--
--[trace]
--@MainPath():15:13 g:
--            gh.xs = {}
--            ^
--@MainPath():18:1 main:
--g(gh)
--^
