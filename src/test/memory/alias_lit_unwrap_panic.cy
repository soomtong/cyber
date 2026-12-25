-- The payload of an option field of a struct literal (`usem(O{o: &m.*}.o.?)`) is checked while the call runs (N-20).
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

type O:
    o ?&M

m := G
print(usem(O{o: &m.*}.o.?))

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
--print(usem(O{o: &m.*}.o.?))
--      ^
