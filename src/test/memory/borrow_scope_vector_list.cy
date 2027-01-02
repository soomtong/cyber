use t 'test'

-- A call does not mark a list in a vector field of its `scope` argument (`vs [2][]It`), and a local still keeps what
-- a `scope` function returns from such a list, also through a local in the function (N-326). The local marks what
-- the borrow points to (`holdScopeResult`, N-343), so it keeps it.
type It:
    ns []int
type H:
    vs [2][]It
fn mk(n int) -> It:
    return It{ns: {n, n + 1}}
fn f(scope e &H) -> scope &It:
    p := &e.vs[0][0]
    return p
fn main():
    h := H{vs: {{mk(1)}, {mk(2)}}}
    t.eq(f(&h).ns[0], 1)
    v := &f(&h).ns[0]
    t.eq(v.*, 1)

--cytest: pass
