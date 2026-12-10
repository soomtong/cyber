-- A `scope` function called through a function value checks the reference whose target it lends (N-20).
type M:
    xs []str

type H:
    m ^M

global GH ^H = ^H{m=^M{xs={'c'.repeat(33)}}}

fn idswap(scope p &M) -> scope &M:
    GH.m = ^M{xs={'d'.repeat(40)}}
    return p

f := idswap
h := GH
r := f(&h.m.*)
print(r.xs[0].len())

--cytest: panic
--panic: Cannot change `GH.m` while a call or a loop up the stack borrows `h.m`, which shares its memory: the borrow would point to freed memory. Change it after that call or loop ends.
--
--[trace]
--@MainPath():11:5 idswap:
--    GH.m = ^M{xs={'d'.repeat(40)}}
--    ^
--@MainPath():16:6 main:
--r := f(&h.m.*)
--     ^
