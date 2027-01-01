-- UAF: the default of `?else` (also `!else`) is a span of a list.
type It:
    ns []int
fn mk(n int) -> It:
    return It{ns: {n, n + 1, n + 2, n + 3, n + 4, n + 5, n + 6, n + 7}}
fn put(a &&It):
    a.* = mk(100)
fn main():
    xs := [][]It{{mk(1)}}
    ys := xs
    k := 0
    o := ?[&]It(none)
    v := &(o ?else ys[0].span())[0].ns[0]
    put(&&xs[0][0])
    junk := []int{7777, 7777, 7777, 7777, 7777, 7777, 7777, 7777}
    print(v.*)
