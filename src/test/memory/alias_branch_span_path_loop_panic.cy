-- A loop over a value read through a branch value (`[0..]`, `[0].tags`) marks what the branches borrow (N-49).
type E:
    name str
    tags []str

type H:
    xs []str
    es []E

fn (scope &H) items() -> scope [&]str:
    return self.xs.span()

fn (scope &H) elems() -> scope [&]E:
    return self.es.span()

fn mk() -> ^H:
    return ^H{xs: {'a'.repeat(30), 'b'.repeat(30)}, es: {E{name: 'n'.repeat(30), tags: {'t'.repeat(30)}}}}

global G H = H{xs: {'g'.repeat(30), 'k'.repeat(30)}, es: {E{name: 'ge'.repeat(20), tags: {'gt'.repeat(20)}}}}

fn each(hh ^H, h2 ^H, c bool):
    for (if (c) hh.elems() else hh.elems())[0].tags |t|:
        print(t.len())
    for (if (c) hh.items() else hh.items())[0..] |it|:
        h2.xs = {}
        print(it)

h := mk()
each(h, h, true)

--cytest: panic
--panic: Cannot change `h2.xs` while a call or a loop up the stack borrows `hh`, which shares its memory, because the borrow would point to freed memory. Change it after that call or loop ends.
--
--[trace]
--@MainPath():25:9 each:
--        h2.xs = {}
--        ^
--@MainPath():29:1 main:
--each(h, h, true)
--^
