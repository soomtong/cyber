-- A `scope` call checks the reference whose target it lends while it runs: the callee can not replace it, which
-- would leave the borrow it returns pointing into the freed old target (N-20).
type M:
    xs []str

type H:
    m ^M

global GH ^H = ^H{m: ^M{xs: {'c'.repeat(33)}}}

fn swap():
    GH.m = ^M{xs: {'d'.repeat(40)}}

fn idswap(scope p &M) -> scope &M:
    swap()
    return p

h := GH
r := idswap(&h.m.*)
print(r.xs[0].len())

--cytest: panic
--panic: Cannot change `GH.m` while a call or a loop up the stack borrows `h.m`, which shares its memory, because the borrow would point to freed memory. Change it after that call or loop ends.
--
--[trace]
--@MainPath():12:5 swap:
--    GH.m = ^M{xs: {'d'.repeat(40)}}
--    ^
--@MainPath():15:5 idswap:
--    swap()
--    ^
--@MainPath():19:6 main:
--r := idswap(&h.m.*)
--     ^
