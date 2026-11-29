use test

-- `clone()` copies the elements of a slice into a buffer of its own. A plain copy shares the elements, so a write to
-- one is seen through the other; a write to a clone is not.
xs := []int{3, 1, 2}
shared := xs
cloned := xs.clone()
shared[0] = 9
test.eq(9, xs[0])
test.eq(3, cloned[0])
cloned.sort()
test.eq_slice({9, 1, 2}, xs)
test.eq_slice({1, 2, 3}, cloned)

-- Managed elements.
names := []str{'b', 'a'}
other := names.clone()
other[0] = 'z'
other += 'c'
test.eq_slice({'b', 'a'}, names)
test.eq_slice({'z', 'a', 'c'}, other)

-- A sub-slice clones only its elements.
part := xs[1..].clone()
part[0] = 7
test.eq_slice({7, 2}, part)
test.eq_slice({9, 1, 2}, xs)

-- An empty slice.
var empty []int = {}
none_left := empty.clone()
test.eq(0, none_left.len())

--cytest: pass
