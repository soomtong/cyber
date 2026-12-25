-- A borrow of the payload of a global option (`r := &G.?`) keeps the global checked: `G = none` would leave it
-- pointing at `none` (N-13).
type N:
    s str

global G ?^N = ^N{s: 'a'.repeat(30)}

fn clear():
    G = none

r := &G.?
clear()
print(r.s.len())

--cytest: panic
--panic: Cannot change `G` while a local borrows `G.?`, which shares its memory, because the borrow would point to freed memory. Change it after the last use of that local.
--
--[trace]
--@MainPath():9:5 clear:
--    G = none
--    ^
--@MainPath():12:1 main:
--clear()
--^
