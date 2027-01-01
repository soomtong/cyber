-- The inner list kept in a local first (`its := h.es[0].items`) is marked when a local borrows its element, so changing
-- the element through a copy panics (N-325).
type It:
    ns []int
type E:
    items []It
type H:
    es []E
fn mk(n int) -> It:
    return It{ns: {n, n + 1}}
fn main():
    h := H{es: {E{items: {mk(5)}}}}
    its := h.es[0].items
    v := &its[0].ns[0]
    print(v.*)
    t := h.es[0].items
    t[0] = mk(100)
    print(v.*)

--cytest: panic
--panic: Cannot change `t[0]` while a local borrows `its[0].ns[0]`, which shares its memory, because the borrow would point to freed memory. Change it after the last use of that local.
--
--[trace]
--@MainPath():17:5 main:
--    t[0] = mk(100)
--    ^
--@MainPath(): main
