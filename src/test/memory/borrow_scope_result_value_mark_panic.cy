-- A local that keeps an element of a list inside an element of the list that a `scope` method is lent (`v :=
-- h.via()`) marks that element, so a write of it through a copy of the inner list panics (N-343).
type It:
    ns []int
type E:
    items []It
type H:
    es []E
fn mk(n int) -> It:
    return It{ns: {n, n + 1}}
fn (scope &H) fst() -> scope &It:
    return &self.es[0].items[0]
fn (scope &H) via() -> scope &It:
    return self.fst()
fn main():
    h := H{es: {E{items: {mk(5)}}}}
    v := h.via()
    t := h.es[0].items
    t[0] = mk(9)
    print(v.ns[0])

--cytest: panic
--panic: Cannot change `t[0]` while a local borrows `h.via()`, which shares its memory, because the borrow would point to freed memory. Change it after the last use of that local.
--
--[trace]
--@MainPath():19:5 main:
--    t[0] = mk(9)
--    ^
--@MainPath(): main
