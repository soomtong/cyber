-- A borrow through a reference that a lambda captured is recorded to the end of its block.
type H:
    xs []int

fn f(n ^H, m ^H) -> int:
    g := fn() -> int:
        r := &n.xs[0]
        for 0..100 |i|:
            m.xs << i
        return r.*
    return g()

h := ^H{xs: {7, 8}}
print(f(h, h))

--cytest: panic
--panic: Cannot change `m.xs` while a local borrows `n.xs[0]`, which shares its memory, because the borrow would point to freed memory. Change it after the last use of that local.
--
--[trace]
--@MainPath():9:13 lambda:
--            m.xs << i
--            ^
--@MainPath():11:12 f:
--    return g()
--           ^
--@MainPath():14:7 main:
--print(f(h, h))
--      ^
