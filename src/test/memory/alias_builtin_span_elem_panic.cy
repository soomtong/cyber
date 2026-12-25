-- A span of an element that a builtin `span()` gave, which marks nothing itself (N-168).
type R:
    rows [][]str
fn set(r ^R): r.rows = {}
fn use1(s [&]str, r ^R) -> str:
    set(r)
    return s[0]
fn f(r ^R, q ^R):
    print(use1(r.rows.span()[0].span(), q))
z := ^R{rows: {{'a' + 'aaaaaaaaaaaaaaaaaaaaaaaa', 'b'}}}
f(z, z)

--cytest: panic
--panic: Cannot change `r.rows` while a call or a loop up the stack borrows it, because the borrow would point to freed memory. Change it after that call or loop ends.
--
--[trace]
--@MainPath():4:15 set:
--fn set(r ^R): r.rows = {}
--              ^
--@MainPath():6:5 use1:
--    set(r)
--    ^
--@MainPath():9:11 f:
--    print(use1(r.rows.span()[0].span(), q))
--          ^
--@MainPath():11:1 main:
--f(z, z)
--^
