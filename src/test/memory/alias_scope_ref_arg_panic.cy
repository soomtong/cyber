-- A borrow that a `scope` call returns, passed to a call: the target of the reference that it came through is checked
-- while that call runs (N-12).
type H:
    xs []str

fn first(scope hr &^H) -> scope &str:
    return &hr.xs[0]

fn take(r &str, h ^H) -> int:
    h.xs = {'zz'}
    return r.len()

h := ^H{xs: {'a'.repeat(30)}}
print(take(first(&h), h))

--cytest: panic
--panic: Cannot change `h.xs` while a call or a loop up the stack borrows `first(&h)`, which shares its memory, because the borrow would point to freed memory. Change it after that call or loop ends.
--
--[trace]
--@MainPath():10:5 take:
--    h.xs = {'zz'}
--    ^
--@MainPath():14:7 main:
--print(take(first(&h), h))
--      ^
