use t 'test'

-- `xs[i] op= y` calls the `op=` method of the element type, so a slice element appends in place.
rows := [][]int(3, {})
for 0..9 |i|:
    rows[i % 3] += i
t.eq({0, 3, 6}, rows[0])
t.eq({2, 5, 8}, rows[2])
rows[1] += {10, 11}
t.eq({1, 4, 7, 10, 11}, rows[1])
-- An element appended to itself.
rows[0] += rows[0]
t.eq({0, 3, 6, 0, 3, 6}, rows[0])

-- A field, a map value, and an index with a call that runs once.
type Groups:
    names [][]str
g := Groups{names: [][]str(2, {})}
g.names[1] += 'a'
g.names[1] += {'b', 'c'}
t.eq({'a', 'b', 'c'}, g.names[1])
m := Map[str, []int]{}
m['k'] = {}
m['k'] += 1
m['k'] += 2
t.eq({1, 2}, m['k'])
calls := 0
fn pick(n &int) -> int:
    n.* += 1
    return 0
rows[pick(&calls)] += 99
t.eq(1, calls)
t.eq(99, rows[0][rows[0].len() - 1])

-- An `@index` that gives a copy: the element is read, appended to and written back with `@set_index`.
store := ^ArrayStore[[]int]{}
store.append({})
store[0] += 1
store[0] += 2
t.eq({1, 2}, store[0])

-- Elements without an `op=` method are read, changed and written back as before.
nums := []int{1, 2}
nums[0] += nums[1]
t.eq({3, 2}, nums)
strs := []str{'a', 'b'}
strs[0] += strs[1]
t.eq({'ab', 'b'}, strs)

--cytest: pass
