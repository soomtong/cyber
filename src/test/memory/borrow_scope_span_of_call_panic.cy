-- A local keeps as it is a span of a list that another `scope` call returned (`midl(a).span()`). The owner of that
-- list (`a.bs`) is marked by the call, and a later borrow through the span marks its buffer (N-329).
type It:
    ns []int
type B:
    items []It
type A:
    bs []B
fn mk(n int) -> It:
    return It{ns: {n, n + 1}}
fn midl(scope a &A) -> scope &[]It:
    return &a.bs[0].items
fn spanmid(scope a &A) -> scope [&]It:
    return midl(a).span()
fn main():
    a := A{bs: {B{items: {mk(3)}}}}
    s := spanmid(&a)
    v := &s[0].ns[0]
    t := a.bs[0].items
    t[0] = mk(100)
    print(v.*)

--cytest: panic
--panic: Cannot change `t[0]` while a local borrows `spanmid(&a)`, which shares its memory, because the borrow would point to freed memory. Change it after the last use of that local.
--
--[trace]
--@MainPath():20:5 main:
--    t[0] = mk(100)
--    ^
--@MainPath(): main
