-- A `scope` call that is lent an element of a list at a computed index marks the list, which the function replaces
-- (N-179).
type N:
    xs []str
global es []^N = {^N{xs: {'v%{1}'.repeat(9)}}}
fn swap(scope n &^N) -> scope &str:
    es = {}
    return &n.xs[0]
i := 1
print(swap(&es[i - 1]).*)

--cytest: panic
--panic: Cannot change `es` while a call or a loop up the stack borrows `es[i - 1]`, which shares its memory, because the borrow would point to freed memory. Change it after that call or loop ends.
--
--[trace]
--@MainPath():7:5 swap:
--    es = {}
--    ^
--@MainPath():10:7 main:
--print(swap(&es[i - 1]).*)
--      ^
