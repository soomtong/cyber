type H:
    xs []int

global g ^H = ^H{xs: {1, 2}}

fn grow(xs &&[]int):
    xs.append(3)

h := g
for g.xs |x|:
    grow(&&h.xs)

--cytest: panic
--panic: Cannot borrow `h.xs` exclusively while a call or a loop up the stack borrows `g.xs`, which shares its memory. Read what that one needs into a local first.
--
--[trace]
--@MainPath():11:10 main:
--    grow(&&h.xs)
--         ^
