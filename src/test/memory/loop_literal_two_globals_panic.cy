-- A literal that the loop reads holds spans of two globals. The loop marks both, so a change of the second panics
-- (N-175).
type P2:
    a [&]int
    b [&]int
type H:
    xs []int
global G H = H{xs: {1, 2}}
global G2 H = H{xs: {3, 4}}
fn g():
    for P2{a: G.xs.span(), b: G2.xs.span()}.b |x|:
        G2.xs = {}
        print(x)
g()

--cytest: panic
--panic: Cannot change `G2.xs` while a call or a loop up the stack borrows `G2.xs.span()`, which shares its memory, because the borrow would point to freed memory. Change it after that call or loop ends.
--
--[trace]
--@MainPath():12:9 g:
--        G2.xs = {}
--        ^
--@MainPath():14:1 main:
--g()
--^
