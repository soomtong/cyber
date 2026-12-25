-- A `scope` call checks every reference on the way to the target it lends: replacing an outer one
-- (`GH = ...` for `&GH.m.*`) frees the inner one with its target (N-20).
type M:
    xs []str

type H:
    m ^M

global GH ^H = ^H{m: ^M{xs: {'c'.repeat(33)}}}

fn idswap(scope p &M) -> scope &M:
    GH = ^H{m: ^M{xs: {'d'.repeat(40)}}}
    return p

r := idswap(&GH.m.*)
print(r.xs[0].len())

--cytest: panic
--panic: Cannot change `GH` while a call or a loop up the stack borrows it, because the borrow would point to freed memory. Change it after that call or loop ends.
--
--[trace]
--@MainPath():12:5 idswap:
--    GH = ^H{m: ^M{xs: {'d'.repeat(40)}}}
--    ^
--@MainPath():15:6 main:
--r := idswap(&GH.m.*)
--     ^
