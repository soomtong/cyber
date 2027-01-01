-- A `scope` call on a borrow (`hn(t.n0())` of `t &P`, `p := &t`), passed straight to a call, marks the lists behind the
-- borrow while the call runs (N-353).
type It:
    ns []int
fn mk(n int) -> It:
    return It{ns: {n, n + 1, n + 2, n + 3, n + 4, n + 5, n + 6, n + 7}}
type P:
    its []It
global gi []It = {}
fn (scope &P) n0() -> scope &int:
    return &self.its[0].ns[0]
fn hn(r &int):
    gi[0] = mk(70)
    junk := []int{7777, 7777, 7777, 7777, 7777, 7777, 7777, 7777}
    print(r.*)
fn via(t &P):
    hn(t.n0())
fn main():
    its := []It{mk(1), mk(2)}
    gi = its
    t := P{its: its}
    via(&t)
    p := &t
    hn(p.n0())

--cytest: panic
--panic: Cannot change `gi[0]` while a call or a loop up the stack borrows `t.n0()`, which shares its memory, because the borrow would point to freed memory. Change it after that call or loop ends.
--
--[trace]
--@MainPath():13:5 hn:
--    gi[0] = mk(70)
--    ^
--@MainPath():17:5 via:
--    hn(t.n0())
--    ^
--@MainPath():22:5 main:
--    via(&t)
--    ^
--@MainPath(): main
