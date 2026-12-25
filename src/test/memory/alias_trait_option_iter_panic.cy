-- A loop over the span of a trait object converted to an option (N-43).
type Fst trait:
    fn items() -> scope [&]str
type H:
    with Fst
    xs []str
fn (scope &H) items() -> scope [&]str:
    return self.xs.span()
fn mk(c str) -> ^H:
    return ^H{xs: {c.repeat(30), c.repeat(20)}}
fn f(d ^Dyn[Fst], h2 ^H):
    for (?[&]str(d.items())).? |x|:
        h2.xs = {'zz'}
        print(x)
h := mk('a')
f(h, h)

--cytest: panic
--panic: Cannot change `h2.xs` while a call or a loop up the stack borrows `d`, which shares its memory, because the borrow would point to freed memory. Change it after that call or loop ends.
--
--[trace]
--@MainPath():13:9 f:
--        h2.xs = {'zz'}
--        ^
--@MainPath():16:1 main:
--f(h, h)
--^
