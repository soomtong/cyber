-- The mark of a call that returns a borrow of the object lasts to the end of the statement (N-159).
type Fst trait:
    fn items() -> scope [&]str
type H:
    with Fst
    xs []str
fn (scope &H) items() -> scope [&]str:
    return self.xs.span()
fn mk(c str) -> ^H:
    return ^H{xs: {c.repeat(30), c.repeat(20)}}
fn wipe(h ^H) -> int:
    h.xs = {'zz'}
    return 0
fn each(d ^Dyn[Fst], h2 ^H):
    print(d.items()[wipe(h2)])
h := mk('a')
each(h, h)

--cytest: panic
--panic: Cannot change `h.xs` while a call or a loop up the stack borrows `d`, which shares its memory, because the borrow would point to freed memory. Change it after that call or loop ends.
--
--[trace]
--@MainPath():12:5 wipe:
--    h.xs = {'zz'}
--    ^
--@MainPath():15:21 each:
--    print(d.items()[wipe(h2)])
--                    ^
--@MainPath():17:1 main:
--each(h, h)
--^
