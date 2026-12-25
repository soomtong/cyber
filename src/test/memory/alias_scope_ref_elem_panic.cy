-- A `scope` call that borrows an element that is a reference (`&hs[0]`): the target of the element is checked while
-- the call that takes the borrow runs (N-16).
type H:
    xs []str

fn first(scope hr &^H) -> scope &str:
    return &hr.xs[0]

fn take(r &str, h ^H) -> int:
    h.xs = {'zz'}
    return r.len()

hs := [](^H){^H{xs: {'a'.repeat(30)}}}
print(take(first(&hs[0]), hs[0]))

--cytest: panic
--panic: Cannot change `h.xs` while a call or a loop up the stack borrows `first(&hs[0])`, which shares its memory, because the borrow would point to freed memory. Change it after that call or loop ends.
--
--[trace]
--@MainPath():10:5 take:
--    h.xs = {'zz'}
--    ^
--@MainPath():14:7 main:
--print(take(first(&hs[0]), hs[0]))
--      ^
