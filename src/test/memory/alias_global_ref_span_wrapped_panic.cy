-- The borrow is in a struct literal that the call takes.
type H:
    xs []str
type W:
    p &str
global g ^H = ^H{xs: {'a', 'b'}}
fn usew(w W):
    g.xs = {}
usew(W{p: &g.xs.span()[0]})

--cytest: panic
--panic: Cannot change `g.xs` while a call or a loop up the stack borrows it, because the borrow would point to freed memory. Change it after that call or loop ends.
--
--[trace]
--@MainPath():8:5 usew:
--    g.xs = {}
--    ^
--@MainPath():9:1 main:
--usew(W{p: &g.xs.span()[0]})
--^
