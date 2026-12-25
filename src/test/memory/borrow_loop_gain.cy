-- A local declared before a loop can get a borrow of another owner in the loop when the loop names it nowhere else:
-- the next iteration does not read it, and after the loop it borrows both owners (N-46).
s1 := []str{'a'.repeat(30)}
s2 := []str{'b'.repeat(30)}
var t &str = &s1[0]
for 0..2 |i|:
    if i == 1:
        t = &s2[0]
print(t.*)

-- A borrow of the same owner is no new borrow.
xs := []str{'a'.repeat(3), 'bbbbbb', 'cc'}
var best &str = &xs[0]
for xs |&x|:
    if x.len() > best.len():
        best = x
print(best.*)

-- A name in a comment, in a string or as a field of a literal is no use of the local, and the iterable of the loop
-- can not change in it.
type P:
    hit int

ys := []str{'q', 'rr'}
var hit &str = &xs[0]
for ys |&y|:
    -- remember hit
    p := P{hit: 1}
    if y.len() > p.hit:
        hit = y
        print('found hit')
print(hit.*)

--cytest: pass
