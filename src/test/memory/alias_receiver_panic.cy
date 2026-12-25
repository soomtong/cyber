type H:
    xs []str

global g ^H = ^H{xs: {'a', 'b'}}

fn (&H) walk():
    for self.xs |x|:
        g.xs.append(x)

h := g
h.walk()

--cytest: panic
--panic: Cannot change `g.xs` while a call or a loop up the stack borrows `h`, which shares its memory, because the borrow would point to freed memory. Change it after that call or loop ends.
--
--[trace]
--@MainPath():8:9 H.walk:
--        g.xs.append(x)
--        ^
--@MainPath():11:1 main:
--h.walk()
--^
