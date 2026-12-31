-- N-318: a local that keeps `&inner(&ys[k + 0][0]).*` is not marked as borrowing `ys`, so `put` frees what it points to
-- and `v.*` reads freed memory. Without `&(...).*`, with a constant index, or with a bare local index (`&ys[k][0]`) it panics.
type It:
    ns []int
fn mk(n int) -> It:
    return It{ns: {n, n + 1, n + 2, n + 3, n + 4, n + 5, n + 6, n + 7}}
fn put(a &&It):
    a.* = mk(100)
fn inner(scope a &It) -> scope &int:
    return &a.ns[0]
fn main():
    xs := [][]It{{mk(1)}, {mk(50)}}
    ys := xs
    k := 0
    v := &inner(&ys[k + 0][0]).*
    put(&&xs[0][0])
    junk := []int{7777, 7777, 7777, 7777, 7777, 7777, 7777, 7777}
    print(v.*)
    print(junk.len())
