use t 'test'

-- A `scope` function that borrows into what another `scope` call returns at an element of a list (`self.e0()`, an
-- element of `self.es`) reaches a list inside that element (`items`), which a call does not mark itself (N-330).
-- Through a field (`self.fe()`) the list is an outer one and the result is checked. The local marks what the borrow
-- points to (`holdScopeResult`, N-343), so it keeps it.
type It:
    ns []int
type E:
    items []It
type H:
    es []E
    e E
fn mk(n int) -> It:
    return It{ns: {n, n + 1}}
fn (scope &H) e0() -> scope &E:
    return &self.es[0]
fn (scope &H) fe() -> scope &E:
    return &self.e
fn (scope &H) viaField() -> scope &It:
    return &self.fe().items[0]
fn (scope &H) viaElem() -> scope &It:
    return &self.e0().items[0]
fn main():
    h := H{es: {E{items: {mk(5)}}}, e: E{items: {mk(7)}}}
    w := h.viaField()
    t.eq(w.ns[0], 7)
    v := h.viaElem()
    t.eq(v.ns[0], 5)

--cytest: pass
