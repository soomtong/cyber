-- The trait object of the loop is an element, and the loop is over a part of the span (N-43).
type Fst trait:
    fn items() -> scope [&]str
    fn cnt() -> int

type H:
    with Fst
    xs []str

fn (scope &H) items() -> scope [&]str:
    return self.xs.span()

fn (&H) cnt() -> int:
    return self.xs.len()

fn mk(c str) -> ^H:
    return ^H{xs={c.repeat(30), c.repeat(20)}}

fn each(ds []^Dyn[Fst], i int, h2 ^H):
    for ds[i].items()[1..] |x|:
        h2.xs = {'zz'}
        print(x.len())

h := mk('a')
each([]^Dyn[Fst]{h}, 0, h)

--cytest: panic
--panic: Cannot change `h2.xs` while a call or a loop up the stack borrows `ds[i].items()[1..]`, which shares its memory: the borrow would point to freed memory. Change it after that call or loop ends.
--
--[trace]
--@MainPath():21:9 each:
--        h2.xs = {'zz'}
--        ^
--@MainPath():25:1 main:
--each([]^Dyn[Fst]{h}, 0, h)
--^
