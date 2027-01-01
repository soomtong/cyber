-- UAF (Debug: 'Retaining untracked heap object'): a loop by value over a branch span is not marked.
type It:
    ns []int
fn mk(n int) -> It:
    return It{ns: {n, n + 1, n + 2, n + 3, n + 4, n + 5, n + 6, n + 7}}
fn put(a &&It):
    a.* = mk(100)
fn main():
    ws := [][]It{{mk(1), mk(20)}}
    us := ws
    zs := [][]It{{mk(7)}}
    k := 0
    for (if (k == 0) us[0].span() else zs[0].span()) |it|:
        ws[0] = {mk(9)}
        junk := []int{7777, 7777, 7777, 7777, 7777, 7777, 7777, 7777}
        print(it.ns[0])
