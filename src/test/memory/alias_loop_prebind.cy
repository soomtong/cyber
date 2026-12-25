use test

-- A borrow of the iterable that is taken before the loop is checked until the last use of the local that keeps an
-- element of it (N-57).
p := ^[]str{'a%{1}', 'bb%{2}'}
q := p

l := &p.*
var best ?&str = none
for l |&x|:
    if x.len() > 2:
        best = x
test.eq(best.?.*, 'bb2')
q.* = {}
test.eq(p.len(), 0)

-- A borrow that stays in the loop, and a copy.
q.* = []str{'c%{3}', 'd%{4}'}
var last str = ''
for p.* |&x|:
    y := x
    var z ?&str = none
    z = y
    last = z.?.*
q.* = {}
test.eq(last, 'd4')

-- A `&self` list: the caller holds the borrow.
type B:
    xs []str
fn (scope &B) longest() -> scope &str:
    res := &self.xs[0]
    for self.xs |&x|:
        if x.len() > 2:
            res = x
    return res
b := ^B{xs: {'a%{1}', 'bb%{2}'}}
test.eq(b.longest().*, 'bb2')
--cytest: pass
