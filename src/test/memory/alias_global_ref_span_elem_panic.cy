-- An element of the span of a list behind a global reference. The mark of the call reads `g` again: the span is in a
-- hidden local that is declared before the mark.
type H:
    xs []str
global g ^H = ^H{xs: {'a', 'b'}}
fn reset():
    g.xs = {}
fn one(a &str):
    reset()
one(&g.xs.span()[0])

--cytest: panic
--panic: Cannot change `g.xs` while a call or a loop up the stack borrows it, because the borrow would point to freed memory. Change it after that call or loop ends.
--
--[trace]
--@MainPath():7:5 reset:
--    g.xs = {}
--    ^
--@MainPath():9:5 one:
--    reset()
--    ^
--@MainPath():10:1 main:
--one(&g.xs.span()[0])
--^
