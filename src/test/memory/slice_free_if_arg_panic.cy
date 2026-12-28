-- A list in a map value shares its buffers with `xs`. The `if` expression borrows an element through the map, and the
-- function replaces `xs[1]`, which frees that element. The call marks the shared argument, and the free checks the
-- marks (N-221).
type It:
    s str

fn mk(s str) -> It:
    return It{s: s.concat('!')}

fn show(o &It, p &&[]It):
    p.* = {}
    print(o.s)

m := Map[int, [][]It]{}
xs := [][]It{{mk('a')}, {mk('b')}}
m[1] = xs
d := mk('d')
c := true
show(if (c) &m[1][1][0] else &d, &&xs[1])

--cytest: panic
--panic: Cannot change `the elements of a list` while a call or a loop up the stack borrows `if (c) &m[1][1][0] else &d`, which shares its memory, because the borrow would point to freed memory. Change it after that call or loop ends.
--
--[trace]
--@MainPath():11:5 show:
--    p.* = {}
--    ^
--@MainPath():19:1 main:
--show(if (c) &m[1][1][0] else &d, &&xs[1])
--^
