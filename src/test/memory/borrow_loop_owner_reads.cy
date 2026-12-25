use t 'test'

-- A loop that names the `scope` or `&self` owner that its list borrows, or the capture of a loop around it, can
-- still give a local declared before it a borrow (0.5.11 review).
type It:
    name str
    tags []str

type P:
    name str
    items []It

fn (&P) same_runs() -> int:
    var last ?&It = none
    k := 0
    for self.items |&it|:
        if last |l|:
            if l.name == it.name:
                k += 1
        last = it
    return k

fn (scope &P) longest_name() -> scope &str:
    var best &str = &self.name
    for self.items |&it|:
        if it.name.len() > best.len():
            best = &it.name
    return best

fn longest(scope xs &[]str) -> scope ?&str:
    var best ?&str = none
    for xs.* |&x|:
        if best |b|:
            if x.len() > b.len():
                best = x
        else:
            best = x
    return best

p := P{name: 'p', items: {It{name: 'a', tags: {'x', 'yyy'}}, It{name: 'a', tags: {'z'.repeat(20)}}}}
t.eq(p.same_runs(), 1)
t.eq(p.longest_name().*, 'p')
ws := []str{'a', 'bbb', 'cc'}
t.eq(longest(&ws).?.*, 'bbb')

var best &str = &p.items[0].name
for p.items |&it|:
    for it.tags |&tag|:
        if tag.len() > best.len():
            best = tag
t.eq(best.*, 'z'.repeat(20))

--cytest: pass
