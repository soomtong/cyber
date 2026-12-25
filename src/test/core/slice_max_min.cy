use test

-- `max` · `min` · `max_by_key` · `min_by_key` return the first of equal elements, `none` when empty.

xs := []int{3, 1, 4, 1, 5, 9, 2, 6, 9}
test.eq(9, xs.max().?)
test.eq(1, xs.min().?)
test.eq(true, []int{}.max() == none)
test.eq(true, []int{}.min() == none)
test.eq(5, xs.index(xs.max().?).?)

type P:
    name str
    n    int

ps := []P{{name: 'a', n: 2}, {name: 'b', n: 5}, {name: 'c', n: 5}, {name: 'd', n: 2}}
test.eq('b', ps.max_by_key(|p| p.n).?.name)
test.eq('a', ps.min_by_key(|p| p.n).?.name)
test.eq(true, []P{}.max_by_key(|p| p.n) == none)

words := []str{'kiwi', 'fig', 'banana', 'plum'}
longest := words.max_by_key(|w| w.len()).?
test.eq('banana', longest)
test.eq('fig', words.min_by_key(|w| w.len()).?)
test.eq('plum', words.max().?)
test.eq('banana', words.min().?)

-- Spans and arrays.
test.eq(5, xs[..5].max().?)
test.eq(4, xs.span().max_by_key(|x| x % 5).?)
arr := Array[float]{1.5, -2.0, 0.5}
test.eq(1.5, arr.max().?)
test.eq(-2.0, arr.min().?)
test.eq(-2.0, arr.max_by_key(|x| -x).?)
test.eq(1.5, arr.min_by_key(|x| -x).?)

--cytest: pass
