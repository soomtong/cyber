-- A function called through a function value checks the reference whose target it is lent while it runs (N-20). One that
-- returns the borrow can not be called through a value (N-169, `func_value_borrow_result_error.cy`).
type M:
    xs []str

type H:
    m ^M

global GH ^H = ^H{m: ^M{xs: {'c'.repeat(33)}}}

fn idswap(scope p &M) -> int:
    GH.m = ^M{xs: {'d'.repeat(40)}}
    return p.xs[0].len()

f := idswap
h := GH
r := f(&h.m.*)
print(r)

--cytest: panic
--panic: Cannot change `GH.m` while a call or a loop up the stack borrows `h.m`, which shares its memory, because the borrow would point to freed memory. Change it after that call or loop ends.
--
--[trace]
--@MainPath():12:5 idswap:
--    GH.m = ^M{xs: {'d'.repeat(40)}}
--    ^
--@MainPath():17:6 main:
--r := f(&h.m.*)
--     ^
