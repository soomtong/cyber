use test

-- `first` · `last` panic when empty, `get(i)` gives `none` out of range, `count(pred)` counts matches.
xs := []int{3, 1, 4, 1, 5}
test.eq(3, xs.first())
test.eq(5, xs.last())
test.eq(4, xs.get(2).?)
test.eq(true, xs.get(5) == none)
test.eq(true, xs.get(-1) == none)
test.eq(3, xs.count(|x| x > 2))
test.eq(0, []int{}.count(|x| x > 0))
test.eq(true, []int{}.get(0) == none)

-- A span, a read-only span and an `Array`.
sp := xs[1..]
test.eq(1, sp.first())
test.eq(5, sp.last())
test.eq(true, sp.get(4) == none)
test.eq(2, sp.count(|x| x == 1))
s := 'hello'
cs := s.span()
test.eq(true, cs.first() == 'h')
test.eq(2, cs.count(|b| b == 'l'))
arr := Array[int]{7, 8}
test.eq(7, arr.first())
test.eq(8, arr.get(1).?)
test.eq(1, arr.count(|x| x > 7))

-- Elements that are not copied out are passed by borrow to `count`.
nested := Array[Array[int]]{Array[int]{1}, Array[int]{}}
test.eq(1, nested.count(|a| a.len() > 0))

words := []str{'a', 'bb', 'ccc'}
test.eq(2, words.count(|w| w.len() > 1))
test.eq('none', words.get(5) ?else 'none')

--cytest: pass
