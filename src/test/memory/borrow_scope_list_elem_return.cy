use t 'test'

-- An element of a list that a `scope` call borrows inside an element (`&self.mid()[0]` of `&self.es[0].items`) is in
-- that inner list, so a local still keeps it. Only a span result is judged by its own summary (N-341, security
-- review). The local marks what the borrow or the span that it keeps points to (`holdScopeResult`, N-343), so it
-- keeps them.
type It:
    ns []int
fn mk(n int) -> It:
    return It{ns: {n, n + 1, n + 2, n + 3, n + 4, n + 5, n + 6, n + 7}}
type E:
    items []It
type H:
    es []E
fn (scope &H) mid() -> scope &[]It:
    return &self.es[0].items
fn (scope &H) g() -> scope &It:
    return &self.mid()[0]
fn main():
    h := H{es: {E{items: {mk(1)}}}}
    w := h.g()
    t.eq(w.ns[0], 1)

--cytest: pass
