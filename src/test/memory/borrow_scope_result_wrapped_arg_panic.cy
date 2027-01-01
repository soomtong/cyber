-- A result of a `scope` call that is an option or a borrow container, or is wrapped into one (`ho(t.fit())` for
-- `r ?&It`, `hi(t.ofit().?)`, `hv(t.vw())`), marks what the call lends while the call that takes it runs (N-353).
global gr []It = {}
type It:
    ns []int
type P:
    its []It
type V:
    r &It
fn mk(n int) -> It:
    return It{ns: {n, n + 1, n + 2, n + 3, n + 4, n + 5, n + 6, n + 7}}
fn ho(r ?&It):
    if r |x|:
        print(x.ns[0])
fn hv(w V):
    gr[0] = mk(100)
    print(w.r.ns[0])
fn hi(r &It):
    print(r.ns[0])
fn (scope &P) fit() -> scope &It:
    return &self.its[0]
fn (scope &P) ofit() -> scope ?&It:
    return &self.its[0]
fn (scope &P) vw() -> scope V:
    return V{r: &self.its[0]}
fn main():
    its := []It{mk(7)}
    gr = its
    t := P{its: its}
    ho(t.fit())
    hi(t.ofit().?)
    hv(t.vw())

--cytest: panic
--panic: Cannot change `gr[0]` while a call or a loop up the stack borrows `t.vw()`, which shares its memory, because the borrow would point to freed memory. Change it after that call or loop ends.
--
--[trace]
--@MainPath():16:5 hv:
--    gr[0] = mk(100)
--    ^
--@MainPath():32:5 main:
--    hv(t.vw())
--    ^
--@MainPath(): main
