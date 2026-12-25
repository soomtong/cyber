-- A reference converted to a borrow of its target and kept in a local (`var r &M = m`) keeps the target checked
-- (N-17).
type M:
    xs []str

global G ^M = ^M{xs: {'a'.repeat(30)}}

fn grow() -> int:
    G.xs = {'zz'}
    return 0

m := G
var r &M = m
s := &r.xs[0]
_ = grow()
print(s.len())

--cytest: panic
--panic: Cannot change `G.xs` while a local borrows `m`, which shares its memory, because the borrow would point to freed memory. Change it after the last use of that local.
--
--[trace]
--@MainPath():9:5 grow:
--    G.xs = {'zz'}
--    ^
--@MainPath():15:5 main:
--_ = grow()
--    ^
