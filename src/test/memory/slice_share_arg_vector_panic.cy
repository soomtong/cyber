-- An exclusive borrow of an element of a vector, whose index cannot be read again, is checked against the borrows of a
-- copy of the list that holds the vector (N-218).
type It:
    s str

type Row:
    v [2]It

fn put(a &&It, b &It):
    a.* = It{s: b.s.concat('!')}

xs := []Row{Row{v: {It{s: 'a'.concat('!')}, It{s: 'b'.concat('!')}}}}
ys := xs
other := []It{It{s: 'c'}}
idx := []int{1, 0}
k := 2
put(&&xs[0].v[idx[k % 2]], &other[0])
print(ys[0].v[1].s)
o := &ys[0].v[1]
put(&&xs[0].v[idx[k % 2]], &other[0])
print(o.s)

--cytest: panic
--panic: Cannot change `xs[0].v[idx[k % 2]]` while a local borrows `ys[0].v[1]`, which shares its memory, because the borrow would point to freed memory. Change it after the last use of that local.
--
--[trace]
--@MainPath():20:5 main:
--put(&&xs[0].v[idx[k % 2]], &other[0])
--    ^
