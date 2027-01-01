-- An exclusive `scope` result in the payload of a list element (`&&self.es[0].?` of `es []?E`) keeps that list marked while
-- the call runs: a write of the element can change its case and free the payload (N-353, security review).
type It:
    ns []int
type E:
    items []It
type H:
    es []?E
global ge []?E = {}
fn mk(n int) -> It:
    return It{ns: {n, n + 1, n + 2, n + 3, n + 4, n + 5, n + 6, n + 7}}
fn (scope &&H) e0() -> scope &&E:
    return &&self.es[0].?
fn setE(r &&E):
    ge[0] = none
    junk := []It{mk(7777), mk(7777)}
    print(r.items[0].ns[0])
fn main():
    var t H = H{es: {E{items: {mk(1)}}}}
    ge = t.es
    setE(t.e0())

--cytest: panic
--panic: Cannot change `ge[0]` while a call or a loop up the stack borrows `t.e0()`, which shares its memory, because the borrow would point to freed memory. Change it after that call or loop ends.
--
--[trace]
--@MainPath():15:5 setE:
--    ge[0] = none
--    ^
--@MainPath():21:5 main:
--    setE(t.e0())
--    ^
--@MainPath(): main
