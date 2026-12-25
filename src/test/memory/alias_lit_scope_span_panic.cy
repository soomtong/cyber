-- A span that a `scope` method returns from a field of a struct literal (`VS{sp: m.xs.span()}.sp[..]`) is checked
-- while the call runs (N-20).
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

type VS:
    sp [&]str

fn uss(sp [&]str) -> int:
    s := &sp[0]
    k := grow()
    return s.len() + k

m := G
print(uss(VS{sp: m.xs.span()}.sp[..]))

--cytest: panic
--panic: Cannot change `G.xs` while a call or a loop up the stack borrows `m.xs`, which shares its memory, because the borrow would point to freed memory. Change it after that call or loop ends.
--
--[trace]
--@MainPath():9:5 grow:
--    G.xs = {'zz'}
--    ^
--@MainPath():22:10 uss:
--    k := grow()
--         ^
--@MainPath():26:7 main:
--print(uss(VS{sp: m.xs.span()}.sp[..]))
--      ^
