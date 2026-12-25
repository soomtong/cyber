use test

-- `sort_by_key(key)` sorts by the key of each element. The sort is stable and `key` is called once for an element.

type C struct:
    name str
    n    int

type R struct:
    with NoCopy
    id  int
    tag int

fn by_n(c C) -> int:
    return c.n

fn names(cs []C) -> str:
    res := ''
    for cs |c|:
        res += c.name
    return res

-- A slice, with an `int` key. Equal keys keep their order.
cs := []C{C{name: 'b', n: 2}, C{name: 'a', n: 1}, C{name: 'c', n: 2}, C{name: 'd', n: 0}}
cs.sort_by_key(|c| c.n)
test.eq('dabc', names(cs))

-- A `str` key.
cs.sort_by_key(|c| c.name)
test.eq('abcd', names(cs))

-- Descending order: a negated key, or `reverse()`.
cs.sort_by_key(|c| -c.n)
test.eq('bcad', names(cs))
cs.sort_by_key(|c| c.n)
cs.reverse()
test.eq('cbad', names(cs))

-- A named function.
cs.sort_by_key(by_n)
test.eq('dacb', names(cs))

-- A `float` key.
fs := []float{2.5, -1.0, 0.5}
fs.sort_by_key(|x| x * x)
test.eq_slice([]float{0.5, -1.0, 2.5}, fs)

-- The key function is called once for each element.
calls := ^0
xs := []int{5, 3, 9, 1, 7}
count_key := fn(x int) -> int:
    calls.* += 1
    return -x
xs.sort_by_key(count_key)
test.eq_slice([]int{9, 7, 5, 3, 1}, xs)
test.eq(5, calls.*)

-- A captured map gives the key.
weights := ^Map[str, int]{}
weights.*['web'] = 3
weights.*['db'] = 1
weights.*['app'] = 2
keys := []str{'web', 'db', 'app'}
keys.sort_by_key(|k| weights[k])
test.eq_slice([]str{'db', 'app', 'web'}, keys)

-- An empty slice and one element.
e := []int{}
e.sort_by_key(|x| x)
test.eq(0, e.len())
one := []int{4}
one.sort_by_key(|x| x)
test.eq_slice([]int{4}, one)

-- A span of a vector.
v := [3]int{3, 1, 2}
v[..].sort_by_key(|x| x)
test.eq(1, v[0])
test.eq(3, v[2])

-- An `Array`.
arr := Array[int]{5, 3, 9}
arr.sort_by_key(|x| x % 5)
test.eq(5, arr[0])
test.eq(3, arr[1])
test.eq(9, arr[2])

-- Elements that can not be copied: the key function receives a borrow.
rs := Array[R]{R{id: 2, tag: 0}, R{id: 1, tag: 1}, R{id: 3, tag: 2}, R{id: 1, tag: 3}}
rs.sort_by_key(|r| r.id)
tags := []int{}
for rs |&r|:
    tags += r.tag
test.eq_slice([]int{1, 3, 0, 2}, tags)

--cytest: pass
