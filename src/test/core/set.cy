use t 'test'

-- Set[T]: distinct values.
s := Set[str]{'a', 'b', 'a'}
t.eq(2, s.size())
s.add('c')
s.add('a')
t.eq(3, s.size())
t.eq(true, s.contains('c'))
t.eq(false, s.contains('z'))
s.remove('b')
t.eq(false, s.try_remove('b'))
t.eq(true, s.try_remove('c'))
t.eq(true, s == Set[str]{'a'})
t.eq(false, s == Set[str]{'a', 'b'})

-- for, to_slice() and the text.
nums := Set[int]{3, 1, 2}
var got []int = {}
for nums |n|:
    got += n
got.sort()
t.eq_slice([]int{1, 2, 3}, got)
t.eq(3, nums.to_slice().len())
one := Set[str]{'x'}
t.eq("{'x'}", str(one))
t.eq('{7}', '%{Set[int]{7}}')
t.eq('{}', str(Set[int]{}))
nums.clear()
t.eq(0, nums.size())

-- Struct values, as map keys.
type P(x int, y int)
ps := Set[P]{P{1, 2}}
ps.add(P{1, 2})
t.eq(1, ps.size())
t.eq(true, ps.contains(P{1, 2}))

-- A set in a struct, and passed by borrow.
type Seen:
    names Set[str]
fn mark(seen &&Seen, name str) -> bool:
    if seen.names.contains(name):
        return false
    seen.names.add(name)
    return true
seen := Seen{names: {}}
t.eq(true, mark(&&seen, 'x'))
t.eq(false, mark(&&seen, 'x'))

-- Set algebra: new sets; the operands stay as they were.
abc := Set[str]{'a', 'b', 'c'}
bcd := Set[str]{'b', 'c', 'd'}
t.eq(Set[str]{'a', 'b', 'c', 'd'}, abc.union(&bcd))
t.eq(Set[str]{'b', 'c'}, abc.intersection(&bcd))
t.eq(Set[str]{'a'}, abc.difference(&bcd))
t.eq(Set[str]{'a', 'd'}, abc.symmetric_difference(&bcd))
t.eq(3, abc.size())
var none_s Set[str] = {}
t.eq(true, none_s.is_subset(&abc))
t.eq(true, Set[str]{'b', 'c'}.is_subset(&abc))
t.eq(false, abc.is_subset(&bcd))
t.eq(true, abc.is_superset(&Set[str]{'a'}))
t.eq(false, abc.is_disjoint(&bcd))
t.eq(true, abc.is_disjoint(&Set[str]{'x', 'y'}))
t.eq(Set[int]{1, 2, 3}, Set[int]{1, 2}.union(&Set[int]{2, 3}))
t.eq(0, Set[int]{1}.intersection(&Set[int]{2}).size())

--cytest: pass
