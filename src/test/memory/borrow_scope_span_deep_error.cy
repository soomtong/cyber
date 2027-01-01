-- A span that a `scope` function returns from a list two levels inside its argument (`h.aa[0].bs[0].items`) has an
-- owner (`h.aa[0].bs`) that the call does not mark, so a local cannot keep even the span as it is (N-329). One level
-- inside (`a.bs[0].items`) the owner is marked, so keeping the span is fine.
type It:
    ns []int
type B:
    items []It
type A:
    bs []B
type H:
    aa []A
fn mk(n int) -> It:
    return It{ns: {n, n + 1}}
fn one(scope a &A) -> scope [&]It:
    return a.bs[0].items.span()
fn two(scope h &H) -> scope [&]It:
    return h.aa[0].bs[0].items.span()
fn main():
    a := A{bs: {B{items: {mk(3)}}}}
    s1 := one(&a)
    print(s1[0].ns[0])
    h := H{aa: {A{bs: {B{items: {mk(1)}}}}}}
    s2 := two(&h)
    print(s2[0].ns[0])

--cytest: error
--CompileError: `two(&h)` can borrow into a list inside an element of a list or a vector that `two` is lent, which the call does not mark, so the borrow cannot be checked while a local or a loop keeps it. Keep that inner list in a local first.
--
--@MainPath():23:11:
--    s2 := two(&h)
--          ^~~~~~~
--
