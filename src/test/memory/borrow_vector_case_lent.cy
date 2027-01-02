use t 'test'

-- What a `scope` function lent a vector of case elements may do without a panic (N-367):
-- - a span of the elements that it returns can reorder them, since a borrow through the span is marked where it is
--   taken
-- - a callee that gets the vector exclusively through the result can reorder it
-- - a vector of structs that hold lists is no vector of cases: the private option of a list is not a payload
type C2 enum:
    case s str
    case n int

fn sp(scope a &&[2]C2) -> scope [&]C2:
    return a[..]

fn idx(scope a &&[2]C2) -> scope &&[2]C2:
    return a

fn rev(a &&[2]C2):
    a.reverse()

type E:
    items []int

fn first(scope es &[2]E) -> scope &E:
    return &es[0]

fn spans():
    var arr [2]C2 = {C2.s('abc' + 'def'), C2.n(4096)}
    s := sp(&&arr)
    s.reverse()
    t.eq(arr[1].!s, 'abcdef')

fn exclusive():
    var arr [2]C2 = {C2.s('abc' + 'def'), C2.n(4096)}
    rev(idx(&&arr))
    t.eq(arr[1].!s, 'abcdef')

fn lists():
    var es [2]E = {E{items: {1}}, E{items: {2, 3}}}
    e := first(&es)
    t.eq(e.items.len(), 1)
    t.eq(e.items[0], 1)
    es[1].items = {}
    t.eq(es[1].items.len(), 0)

spans()
exclusive()
lists()

--cytest: pass
