-- A local that borrows an element through computed indexes reads each index once, in the order of the program, and
-- lets other elements change.
type It:
    s str

fn mk(s str) -> It:
    return It{s: s.concat('!')}

fn put(a &&It):
    a.* = mk('new')

fn idx(n int) -> int:
    print('idx %{n}')
    return n

xs := [][]It{{mk('a'), mk('b')}, {mk('c')}}
ys := xs
o := &ys[idx(0)][idx(1)]
print(o.s)
put(&&xs[1][0])
print(o.s)
put(&&xs[0][0])
print(xs[0][0].s)
for 0..3 |i|:
    e := &ys[(i + 1) % 2][0]
    print(e.s)
k := 0
d := mk('d')
p := &d
if k == 0:
    p = &ys[k + 1][0]
print(p.s)
put(&&xs[0][1])
print(xs[0][1].s)

--cytest: pass
--idx 0
--idx 1
--b!
--b!
--new!
--new!
--new!
--new!
--new!
--new!
