-- A span of a list further inside what another `scope` call returned (`mid(h).bs[0].items.span()`) has its owner
-- (`h.aa[0].bs`) in that result, which a call of the outer function does not mark. A local cannot keep the span (N-329).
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
fn mid(scope h &H) -> scope &A:
    return &h.aa[0]
fn deepsp(scope h &H) -> scope [&]It:
    return mid(h).bs[0].items.span()
fn main():
    h := H{aa: {A{bs: {B{items: {mk(1)}}}}}}
    s := deepsp(&h)
    print(s[0].ns[0])

--cytest: error
--CompileError: `deepsp(&h)` can borrow into a list inside an element of a list or a vector that `deepsp` is lent, which the call does not mark, so the borrow cannot be checked while a local or a loop keeps it. Keep that inner list in a local first.
--
--@MainPath():19:10:
--    s := deepsp(&h)
--         ^~~~~~~~~~
--
