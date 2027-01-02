use t 'test'

-- A span that a `scope` function returns from a list two levels inside its argument (`h.aa[0].bs[0].items`) has an
-- owner (`h.aa[0].bs`) that the call does not mark. A local keeps the span as it is, since the statement marks the
-- elements that the span holds (`holdScopeResult`, N-343). One level inside (`a.bs[0].items`) the owner is marked.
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
    t.eq(s1[0].ns[0], 3)
    h := H{aa: {A{bs: {B{items: {mk(1)}}}}}}
    s2 := two(&h)
    t.eq(s2[0].ns[0], 1)

--cytest: pass
