-- The result of a `scope` call that takes a `&Dyn[T]` borrows the place lent to it (N-43).
type Fst trait:
    fn items() -> scope [&]str
type H:
    with Fst
    xs []str
fn (scope &H) items() -> scope [&]str:
    return self.xs.span()
fn mk(c str) -> ^H:
    return ^H{xs: {c.repeat(30), c.repeat(20)}}
fn its(scope d &Dyn[Fst]) -> scope [&]str: return d.items()
fn use2(s [&]str, h2 ^H):
    h2.xs = {'zz'}
    print(s[0])
h := mk('a')
use2(its(&h.*), h)

--cytest: panic
--panic: Cannot change `h2.xs` while a call or a loop up the stack borrows `h.*`, which shares its memory, because the borrow would point to freed memory. Change it after that call or loop ends.
--
--[trace]
--@MainPath():13:5 use2:
--    h2.xs = {'zz'}
--    ^
--@MainPath():16:1 main:
--use2(its(&h.*), h)
--^
