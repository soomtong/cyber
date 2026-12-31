type It:
    ns []int
type W:
    a &int
type WL:
    p &[]It
type Ch enum:
    case one int
    case two int
fn mk(n int) -> It:
    return It{ns: {n, n + 1, n + 2, n + 3, n + 4, n + 5, n + 6, n + 7}}
fn put(a &&It):
    a.* = mk(100)
fn firstl(scope a &[][]It) -> scope &[]It:
    return &a[0]
fn run(f fn() -> int) -> int:
    return f()
fn runc(f Func[fn() -> int]) -> int:
    return f()
fn main():
    xs := [][]It{{mk(1)}, {mk(50)}}
    ys := xs
    zs := [][]It{{mk(7)}}
    k := 0
    j := 0
    v := &firstl(&ys)[0].ns[0]
    put(&&xs[0][0])
    junk := []int{7777, 7777, 7777, 7777, 7777, 7777, 7777, 7777}
    print(v.*)
    print(junk.len())
