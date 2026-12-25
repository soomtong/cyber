-- A reference that a call returns, converted to a borrow inside a struct literal (`W{p: getg()}`), is kept in a hidden
-- local and checked while the call runs.
type M:
    xs []str

global G ^M = ^M{xs: {'a'.repeat(30)}}

fn grow() -> int:
    G.xs = {'zz'}
    return 0

type W:
    p &M

fn usew(w W) -> int:
    s := &w.p.xs[0]
    k := grow()
    return s.len() + k

fn getg() -> ^M:
    return G

print(usew(W{p: getg()}))

--cytest: panic
--panic: Cannot change `G.xs` while a call or a loop up the stack borrows `getg()`, which shares its memory, because the borrow would point to freed memory. Change it after that call or loop ends.
--
--[trace]
--@MainPath():9:5 grow:
--    G.xs = {'zz'}
--    ^
--@MainPath():17:10 usew:
--    k := grow()
--         ^
--@MainPath():23:7 main:
--print(usew(W{p: getg()}))
--      ^
