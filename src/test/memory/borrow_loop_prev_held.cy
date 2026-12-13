-- A local declared before a `for` loop can keep a borrow of the loop's element into the next iteration when the
-- loop's iterable borrows the owner for the whole loop and the loop names no other local that can hold a borrow
-- (`var prev ?&str = none; ...; prev = x`).
use t 'test'

fn pairs(xs []str) -> []str:
    var out []str = {}
    var prev ?&str = none
    for xs |&x|:
        if prev |p|:
            out = out + {'%{p.*}>%{x.*}'}
        prev = x
    return out

fn last_long(xs []str) -> int:
    var prev ?&str = none
    for xs |&x|:
        if x.len() > 1:
            prev = x
    if prev |p|:
        return p.len()
    return 0

fn last_of(scope xs &[]str) -> scope ?&str:
    var prev ?&str = none
    for xs.* |&x|:
        prev = x
    return prev

t.eq(pairs({'a', 'b', 'c'}), {'a>b', 'b>c'})
t.eq(last_long({'aa', 'b', 'ccc', 'd'}), 3)
xs := []str{'p', 'q'}
t.eq(last_of(&xs).?.*, 'q')
ys := []str{'y'.repeat(20)}
var p ?&str = none
for ys |&y|:
    p = y
t.eq(p.?.*, 'y'.repeat(20))

--cytest: pass
