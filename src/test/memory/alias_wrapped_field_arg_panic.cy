-- A borrow field read out of a struct literal (`usem(W{p: &m.*}.p)`) is checked while the call runs (N-19).
type M:
    xs []str

global G ^M = ^M{xs: {'a'.repeat(30)}}

fn grow() -> int:
    G.xs = {'zz'}
    return 0

type W:
    p &M

fn usem(n &M) -> int:
    s := &n.xs[0]
    k := grow()
    return s.len() + k

m := G
print(usem(W{p: &m.*}.p))

--cytest: panic
--panic: Cannot change `G.xs` while a call or a loop up the stack borrows `m.*`, which shares its memory, because the borrow would point to freed memory. Change it after that call or loop ends.
--
--[trace]
--@MainPath():8:5 grow:
--    G.xs = {'zz'}
--    ^
--@MainPath():16:10 usem:
--    k := grow()
--         ^
--@MainPath():20:7 main:
--print(usem(W{p: &m.*}.p))
--      ^
