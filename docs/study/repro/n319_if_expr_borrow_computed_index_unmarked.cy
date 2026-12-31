-- N-319: a local that keeps a borrow from an `if` expression into an element at a computed index is not marked, so
-- `put` frees what it points to and `v.*` reads freed memory. Without `if` it panics.
type It:
    ns []int
type W:
    a &int
type WI:
    a &It
fn mk(n int) -> It:
    return It{ns: {n, n + 1, n + 2, n + 3, n + 4, n + 5, n + 6, n + 7}}
fn put(a &&It):
    a.* = mk(100)
fn inner(scope a &It) -> scope &int:
    return &a.ns[0]
fn same(scope a &It) -> scope &It:
    return a
fn (scope &It) me() -> scope &It:
    return self
fn (scope &It) first() -> scope &int:
    return &self.ns[0]
fn opt(scope a &It) -> scope ?&int:
    return &a.ns[0]
fn two(a &It, scope b &It) -> scope &int:
    return &b.ns[0]
fn pr(i int) -> int:
    return i
fn main():
    xs := [][]It{{mk(1)}, {mk(50)}}
    ys := xs
    k := 0
    j := 0
    v := if (k == 0) &ys[k + 0][0].ns[0] else &ys[k + 1][0].ns[0]
    put(&&xs[0][0])
    junk := []int{7777, 7777, 7777, 7777, 7777, 7777, 7777, 7777}
    print(v.*)
    print(junk.len())
