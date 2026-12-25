-- A loop over a span that a branch gives marks what the `scope` call borrows (N-48).
type H:
    xs []str

fn (scope &H) items() -> scope [&]str:
    return self.xs.span()

fn mk() -> ^H:
    return ^H{xs: {'a'.repeat(30), 'b'.repeat(30)}}

global G H = H{xs: {'g'.repeat(30), 'k'.repeat(30)}}

fn each(hh ^H, h2 ^H, c bool):
    var o ?[&]str = none
    for (o ?else hh.items()) |it|:
        print(it.len())
    for (if (c) hh.items() else hh.items()) |it|:
        h2.xs = {}
        print(it)

h := mk()
each(h, h, true)

--cytest: panic
--panic: Cannot change `h2.xs` while a call or a loop up the stack borrows `hh`, which shares its memory, because the borrow would point to freed memory. Change it after that call or loop ends.
--
--[trace]
--@MainPath():18:9 each:
--        h2.xs = {}
--        ^
--@MainPath():22:1 main:
--each(h, h, true)
--^
