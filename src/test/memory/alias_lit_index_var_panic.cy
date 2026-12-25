-- An element of an array literal at an index that is not a constant (`[2]W{..}[k].p`) checks every element of
-- the literal while the call runs (N-20).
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

m := G
k := 1
print(usem([2]W{W{p: &m.*}, W{p: &m.*}}[k].p))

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
--@MainPath():22:7 main:
--print(usem([2]W{W{p: &m.*}, W{p: &m.*}}[k].p))
--      ^
