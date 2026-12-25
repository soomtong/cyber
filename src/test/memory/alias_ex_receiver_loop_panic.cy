type H:
    xs []int

global g ^H = ^H{xs: {1, 2}}

fn (&&H) walk():
    for g.xs |x|:
        self.xs.append(x)

h := g
h.*.walk()

--cytest: panic
--panic: Cannot borrow `g.xs` while a call or a loop up the stack borrows `h.*` exclusively, which shares its memory.
--
--[trace]
--@MainPath():7:9 H.walk:
--    for g.xs |x|:
--        ^
--@MainPath():11:1 main:
--h.*.walk()
--^
