-- An element of an array literal at an index that is not a constant, given to a value parameter
-- (`usew([2]W{..}[k])`), checks every element of the literal while the call runs (N-20).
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

fn usew(w W) -> int:
    return usem(w.p)

m := G
k := 1
print(usew([2]W{W{p: &m.*}, W{p: &m.*}}[k]))

--cytest: panic
--panic: Cannot change `G.xs` while a call or a loop up the stack borrows `m.*`, which shares its memory, because the borrow would point to freed memory. Change it after that call or loop ends.
--
--[trace]
--@MainPath():9:5 grow:
--    G.xs = {'zz'}
--    ^
--@MainPath():14:10 usem:
--    k := grow()
--         ^
--@MainPath():21:12 usew:
--    return usem(w.p)
--           ^
--@MainPath():25:7 main:
--print(usew([2]W{W{p: &m.*}, W{p: &m.*}}[k]))
--      ^
