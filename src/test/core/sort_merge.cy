use test

-- `sort` and `sort_by_key` are a stable merge sort: many elements in O(n log n), runs longer than the insertion
-- runs of 16, and elements that are moved by their bytes keep their values.

type P struct:
    x   int
    tag int

type R struct:
    with NoCopy
    id  int
    tag int

fn is_sorted(xs []int) -> bool:
    for 1..xs.len() |i|:
        if xs[i] < xs[i-1]:
            return false
    return true

-- 20,000 elements in reverse order, the worst case of an insertion sort.
n := 20_000
var xs []int = {}
for 0..n |i|:
    xs += n - i
xs.sort()
test.eq(true, is_sorted(xs))
test.eq(1, xs[0])
test.eq(n, xs.last())

-- Lengths around the runs and the merges.
for {0, 1, 2, 15, 16, 17, 31, 32, 33, 100, 257} |len|:
    var ys []int = {}
    for 0..len |i|:
        ys += (i * 7919) % 101
    ys.sort(|a, b| a < b)
    test.eq(true, is_sorted(ys))
    test.eq(len, ys.len())

-- Stable: equal keys keep the order they had, across merged runs.
var ps []P = {}
for 0..1000 |i|:
    ps += P{x: (i * 37) % 10, tag: i}
ps.sort_by_key(|p| p.x)
for 1..ps.len() |i|:
    test.eq(true, ps[i-1].x < ps[i].x or (ps[i-1].x == ps[i].x and ps[i-1].tag < ps[i].tag))
ps.sort(|a, b| a.tag % 3 < b.tag % 3)
for 1..ps.len() |i|:
    a, b := ps[i-1], ps[i]
    test.eq(true, a.tag % 3 < b.tag % 3 or (a.tag % 3 == b.tag % 3 and (a.x < b.x or (a.x == b.x and a.tag < b.tag))))

-- Strings are moved, not copied: each one is still there once.
var names []str = {}
for 0..200 |i|:
    names += 'n' + ((i * 53) % 200).fmt()
names.sort_by_key(|s| s.len())
names.sort(|a, b| a.less(b))
test.eq('n0', names[0])
test.eq('n99', names.last())
test.eq(200, names.len())

-- An `Array` of elements that can not be copied.
rs := Array[R]{}
for 0..300 |i|:
    rs.append(R{id: (i * 101) % 300, tag: i % 4})
rs.sort(|a, b| a.id < b.id)
for 0..300 |i|:
    test.eq(i, rs[i].id)
rs.sort_by_key(|r| r.tag)
for 1..300 |i|:
    test.eq(true, rs[i-1].tag < rs[i].tag or (rs[i-1].tag == rs[i].tag and rs[i-1].id < rs[i].id))

--cytest: pass
