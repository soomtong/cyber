type H:
    xs []str

global g ^H = ^H{xs: {'a', 'b', 'c'}}

fn reset():
    g.xs = {}

h := g
for h.xs |x|:
    reset()
    print(x)

--cytest: panic
--panic: Cannot change `g.xs` while a call or a loop up the stack borrows `h.xs`, which shares its memory, because the borrow would point to freed memory. Change it after that call or loop ends.
--
--[trace]
--@MainPath():7:5 reset:
--    g.xs = {}
--    ^
--@MainPath():11:5 main:
--    reset()
--    ^
