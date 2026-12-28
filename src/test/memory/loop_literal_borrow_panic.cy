-- A literal that the loop reads holds a borrow (`HP{s: h.xs.span()}.s`, `[1]W{W{p: &h.xs[0]}}`). The loop marks the
-- place as a local that keeps the literal does (N-175).
type HP:
    s [&]int
type W:
    p &int
type H:
    with NoCopy
    xs []int
global gh ^H = ^H{xs: {7, 8}}
fn g(h ^H):
    for HP{s: h.xs.span()}.s |x|:
        gh.xs = {}
        print(x)
fn k(h ^H):
    for [1]W{W{p: &h.xs[0]}} |w|:
        gh.xs = {}
        print(w.p.*)
g(gh)


--cytest: panic
--panic: Cannot change `gh.xs` while a call or a loop up the stack borrows `h.xs`, which shares its memory, because the borrow would point to freed memory. Change it after that call or loop ends.
--
--[trace]
--@MainPath():13:9 g:
--        gh.xs = {}
--        ^
--@MainPath():19:1 main:
--g(gh)
--^
