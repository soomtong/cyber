-- A `scope` argument lent to a borrow argument whose value cannot hold a borrow into the elements (`Bs{p &str}`)
-- leaves the lists of the argument unmarked (N-357 review).
type It:
    ns []int
fn mk(n int) -> It:
    return It{ns: {n, n + 1, n + 2, n + 3, n + 4, n + 5, n + 6, n + 7}}
type D:
    its []It
fn md() -> D:
    return D{its: {mk(1), mk(2)}}
fn first(scope xs &[]It) -> scope &It:
    return &xs[0]
type Bp:
    p &int
global gb []It = {}
fn sts(dst &&Bp, scope xs &[]It) -> int:
    dst.p = &xs[0].ns[0]
    return 1
type Bs:
    p &str
fn cnt(dst &&Bs, scope xs &[]It) -> int:
    return xs.len()
fn main():
    s := 'abc'
    b := []It{mk(3)}
    gb = b
    bs := Bs{p: &s}
    _ = cnt(&&bs, &b)
    gb[0] = mk(100)
    junk := []int{7777, 7777, 7777, 7777, 7777, 7777, 7777, 7777}
    print(bs.p.len())
    print(b[0].ns[0])

--cytest: pass
