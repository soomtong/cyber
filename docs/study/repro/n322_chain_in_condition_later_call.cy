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
type WN:
    n int
    a &int
fn getl(r ^[][]It) -> ^[][]It:
    return r
type T:
    x int
fn (&T) lst(scope a &[][]It) -> scope &[]It:
    return &a[0]
fn (&T) pick(scope a &It) -> scope &int:
    return &a.ns[0]
fn cnt3(a ?&int) -> int:
    return 1
fn main():
    xs := [][]It{{mk(1)}, {mk(50)}}
    ys := xs
    zs := [][]It{{mk(7)}}
    k := 0
    j := 0
    t := T{x: 1}
    o := ?&T(&t)
    v := if (cnt3(o?.pick(&ys[0][0])) > 0) &zs[0][0].ns[0] else &zs[0][0].ns[1]
    print(v.*)
