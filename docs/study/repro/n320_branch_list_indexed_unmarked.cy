-- N-320: a branch expression whose value is a list (`&ys[k + 0]`) indexed after it (`(...)[0]`), or looped over by a
-- `for` with a borrow capture, is not marked, so `put` frees what the borrow points to and it reads freed memory.
type It:
    ns []int
type W:
    a &int
type WI:
    a &It
type Ch enum:
    case one int
    case two int
fn mk(n int) -> It:
    return It{ns: {n, n + 1, n + 2, n + 3, n + 4, n + 5, n + 6, n + 7}}
fn put(a &&It):
    a.* = mk(100)
fn inner(scope a &It) -> scope &int:
    return &a.ns[0]
fn same(scope a &It) -> scope &It:
    return a
fn opt(scope a &It) -> scope ?&int:
    return &a.ns[0]
fn two(a &It, scope b &It) -> scope &int:
    return &b.ns[0]
fn cnt(a &It) -> int:
    return a.ns.len()
fn idi(scope a &int) -> scope &int:
    return a
fn main():
    xs := [][]It{{mk(1)}, {mk(50)}}
    ys := xs
    zs := []It{mk(7)}
    k := 0
    j := 0
    v := &(if (k == 0) &ys[k + 0] else &ys[k + 1])[0].ns[0]
    put(&&xs[0][0])
    junk := []int{7777, 7777, 7777, 7777, 7777, 7777, 7777, 7777}
    print(v.*)
    print(junk.len())
