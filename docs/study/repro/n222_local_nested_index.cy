-- N-222: a local borrows an element of an inner list through a computed index of the outer one. Only the outer list is
-- marked, so a change through a copy whose indexes can be read checks the inner list and finds no mark.
-- Prints `new` in place of `a!`: the string that `o` points to was freed.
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
