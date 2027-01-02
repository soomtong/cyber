use t 'test'

-- A `scope` call whose argument is what another `scope` call returns at an element of a list (`it0(h.e0())`) is lent
-- the lists inside that element, which no call marks, and a local still keeps its result (N-330). A span of such a
-- list kept as it is (`spanit(h.e0())`) is checked, since its owner is the element itself. The local marks what the
-- borrow or the span that it keeps points to (`holdScopeResult`, N-343), so it keeps them.
type It:
    ns []int
type E:
    items []It
type H:
    es []E
fn mk(n int) -> It:
    return It{ns: {n, n + 1}}
fn (scope &H) e0() -> scope &E:
    return &self.es[0]
fn spanit(scope e &E) -> scope [&]It:
    return e.items.span()
fn it0(scope e &E) -> scope &It:
    return &e.items[0]
fn main():
    h := H{es: {E{items: {mk(5)}}}}
    s := spanit(h.e0())
    t.eq(s[0].ns[0], 5)
    t.eq(it0(h.e0()).ns[0], 5)
    v := &it0(h.e0()).ns[0]
    t.eq(v.*, 5)

--cytest: pass
