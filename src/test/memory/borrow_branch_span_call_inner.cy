use t 'test'

-- The element of a span that a `scope` call in a branch returns is kept through the call, so a function that returns
-- a span of a list inside an element of its argument (`a[0].kids.span()`, recursive) is refused there (N-328,
-- N-325). The local marks what the borrow or the span that it keeps points to (`holdScopeResult`, N-343), so it
-- keeps them.
type Tr:
    ns []int
    kids []Tr
type W:
    ts []Tr
fn kidsp(scope w &W) -> scope [&]Tr:
    return w.ts[0].kids.span()
fn main():
    w := W{ts: {Tr{ns: {1}, kids: {Tr{ns: {2}, kids: {}}}}}}
    k := 0
    v := &(if (k == 0) kidsp(&w) else kidsp(&w))[0].ns[0]
    t.eq(v.*, 2)

--cytest: pass
