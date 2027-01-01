-- An element of a list that a `scope` call borrows inside an element (`&self.mid()[0]` of `&self.es[0].items`) is in
-- that inner list, so a local cannot keep it. Only a span result is judged by its own summary (N-341, security review).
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
    print(w.ns[0])

--cytest: error
--CompileError: `h.g()` can borrow into a list inside an element of a list or a vector that `g` is lent, which the call does not mark, so the borrow cannot be checked while a local or a loop keeps it. Keep that inner list in a local first.
--
--@MainPath():17:10:
--    w := h.g()
--         ^~~~~
--
