-- UAF: a branch value that is a span local (takeBranchLists returns early with lists == null, also for the other branch).
type It:
    ns []int
fn mk(n int) -> It:
    return It{ns: {n, n + 1, n + 2, n + 3, n + 4, n + 5, n + 6, n + 7}}
fn put(a &&It):
    a.* = mk(100)
fn main():
    xs := [][]It{{mk(1)}}
    ys := xs
    zs := [][]It{{mk(7)}}
    k := 0
    sp := zs[0].span()
    v := &(if (k == 0) ys[0].span() else sp)[0].ns[0]
    put(&&xs[0][0])
    junk := []int{7777, 7777, 7777, 7777, 7777, 7777, 7777, 7777}
    print(v.*)
