use t 'test'

-- A `scope` function that returns an element of a list inside an element of a list of its argument
-- (`&self.es[0].items[0]`), also through another method that returns it, is called with only the outer list marked.
-- A local keeps what it returns, since the statement marks the element that the borrow points to (`holdScopeResult`,
-- N-343).
type It:
    ns []int
type E:
    items []It
type H:
    es []E
    its []It
fn mk(n int) -> It:
    return It{ns: {n, n + 1}}
fn (scope &H) fst() -> scope &It:
    return &self.es[0].items[0]
fn (scope &H) via() -> scope &It:
    return self.fst()
fn (scope &H) own() -> scope &It:
    return &self.its[0]
fn main():
    h := H{es: {E{items: {mk(5)}}}, its: {mk(1)}}
    t.eq(h.fst().ns[0], 5)
    o := h.own()
    t.eq(o.ns[0], 1)
    v := h.via()
    t.eq(v.ns[0], 5)

--cytest: pass
