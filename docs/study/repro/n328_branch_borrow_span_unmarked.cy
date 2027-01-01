-- UAF: a branch span of a list reached through a borrow local (`r.span()`; the argument is not `&list`, so spannedList
-- gives null). The same with a borrow field `wl.p.span()`.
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
    r := &ys[0]
    v := &(if (k == 0) r.span() else zs[0].span())[0].ns[0]
    put(&&xs[0][0])
    junk := []int{7777, 7777, 7777, 7777, 7777, 7777, 7777, 7777}
    print(v.*)
