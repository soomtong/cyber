-- An element of an array literal (`[1]W{..}[0].p`) is checked while the call runs (N-20).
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
print(usem([1]W{W{p: &m.*}}[0].p))

--cytest: panic
--panic: Cannot change `G.xs` while a call or a loop up the stack borrows `m.*`, which shares its memory, because the borrow would point to freed memory. Change it after that call or loop ends.
--
--[trace]
--@MainPath():8:5 grow:
--    G.xs = {'zz'}
--    ^
--@MainPath():13:10 usem:
--    k := grow()
--         ^
--@MainPath():20:7 main:
--print(usem([1]W{W{p: &m.*}}[0].p))
--      ^
