-- A `scope` call that takes a borrow of a reference (`hr &^H`), not `&h`: the target of the reference is checked
-- while a local keeps the borrow that it returns (N-16).
type H:
    xs []str

fn first(scope hr &^H) -> scope &str:
    return &hr.xs[0]

fn len_after(hr &^H, h2 ^H) -> int:
    r := first(hr)
    h2.xs = {'zz'}
    return r.len()

h := ^H{xs: {'a'.repeat(30)}}
print(len_after(&h, h))

--cytest: panic
--panic: Cannot change `h2.xs` while a local borrows `hr`, which shares its memory, because the borrow would point to freed memory. Change it after the last use of that local.
--
--[trace]
--@MainPath():11:5 len_after:
--    h2.xs = {'zz'}
--    ^
--@MainPath():15:7 main:
--print(len_after(&h, h))
--      ^
