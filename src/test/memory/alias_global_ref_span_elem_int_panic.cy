-- The same for elements that are not managed, in the middle of the arguments.
type H:
    xs []int
global g ^H = ^H{xs: {1, 2}}
fn mid(n int, a &int, m int):
    g.xs = {}
mid(1, &g.xs.span()[1..][0], 2)

--cytest: panic
--panic: Cannot change `g.xs` while a call or a loop up the stack borrows it, because the borrow would point to freed memory. Change it after that call or loop ends.
--
--[trace]
--@MainPath():6:5 mid:
--    g.xs = {}
--    ^
--@MainPath():7:1 main:
--mid(1, &g.xs.span()[1..][0], 2)
--^
