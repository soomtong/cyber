-- The loop reads a literal through a span of it (`[1]W{W{p: &h.xs[0]}}[0..]`, `HP{s: h.xs.span()}.s[0..]`) (N-175).
type HP:
    s [&]int
type W:
    p &int
type H:
    with NoCopy
    xs []int
global gh ^H = ^H{xs: {7, 8}}
fn g(h ^H):
    for HP{s: h.xs.span()}.s[0..] |x|:
        print(x)
    for [1]W{W{p: &h.xs[0]}}[0..] |w|:
        gh.xs = {}
        print(w.p.*)
g(gh)

--cytest: panic
--panic: Cannot change `gh.xs` while a call or a loop up the stack borrows `h.xs[0]`, which shares its memory, because the borrow would point to freed memory. Change it after that call or loop ends.
--
--[trace]
--@MainPath():14:9 g:
--        gh.xs = {}
--        ^
--@MainPath():16:1 main:
--g(gh)
--^
