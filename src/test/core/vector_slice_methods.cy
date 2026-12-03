use test

-- A vector has the methods that read a slice, without `[..]`.
const Functions = [_]str{'sin', 'cos', 'ln'}
test.eq(Functions.contains('cos'), true)
test.eq(Functions.contains('tan'), false)
test.eq(Functions.index('ln').?, 2)
test.eq(Functions.index('tan'), none)
test.eq(Functions.join(', '), 'sin, cos, ln')
test.eq(Functions.last(), 'ln')

nums := [_]int{5, 2, 9, 1}
test.eq(nums.max().?, 9)
test.eq(nums.min().?, 1)
test.eq(nums.join('-'), '5-2-9-1')

words := [_]str{'ccc', 'a', 'bb'}
test.eq(words.max_by_key(|w| w.len()).?, 'ccc')
test.eq(words.min_by_key(|w| w.len()).?, 'a')

v := [_]int{3, 1, 2}
v.sort()
test.eq(v, [_]int{1, 2, 3})
v.reverse()
test.eq(v, [_]int{3, 2, 1})
v.sort(|a, b| a > b)
test.eq(v, [_]int{3, 2, 1})
w := [_]str{'bb', 'a', 'ccc'}
w.sort_by_key(|s| s.len())
test.eq(w.join(' '), 'a bb ccc')

-- A vector of `Array`s, which can not be copied, sorts by a borrowed key.
arrs := [2]Array[int]{Array[int]{1, 2, 3}, Array[int]{4}}
arrs.sort_by_key(|a| a.len())
test.eq(arrs[0].len(), 1)

-- `to_slice` copies the elements into a slice that grows.
const Fruits = [_]str{'pear', 'fig'}
fruits := Fruits.to_slice()
fruits += 'kiwi'
test.eq(fruits, {'pear', 'fig', 'kiwi'})
test.eq(Fruits.len(), 2)

--cytest: pass
