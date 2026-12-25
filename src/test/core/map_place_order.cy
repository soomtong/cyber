use t 'test'

-- The place of `m[k]` is found after the arguments of a call on it and after the right side of `m[k] += v`: an
-- argument or the right side can insert into the map and move its values.
fn ins(m &&Map[str, int]) -> int:
    for 0..100 |i|:
        m['k%{i}'] = i
    return 1

m := Map[str, int]{a: 1}
m['a'] += ins(&&m)
t.eq(2, m['a'])

fn ins2(m &&Map[str, []int]) -> int:
    for 0..100 |i|:
        m['k%{i}'] = {i}
    return 7

lists := Map[str, []int]{a: {1}}
lists['a'].append(ins2(&&lists))
t.eq_slice({1, 7}, lists['a'])

-- The key is still evaluated before the arguments.
var order []str = {}
fn key(order &&[]str) -> str:
    order.* += 'key'
    return 'a'
fn val(order &&[]str) -> int:
    order.* += 'val'
    return 2
lists[key(&&order)].append(val(&&order))
t.eq_slice({'key', 'val'}, order)
t.eq_slice({1, 7, 2}, lists['a'])

-- A global map and a global list.
global G Map[str, []int] = {}
global N Map[str, int] = {}
global A Array[[]int] = {{1}}

fn grow() -> int:
    for 0..100 |i|:
        G['k%{i}'] = {i}
        N['k%{i}'] = i
        A << {i}
    return 7

G['a'] = {1}
G['a'].append(grow())
t.eq_slice({1, 7}, G['a'])
N['a'] = 1
N['a'] += grow()
t.eq(8, N['a'])
A[0].append(grow())
t.eq_slice({1, 7}, A[0])

fn in_fn():
    G['b'] = {}
    G['b'].append(grow())
    t.eq_slice({7}, G['b'])
in_fn()

--cytest: pass
