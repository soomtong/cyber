-- A default method can return a branch expression or `?else` of what `self` lends (N-342). The result marks the
-- receiver as `b.fst()` does.
type It:
    ns []int
fn mk(n int) -> It:
    return It{ns: {n, n + 1, n + 2, n + 3, n + 4, n + 5, n + 6, n + 7}}
type Fst trait:
    fn fst() -> scope &It
    fn ofst() -> scope ?&It
    fn br(k int) -> scope &It:
        return if (k == 0) self.fst() else self.fst()
    fn orr() -> scope &It:
        return self.ofst() ?else self.fst()
type B:
    with Fst
    its []It
fn (scope &B) fst() -> scope &It:
    return &self.its[0]
fn (scope &B) ofst() -> scope ?&It:
    return &self.its[0]
fn main():
    b := B{its: {mk(2), mk(3)}}
    print(b.br(0).ns[0])
    v := b.orr()
    t := b.its
    t[0] = mk(9)
    print(v.ns[0])

--cytest: panic
--panic: Cannot change `t[0]` while a local borrows `b`, which shares its memory, because the borrow would point to freed memory. Change it after the last use of that local.
--
--[trace]
--@MainPath():26:5 main:
--    t[0] = mk(9)
--    ^
--@MainPath(): main
