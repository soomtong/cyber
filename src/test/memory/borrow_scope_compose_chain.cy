use test

-- The calls between a `scope` call and the one that returns an element of a list count too (`it0(id(h.e0()))`,
-- `self.e0().sub().items`), and so does an element of a vector (`&self.vs[0]`). A span of the element's own list
-- kept as it is (`spanit(id(h.e0()))`) is checked (N-330). The local marks what the borrow or the span that it keeps
-- points to (`holdScopeResult`, N-343), so it keeps them.
type It:
    ns []int
type F:
    items []It
type E:
    items []It
    f F
type H:
    es []E
    vs [2]E
fn mk(n int) -> It:
    return It{ns: {n, n + 1}}
fn mke(n int) -> E:
    return E{items: {mk(n)}, f: F{items: {mk(n + 1)}}}
fn (scope &H) e0() -> scope &E:
    return &self.es[0]
fn (scope &H) v0() -> scope &E:
    return &self.vs[0]
fn (scope &E) sub() -> scope &F:
    return &self.f
fn id(scope e &E) -> scope &E:
    return e
fn it0(scope e &E) -> scope &It:
    return &e.items[0]
fn spanit(scope e &E) -> scope [&]It:
    return e.items.span()
fn (scope &H) viaSub() -> scope [&]It:
    return self.e0().sub().items.span()
fn main():
    h := H{es: {mke(1)}, vs: {mke(3), mke(5)}}
    s := spanit(id(h.e0()))
    test.eq(s[0].ns[0], 1)
    t := h.viaSub()
    test.eq(t[0].ns[0], 2)
    v := it0(id(h.e0()))
    test.eq(v.ns[0], 1)

--cytest: pass
