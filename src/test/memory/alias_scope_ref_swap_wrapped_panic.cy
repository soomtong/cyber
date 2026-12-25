-- A `scope` call checks the reference whose target a struct literal argument lends while it runs (N-20).
type M:
    xs []str

type H:
    m ^M

type W:
    p &M

global G ^M = ^M{xs: {'a'.repeat(30)}}

fn pickswap(scope w W) -> scope &M:
    G = ^M{xs: {'d'.repeat(40)}}
    return w.p

r := pickswap(W{p: &G.*})
print(r.xs[0].len())

--cytest: panic
--panic: Cannot change `G` while a call or a loop up the stack borrows it, because the borrow would point to freed memory. Change it after that call or loop ends.
--
--[trace]
--@MainPath():14:5 pickswap:
--    G = ^M{xs: {'d'.repeat(40)}}
--    ^
--@MainPath():17:6 main:
--r := pickswap(W{p: &G.*})
--     ^
