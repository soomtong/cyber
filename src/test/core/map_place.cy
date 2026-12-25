use t 'test'

-- `m[k]` is a place, as an element of a slice is: a method or an assignment through it changes the value in the map.
m := Map[str, []int]{a: {}}
m['a'].append(1)
m['a'] += 2
t.eq_slice({1, 2}, m['a'])

type Counter:
    n    int
    tags []str

fn (&&Counter) inc():
    self.n += 1

cs := Map[str, Counter]{c: Counter{n: 0, tags: {}}}
cs['c'].inc()
cs['c'].n += 5
cs['c'].tags.append('x'.concat('y'))
t.eq(6, cs['c'].n)
t.eq('xy', cs['c'].tags[0])

-- A read is a copy: changing it leaves the map alone.
copy := cs['c']
copy.n = 100
t.eq(6, cs['c'].n)

-- `m[k] += v` reads and writes the place, also for a managed value.
names := Map[int, str]{1: 'a'}
names[1] += 'b'.concat('c')
t.eq('abc', names[1])

-- `get_or_put` maps the key to the value when it is missing and returns the value in the map.
counts := Map[str, int]{}
for {'x', 'y', 'x'} |w|:
    counts.get_or_put(w, 0).* += 1
t.eq(2, counts['x'])
t.eq(1, counts['y'])

index := Map[str, []int]{}
for {'p', 'q', 'p'} |i, w|:
    index.get_or_put(w.concat(''), {}).append(i)
t.eq_slice({0, 2}, index['p'])
t.eq_slice({1}, index['q'])

-- A present key keeps its value: the default is dropped.
r := index.get_or_put('p', {9})
r.append(4)
t.eq_slice({0, 2, 4}, index['p'])

-- A global map changes in place in a function: assignment, `+=`, methods and `get_or_put`.
global G Map[str, int] = {}
global H Map[str, []str] = {}

fn add(k str):
    G[k] = 1
    G[k] += 1
    G.get_or_put('n', 0).* += 1
    H.get_or_put(k, {}).append(k.concat('!'))
    H[k].append('more'.concat(''))

add('a'.concat(''))
add('b'.concat(''))
t.eq(2, G['a'])
t.eq(2, G['n'])
G.remove('b')
t.eq(2, G.size())
t.eq_slice({'a!', 'more'}, H['a'])
H.clear()
t.eq(0, H.size())

-- `HashMap` has the same.
hm := HashMap[str, int, AutoHash[str], AutoEq[str]]{}
hm.get_or_put('k', 1).* += 1
hm['k'] += 1
t.eq(3, hm['k'])

--cytest: pass
