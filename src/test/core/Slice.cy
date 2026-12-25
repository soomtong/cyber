use t 'test'

-- Omits last comma for multiline initializer.
a := []int{
    1,
    2,
}
t.eq(a.len(), 2)

-- Construct slice.
ta := []int{1, 2, 3}
t.eq_type([]int, type.of(ta))
t.eq(ta.len(), 3)

-- To target type.
ta = {2, 3, 4}

-- Index access.
ta = {1, 2, 3}
t.eq(ta[0], 1)
t.eq(ta[1], 2)
t.eq(ta[2], 3)

--| Slice operator.
-- Start to end index slice.
a = {1, 2, 3, 4, 5}
t.eq_slice(a[1..4], {2, 3, 4})
-- Start index to end of slice.
t.eq_slice(a[3..], {4, 5})
-- Start of slice to end index.
t.eq_slice(a[0..3], {1, 2, 3})

--| Slice of managed elements.
a2 := []^int{^1, ^2, ^3}
a2_view := a2[0..1]
t.eq(1, a2_view[0].*)

-- Set index
a = {}
a.size_up(3, 0)
a[2] = 3
t.eq(a[2], 3)

-- +, append()
a = {}
a = a + 1
t.eq(a.len(), 1)
t.eq(a[0], 1)

-- +, append([]T)
a = {1, 2, 3}
a = a + {4, 5, 6}
t.eq_slice([]int{1, 2, 3, 4, 5, 6}, a)

-- insert() in empty
a = {}
a.insert(0, 1)
t.eq(a[0], 1)

-- insert() at start
a.insert(0, 2)
t.eq(2, a.len())
t.eq_slice([]int{2, 1}, a)

-- insert() at end
a.insert(2, 3)
t.eq_slice([]int{2, 1, 3}, a)

-- insert() in middle
a.insert(1, 4)
t.eq_slice([]int{2, 4, 1, 3}, a)

-- TODO: insert() at index out of bounds.

-- -- join()
-- t.eq([]int{}.join(','), '')
-- t.eq({1}.join(','), '1')
-- t.eq({1, 2, 3}.join(','), '1,2,3')
-- t.eq({1, 2, 3}.join(',').is_ascii(), true)
-- t.eq({1, 2, 3}.join('🦊'), '1🦊2🦊3')
-- t.eq({1, 2, 3}.join('🦊').is_ascii(), false)

-- len()
a = {1, 2, 3, 4}
t.eq(4, a.len())

-- remove()
a = {1, 2, 3}
a.remove(1)
t.eq(2, a.len())
t.eq(1, a[0])
t.eq(3, a[1])

-- remove() first item.
a = {1, 2, 3}
a.remove(0)
t.eq(2, a.len())
t.eq(2, a[0])
t.eq(3, a[1])

-- remove() last item.
a = {1, 2, 3}
a.remove(2)
t.eq(2, a.len())
t.eq(1, a[0])
t.eq(2, a[1])

-- TODO: remove() out of bounds.

-- remove() rc item.
a2 = {^1, ^2, ^3}
a2.remove(1)
t.eq(2, a2.len())
t.eq(1, a2[0].*)
t.eq(3, a2[1].*)

-- size_up/size_down()
a = {1, 2, 3}
a.size_up(4, 0)
t.eq(4, a.len())
t.eq(0, a[3])
a.size_down(2)
t.eq(2, a.len())
t.eq(2, a[1])

-- sort()
a = {3, 1, 2}
a.sort(|a, b| a < b)
t.eq_slice([]int{1, 2, 3}, a)
a2 = { ^3, ^1, ^2 }
a2.sort(|a, b| a.* < b.*)
t.eq(1, a2[0].*)
t.eq(2, a2[1].*)
t.eq(3, a2[2].*)

-- sort() without a function sorts with `<`.
a = {3, 1, 2}
a.sort()
t.eq_slice([]int{1, 2, 3}, a)
names := []str{'web', 'app', 'db'}
names.sort()
t.eq_slice([]str{'app', 'db', 'web'}, names)

-- A closure that captures `^T` or `&T` can be passed to `sort`.
counts := Map[str, int]{app: 7, db: 8, web: 23}
counts_b := &counts
by_count := counts.keys()
by_count.sort(|x, y| counts_b[x] > counts_b[y])
t.eq_slice([]str{'web', 'db', 'app'}, by_count)
scale := ^2
mod_sorted := []int{3, 1, 2}
mod_sorted.sort(|x, y| x % scale.* < y % scale.*)
t.eq_slice([]int{2, 3, 1}, mod_sorted)

-- Iteration.
a = {1, 2, 3, 4, 5}
sum := 0
for a |it|:
    sum += it
t.eq(15, sum)

-- Pair iteration.
a = {10, 20, 30}
sum = 0
idxSum := 0
for a |idx, it|:
    sum += it
    idxSum += idx
t.eq(60, sum)
t.eq(3, idxSum)

-- Nested iteration.
a = {1, 2, 3}
res := 0
for a |n|:
    innerSum := 0
    for a |m|:
        innerSum += m
    res += n * innerSum
t.eq(36, res)

-- Nested pair iteration.
a = {1, 2, 3}
res = 0
idxRes := 0
for a |i, n|:
    innerSum := 0
    idxSum = 0
    for a |j, m|:
        innerSum += m
        idxSum += j
    res += n * innerSum
    idxRes += i * idxSum 
t.eq(36, res)
t.eq(9, idxRes)

-- `@init` with primitive.
a = []int(10, 123)
t.eq(10, a.len())
for 0..10 |i|:
    t.eq(123, a[i])

-- `@init` with ref.
a3 := []^int(2, ^1)
t.eq(2, a3.len())
t.eq(true, a3[0] == a3[1])

-- Growing array destructs managed elements.
grow_arr := []str{}
for 0..100 |i|:
    grow_arr = grow_arr + str(i)

-- index() and contains() on a slice and a sub-slice.
idx_arr := []int{3, 1, 2}
t.eq(1, idx_arr.index(1).?)
t.eq(true, idx_arr.index(9) == none)
t.eq(true, idx_arr.contains(2))
t.eq(false, idx_arr.contains(9))
t.eq(0, idx_arr[2..].index(2).?)
idx_strs := []str{'a', 'bb', 'ccc'}
t.eq(2, idx_strs.index('ccc').?)
t.eq(true, idx_strs.index('d') == none)

-- A slice without a start begins at 0.
open_n := 3
open_s := []int{1, 2, 3, 4, 5}
t.eq(open_s[..open_n].len(), 3)
t.eq(open_s[..open_n - 1].len(), 2)
t.eq(open_s[..open_n-1][1], 2)
t.eq(open_s[..0].len(), 0)
t.eq(open_s[..open_s.len()].len(), 5)
t.eq(open_s[..open_n][..2][..1][0], 1)
t.eq(Array[int]{1, 2, 3}[..2].len(), 2)
t.eq('abcxyz'[..3], 'abc')
-- The partial vector type is not a range.
open_v := [..4]int{1, 2}
t.eq(open_v.len(), 2)

-- join()
t.eq([]int{}.join(','), '')
t.eq([]int{1}.join(','), '1')
t.eq([]int{1, 2, 3}.join(','), '1,2,3')
t.eq([]int{1, 2, 3}.join('🦊'), '1🦊2🦊3')
t.eq([]str{'한글', 'x'}.join(' · '), '한글 · x')

-- An inclusive end: `a[i..=j]` is `a[i..j+1]`.
incl := []int{1, 2, 3, 4, 5}
t.eq(incl[1..=2].len(), 2)
t.eq(incl[1..=2][0], 2)
t.eq(incl[1..=2][1], 3)
t.eq(incl[4..=4][0], 5)
t.eq(incl[0..=4].len(), 5)
t.eq(Array[int]{1, 2, 3}[0..=1].len(), 2)
t.eq('abcxyz'[1..=2], 'bc')

-- A list literal without a target type is a `[]T` of its first element.
inferred := {'a', 'b'}
inferred += 'c'
t.eq(inferred.len(), 3)
t.eq(type.name(type.of(inferred)), '[]str')
t.eq(inferred[2], 'c')
inferred_sum := 0
for {1, 2, 3} |n|:
    inferred_sum += n
t.eq(inferred_sum, 6)

-- Range values: `a..=b` holds `b + 1` as its exclusive end.
r_incl := 0..=3
t.eq(r_incl.start, 0)
t.eq(r_incl.end, 4)
r_excl := 0..3
t.eq(r_excl.end, 3)

-- reverse()
rv := []int{1, 2, 3, 4}
rv.reverse()
t.eq_slice([]int{4, 3, 2, 1}, rv)
rv_odd := []str{'a', 'b', 'c'}
rv_odd.reverse()
t.eq_slice([]str{'c', 'b', 'a'}, rv_odd)
rv_empty := []int{}
rv_empty.reverse()
t.eq(rv_empty.len(), 0)

-- join() of a span and of a fixed array through a span.
const Words = [_]str{'a', 'b', 'c'}
t.eq('a, b, c', Words[..].join(', '))
join_xs := []int{4, 5, 6}
t.eq('5+6', join_xs[1..].join('+'))
t.eq('', join_xs[0..0].join('+'))

--cytest: pass