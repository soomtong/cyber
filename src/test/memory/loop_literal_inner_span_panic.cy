-- The loop reads a literal that holds a span of a literal inside it (`HP{s: HP{s: h.xs.span()}.s[0..]}.s`) (N-175).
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
    for HP{s: HP{s: h.xs.span()}.s[0..]}.s |x|:
        gh.xs = {}
        print(x)
g(gh)

--cytest: panic
--panic: Cannot change `gh.xs` while a call or a loop up the stack borrows `h.xs`, which shares its memory, because the borrow would point to freed memory. Change it after that call or loop ends.
--
--[trace]
--@MainPath():13:9 g:
--        gh.xs = {}
--        ^
--@MainPath():15:1 main:
--g(gh)
--^
