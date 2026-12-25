-- A loop over a branch value of a global's `scope` call marks the global (N-48).
type H:
    xs []str

fn (scope &H) items() -> scope [&]str:
    return self.xs.span()

fn mk() -> ^H:
    return ^H{xs: {'a'.repeat(30), 'b'.repeat(30)}}

global G H = H{xs: {'g'.repeat(30), 'k'.repeat(30)}}

fn each(c bool):
    for (if (c) G.items() else G.items()) |it|:
        G.xs = {}
        print(it)

each(true)

--cytest: panic
--panic: Cannot change `G.xs` while a call or a loop up the stack borrows `G`, which shares its memory, because the borrow would point to freed memory. Change it after that call or loop ends.
--
--[trace]
--@MainPath():15:9 each:
--        G.xs = {}
--        ^
--@MainPath():18:1 main:
--each(true)
--^
