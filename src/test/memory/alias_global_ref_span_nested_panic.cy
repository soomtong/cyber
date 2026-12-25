-- The reference `g.next` is held while the call runs, so the list of its target is what a change must not free.
type N:
    xs []str
type H:
    next ^N
global g ^H = ^H{next: ^N{xs: {'a', 'b'}}}
fn one(a &str):
    g.next = ^N{xs: {'c'}}
    if a.* != 'a': panic('The element was freed.')
fn two(a &str):
    g.next.xs = {}
one(&g.next.xs.span()[0])
two(&g.next.xs.span()[0])

--cytest: panic
--panic: Cannot change `g.next.xs` while a call or a loop up the stack borrows it, because the borrow would point to freed memory. Change it after that call or loop ends.
--
--[trace]
--@MainPath():11:5 two:
--    g.next.xs = {}
--    ^
--@MainPath():13:1 main:
--two(&g.next.xs.span()[0])
--^
