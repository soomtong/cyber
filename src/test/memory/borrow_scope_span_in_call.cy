use t 'test'

-- A span of a list further inside what another `scope` call returned (`mid(h).bs[0].items.span()`) has its owner
-- (`h.aa[0].bs`) in that result, which a call of the outer function does not mark. A local keeps the span, since the
-- statement marks the elements that the span holds (`holdScopeResult`, N-343).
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
    t.eq(s[0].ns[0], 1)

--cytest: pass
