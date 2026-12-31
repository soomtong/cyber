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
type Nm:
    names []str
fn firstn(scope a &[]Nm) -> scope &Nm:
    return &a[0]
fn optl(scope a &[][]It) -> scope ?&[]It:
    return &a[0]
fn tryl(scope a &[][]It) -> scope !&[]It:
    return &a[0]
fn spl(scope a &[][]It) -> scope [&][]It:
    return a.span()
fn spi(scope a &[][]It) -> scope [&]It:
    return a[0].span()
type Hd:
    rows [][]It
fn (scope &Hd) first() -> scope &[]It:
    return &self.rows[0]
fn (scope &Hd) all() -> scope &[][]It:
    return &self.rows
type K:
    n int
fn idl(scope a &[]It) -> scope &[]It:
    return a
type WX:
    a &int
    b &&It
fn pick(scope a &It) -> scope &int:
    return &a.ns[0]
type Rc:
    kids []Rc
    ns []int
fn kid(scope a &[]Rc) -> scope &[]Rc:
    return &a[0].kids
fn mkr(n int) -> Rc:
    return Rc{kids: {}, ns: {n, n + 1, n + 2, n + 3, n + 4, n + 5, n + 6, n + 7}}
fn main():
    xs := [][]It{{mk(1)}, {mk(50)}}
    ys := xs
    zs := [][]It{{mk(7)}}
    k := 0
    j := 0
    for firstl(&ys) |&it|:
        v := &it.ns[0]
        put(&&xs[0][0])
        junk := []int{7777, 7777, 7777, 7777, 7777, 7777, 7777, 7777}
        print(v.*)
        print(junk.len())
