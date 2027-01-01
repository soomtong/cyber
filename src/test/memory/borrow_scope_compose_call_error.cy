-- A `scope` call whose argument is what another `scope` call returns at an element of a list (`it0(h.e0())`) is lent
-- the lists inside that element, which no call marks, so a local cannot keep its result (N-330). A span of such a
-- list kept as it is (`spanit(h.e0())`) is checked, since its owner is the element itself.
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
    print(s[0].ns[0])
    print(it0(h.e0()).ns[0])
    v := &it0(h.e0()).ns[0]
    print(v.*)

--cytest: error
--CompileError: `it0(h.e0())` is lent a list inside an element that `e0` returns, which no call marks, so the borrow cannot be checked while a local or a loop keeps it. Keep what `e0` returns in a local first.
--
--@MainPath():23:11:
--    v := &it0(h.e0()).ns[0]
--          ^~~~~~~~~~~
--
