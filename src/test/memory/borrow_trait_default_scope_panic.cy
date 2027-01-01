-- A method that a type gets from a default method of a trait with a `scope` result (`fn via() -> scope &It`) takes
-- the receiver as its `scope` parameter, so the call marks what it lends. Changing the list through a copy panics
-- while a local keeps the result (N-335).
type It:
    ns []int
fn mk(n int) -> It:
    return It{ns: {n, n + 1}}
type Fst trait:
    fn fst() -> scope &It
    fn via() -> scope &It:
        return self.fst()
type B:
    with Fst
    its []It
fn (scope &B) fst() -> scope &It:
    return &self.its[0]
fn main():
    b := B{its: {mk(2), mk(3)}}
    v := b.via()
    print(v.ns[0])
    t := b.its
    t[0] = mk(100)
    print(v.ns[0])

--cytest: panic
--panic: Cannot change `t[0]` while a local borrows `b`, which shares its memory, because the borrow would point to freed memory. Change it after the last use of that local.
--
--[trace]
--@MainPath():22:5 main:
--    t[0] = mk(100)
--    ^
--@MainPath(): main
