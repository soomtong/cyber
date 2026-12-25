-- A place reached through a borrow that a struct literal holds (`&W{p: &m.*}.p.xs`) is checked while the call
-- runs (N-20).
type M:
    xs []str

global G ^M = ^M{xs: {'a'.repeat(30)}}

fn grow() -> int:
    G.xs = {'zz'}
    return 0

fn usem(n &M) -> int:
    s := &n.xs[0]
    k := grow()
    return s.len() + k

type W:
    p &M

fn uses(xs &[]str) -> int:
    s := &xs[0]
    k := grow()
    return s.len() + k

m := G
print(uses(&W{p: &m.*}.p.xs))

--cytest: panic
--panic: Cannot change `G.xs` while a call or a loop up the stack borrows `m.*`, which shares its memory, because the borrow would point to freed memory. Change it after that call or loop ends.
--
--[trace]
--@MainPath():9:5 grow:
--    G.xs = {'zz'}
--    ^
--@MainPath():22:10 uses:
--    k := grow()
--         ^
--@MainPath():26:7 main:
--print(uses(&W{p: &m.*}.p.xs))
--      ^
