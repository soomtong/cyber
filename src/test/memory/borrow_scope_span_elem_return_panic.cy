-- An element of a span that another `scope` call returns of a list that the call lends (`&self.all()[0]` of
-- `self.es.span()`) is in that list, not in a list inside an element. A local keeps it, and the list is marked (N-341).
-- A list inside that element (`&self.e0().items.span()[0]`) is still refused where it is kept.
type It:
    ns []int
fn mk(n int) -> It:
    return It{ns: {n, n + 1, n + 2, n + 3, n + 4, n + 5, n + 6, n + 7}}
type H:
    es []It
fn (scope &H) all() -> scope [&]It:
    return self.es.span()
fn (scope &H) g() -> scope &It:
    return &self.all()[0]
fn (scope &H) gn() -> scope &int:
    return &self.all()[0].ns[0]
fn main():
    h := H{es: {mk(1), mk(2)}}
    n := h.gn()
    print(n.*)
    w := h.g()
    print(w.ns[0])
    t := h.es
    t[0] = mk(100)
    print(w.ns[0])

--cytest: panic
--panic: Cannot change `t[0]` while a local borrows `h`, which shares its memory, because the borrow would point to freed memory. Change it after the last use of that local.
--
--[trace]
--@MainPath():23:5 main:
--    t[0] = mk(100)
--    ^
--@MainPath(): main
