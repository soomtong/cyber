-- A loop over a span that a method of a trait object returns in a result (`!`) marks the object (N-43).
type Fst trait:
    fn items() -> scope ![&]str
    fn cnt() -> int

type H:
    with Fst
    xs []str

fn (scope &H) items() -> scope ![&]str:
    return self.xs.span()

fn (&H) cnt() -> int:
    return self.xs.len()

fn mk(c str) -> ^H:
    return ^H{xs={c.repeat(30), c.repeat(20)}}

fn each(d ^Dyn[Fst], h2 ^H) -> !void:
    for d.items()! |x|:
        h2.xs = {'zz'}
        print(x.len())

h := mk('a')
each(h, h)!

--cytest: panic
--panic: Cannot change `h2.xs` while a call or a loop up the stack borrows `d.items()!`, which shares its memory: the borrow would point to freed memory. Change it after that call or loop ends.
--
--[trace]
--@MainPath():21:9 each:
--        h2.xs = {'zz'}
--        ^
--@MainPath():25:1 main:
--each(h, h)!
--^
