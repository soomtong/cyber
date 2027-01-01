-- An exclusive argument under what a `scope` call returned (`setN(&&t.e0().items[0].ns[0])`) marks the element of
-- the outer list (N-354).
type It:
    ns []int
type E:
    items []It
type H:
    es []E
global gi []It = {}
fn mk(n int) -> It:
    return It{ns: {n, n + 1, n + 2, n + 3, n + 4, n + 5, n + 6, n + 7}}
fn (scope &&H) n0() -> scope &&int:
    return &&self.es[0].items[0].ns[0]
fn (scope &&H) e0() -> scope &&E:
    return &&self.es[0]
fn setN(r &&int):
    gi[0] = mk(100)
    junk := []int{7777, 7777, 7777, 7777, 7777, 7777, 7777, 7777}
    print(r.*)
    print(junk[0])
fn main():
    items := []It{mk(1), mk(2)}
    gi = items
    var t H = H{es: {E{items: items}}}
    setN(&&t.e0().items[0].ns[0])

--cytest: panic
--panic: Cannot change `gi[0]` while a call or a loop up the stack borrows `t.e0().items[0].ns[0]`, which shares its memory, because the borrow would point to freed memory. Change it after that call or loop ends.
--
--[trace]
--@MainPath():17:5 setN:
--    gi[0] = mk(100)
--    ^
--@MainPath():25:5 main:
--    setN(&&t.e0().items[0].ns[0])
--    ^
--@MainPath(): main
