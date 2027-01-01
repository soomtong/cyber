-- A place under what a `scope` call returns, passed to a call (`h(&t.fit().ns[0])`, also a field, a span, or builtins
-- stacked on it), marks the lists that the call lends while the call runs (N-346, N-353).
global gr []It = {}
type It:
    v  int
    ns []int
type P:
    its []It
fn mk(n int) -> It:
    return It{v: n, ns: {n, n + 1, n + 2, n + 3, n + 4, n + 5, n + 6, n + 7}}
fn hv(r &int):
    print(r.*)
fn hsp(r [&]int):
    print(r[0])
fn h(r &int):
    gr[0] = mk(100)
    print(r.*)
fn (scope &P) fit() -> scope &It:
    return &self.its[0]
fn main():
    its := []It{mk(7)}
    gr = its
    t := P{its: its}
    hv(&t.fit().v)
    hsp(t.fit().ns.span()[1..])
    h(&t.fit().ns[0])

--cytest: panic
--panic: Cannot change `gr[0]` while a call or a loop up the stack borrows `t.fit().ns[0]`, which shares its memory, because the borrow would point to freed memory. Change it after that call or loop ends.
--
--[trace]
--@MainPath():16:5 h:
--    gr[0] = mk(100)
--    ^
--@MainPath():26:5 main:
--    h(&t.fit().ns[0])
--    ^
--@MainPath(): main
