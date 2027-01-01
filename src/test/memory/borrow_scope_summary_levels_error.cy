-- The summary of a `scope` function takes the strictest of its returns: a return of a list one level inside its
-- argument does not hide a later one two levels inside (N-329).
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
    print(s[0].ns[0])

--cytest: error
--CompileError: `pick(&h, 1)` can borrow into a list inside an element of a list or a vector that `pick` is lent, which the call does not mark, so the borrow cannot be checked while a local or a loop keeps it. Keep that inner list in a local first.
--
--@MainPath():19:10:
--    s := pick(&h, 1)
--         ^~~~~~~~~~~
--
