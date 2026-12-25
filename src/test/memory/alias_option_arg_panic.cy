-- A borrow passed to an option parameter (`&m.*` for `n ?&M`) is checked while the call runs.
type M:
    xs []str

global G ^M = ^M{xs: {'a'.repeat(30)}}

fn grow() -> int:
    G.xs = {'zz'}
    return 0

fn usem(n ?&M) -> int:
    if n |q|:
        s := &q.xs[0]
        k := grow()
        return s.len() + k
    return 0

m := G
print(usem(&m.*))

--cytest: panic
--panic: Cannot change `G.xs` while a call or a loop up the stack borrows `m.*`, which shares its memory, because the borrow would point to freed memory. Change it after that call or loop ends.
--
--[trace]
--@MainPath():8:5 grow:
--    G.xs = {'zz'}
--    ^
--@MainPath():14:14 usem:
--        k := grow()
--             ^
--@MainPath():19:7 main:
--print(usem(&m.*))
--      ^
