-- A struct literal that owns memory is kept in a hidden local before its field is read (`V{w: W{p: &m.*},
-- s='x'}.w`): the borrows of that field are checked while the call runs too (N-19).
type M:
    xs []str

global G ^M = ^M{xs: {'a'.repeat(30)}}

fn grow() -> int:
    G.xs = {'zz'}
    return 0

type W:
    p &M

type V:
    w W
    s str

fn usew(w W) -> int:
    s := &w.p.xs[0]
    k := grow()
    return s.len() + k

m := G
print(usew(V{w: W{p: &m.*}, s: 'x'}.w))

--cytest: panic
--panic: Cannot change `G.xs` while a call or a loop up the stack borrows `m.*`, which shares its memory, because the borrow would point to freed memory. Change it after that call or loop ends.
--
--[trace]
--@MainPath():9:5 grow:
--    G.xs = {'zz'}
--    ^
--@MainPath():21:10 usew:
--    k := grow()
--         ^
--@MainPath():25:7 main:
--print(usew(V{w: W{p: &m.*}, s: 'x'}.w))
--      ^
