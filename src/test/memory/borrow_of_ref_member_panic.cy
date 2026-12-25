-- A local that keeps a borrow taken through `&^H` is checked like one taken through `hr.*` (N-10).
type H:
    xs []int

fn first(hr &^H, h2 ^H) -> int:
    r := &hr.xs[0]
    h2.xs = {9}
    return r.*

h := ^H{xs: {1, 2}}
print(first(&h, h))

--cytest: panic
--panic: Cannot change `h2.xs` while a local borrows `hr.xs[0]`, which shares its memory, because the borrow would point to freed memory. Change it after the last use of that local.
--
--[trace]
--@MainPath():7:5 first:
--    h2.xs = {9}
--    ^
--@MainPath():11:7 main:
--print(first(&h, h))
--      ^
