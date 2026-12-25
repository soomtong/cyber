-- A local borrows an element of an inner list through a computed index of the outer one. A change through a copy of
-- the outer list checks the inner list, which the local marks too (N-222).
type It:
    s str

xs := [][]It{{It{s: 'a'.concat('!')}}}
ys := xs
k := 0
o := &ys[k + 0][0]
fn put(a &&It):
    a.* = It{s: 'ne'.concat('w')}
put(&&xs[0][0])
print(o.s)

--cytest: panic
--panic: Cannot change `xs[0][0]` while a local borrows `ys[k + 0][0]`, which shares its memory, because the borrow would point to freed memory. Change it after the last use of that local.
--
--[trace]
--@MainPath():12:5 main:
--put(&&xs[0][0])
--    ^
