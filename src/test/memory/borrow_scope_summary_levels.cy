use t 'test'

-- The summary of a `scope` function takes the strictest of its returns: a return of a list one level inside its
-- argument does not hide a later one two levels inside (N-329). A local keeps the span, since the statement marks
-- the elements that it holds (`holdScopeResult`, N-343).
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
fn pick(scope h &H, k int) -> scope [&]It:
    if (k == 0):
        return h.aa[0].bs.span()[0].items.span()
    return h.aa[0].bs[0].items.span()
fn main():
    h := H{aa: {A{bs: {B{items: {mk(1)}}}}}}
    s := pick(&h, 1)
    t.eq(s[0].ns[0], 1)

--cytest: pass
