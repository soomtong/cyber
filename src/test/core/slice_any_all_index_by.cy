use test

-- `any`, `all` and `index_by` test a predicate and stop at the first element that decides the result.
xs := []int{3, 1, 4, 1, 5}
test.eq(true, xs.any(|x| x > 4))
test.eq(false, xs.any(|x| x > 5))
test.eq(true, xs.all(|x| x > 0))
test.eq(false, xs.all(|x| x > 1))
test.eq(2, xs.index_by(|x| x > 3).?)
test.eq(true, xs.index_by(|x| x > 5) == none)

-- An empty list: no element matches, and every element does.
test.eq(false, []int{}.any(|x| x > 0))
test.eq(true, []int{}.all(|x| x > 0))
test.eq(true, []int{}.index_by(|x| x > 0) == none)

-- The search stops at the match: `10 / 0` after it would panic.
test.eq(true, []int{2, 0}.any(|x| 10 / x == 5))
test.eq(false, []int{0, 2}.all(|x| x > 0 and 10 / x > 0))
test.eq(0, []int{2, 0}.index_by(|x| 10 / x == 5).?)

-- A span, a read-only span and an `Array`.
sp := xs[2..]
test.eq(true, sp.any(|x| x == 5))
test.eq(1, sp.index_by(|x| x == 1).?)
s := 'hello'
cs := s.span()
test.eq(true, cs.all(|b| b >= 'a'))
test.eq(2, cs.index_by(|b| b == 'l').?)
arr := Array[int]{7, 8}
test.eq(true, arr.all(|x| x > 6))
test.eq(1, arr.index_by(|x| x > 7).?)

-- Elements that are not copied out are passed by borrow.
nested := Array[Array[int]]{Array[int]{1}, Array[int]{}}
test.eq(1, nested.index_by(|a| a.len() == 0).?)
test.eq(true, nested.any(|a| a.len() > 0))
test.eq(false, nested.all(|a| a.len() > 0))

words := []str{'a', 'bb', 'ccc'}
test.eq(2, words.index_by(|w| w.starts_with('c')).?)

-- A read-only span of elements that cannot be copied passes them by borrow too, as `count` does.
fn has_one(a [&const]Array[int]) -> bool:
    return a.any(|x| x.len() == 1)
test.eq(true, has_one(nested[..]))
fn empties(a [&const]Array[int]) -> int:
    return a.count(|x| x.len() == 0)
test.eq(1, empties(nested[..]))

-- A predicate that reads a local, and lists behind a borrow or a reference.
limit := 2
test.eq(1, words.index_by(|w| w.len() == limit).?)
fn find_long(ws &[]str) -> ?int:
    return ws.index_by(|w| w.len() > 2)
test.eq(2, find_long(&words).?)
fn all_short(ws &&[]str) -> bool:
    return ws.all(|w| w.len() < 4)
test.eq(true, all_short(&&words))
ref := ^Array[int]{1, 2, 3}
test.eq(true, ref.any(|x| x == 3))

-- Elements with managed fields.
type Item:
    name str
    tags []str
items := []Item{Item{name: 'a', tags: {}}, Item{name: 'b', tags: {'x'}}}
test.eq(1, items.index_by(|it| it.tags.len() > 0).?)
test.eq(false, items.all(|it| it.tags.len() > 0))

--cytest: pass
