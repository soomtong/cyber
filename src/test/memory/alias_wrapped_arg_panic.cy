-- A struct literal that holds a borrow, passed by value (`usew(W{p: &m.*})`), is checked while the call runs.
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

m := G
print(usew(W{p: &m.*}))

--cytest: panic
--panic: Cannot change `G.xs` while a call or a loop up the stack borrows `m.*`, which shares its memory, because the borrow would point to freed memory. Change it after that call or loop ends.
--
--[trace]
--@MainPath():8:5 grow:
--    G.xs = {'zz'}
--    ^
--@MainPath():16:10 usew:
--    k := grow()
--         ^
--@MainPath():20:7 main:
--print(usew(W{p: &m.*}))
--      ^
