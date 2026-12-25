-- A loop over the span of an element that is read out of the span of a list behind a global reference.
type H:
    rows [][]str
global g ^H = ^H{rows: {{'a', 'b'}}}
for g.rows.span()[0].span() |x|:
    g.rows = {}

--cytest: panic
--panic: Cannot change `g.rows` while a call or a loop up the stack borrows it, because the borrow would point to freed memory. Change it after that call or loop ends.
--
--[trace]
--@MainPath():6:5 main:
--    g.rows = {}
--    ^
