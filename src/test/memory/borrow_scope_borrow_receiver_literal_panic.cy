-- A literal that holds what a `scope` call on a borrow returned (`hv(V{r: t.fit()})` of `t &P`), passed by value, marks
-- the lists behind the borrow while the call runs (N-353, security review).
global gr []It = {}
type It:
    ns []int
type P:
    its []It
type V:
    r &It
fn mk(n int) -> It:
    return It{ns: {n, n + 1, n + 2, n + 3, n + 4, n + 5, n + 6, n + 7}}
fn hv(w V):
    gr[0] = mk(100)
    print(w.r.ns[0])
fn hsp(s [&]int):
    gr[0] = mk(100)
    print(s[0])
fn (scope &P) fit() -> scope &It:
    return &self.its[0]
fn (scope &P) vw() -> scope V:
    return V{r: &self.its[0]}
fn (scope &P) nsp() -> scope [&]int:
    return self.its[0].ns.span()
fn via(t &P, k int):
    if k == 0:
        hv(V{r: t.fit()})
    else k == 1:
        hv(t.vw())
    else:
        hsp(t.nsp())
fn main():
    its := []It{mk(7)}
    gr = its
    t := P{its: its}
    via(&t, 0)

--cytest: panic
--panic: Cannot change `gr[0]` while a call or a loop up the stack borrows `V{r: t.fit()}`, which shares its memory, because the borrow would point to freed memory. Change it after that call or loop ends.
--
--[trace]
--@MainPath():13:5 hv:
--    gr[0] = mk(100)
--    ^
--@MainPath():26:9 via:
--        hv(V{r: t.fit()})
--        ^
--@MainPath():35:5 main:
--    via(&t, 0)
--    ^
--@MainPath(): main
