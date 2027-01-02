-- N-367: a `scope` method lent the whole owner of a vector returns a borrow into a case payload of its element. The
-- local that keeps it marks nothing, so `w.arr.reverse()` moves another case under it.
-- Expected: a panic at `w.arr.reverse()`. Actual: 'Retaining untracked heap object' in a Debug build.
type C2 enum:
    case s str
    case n int
fn pay(scope e &C2) -> scope &str:
    return &e.*.!s
fn g(x &str, a &[2]C2):
    a.reverse()
    print(x.*)
type W:
    arr [2]C2
fn (scope &W) first() -> scope &str:
    return &self.arr[0].!s
fn (scope &W) el(i int) -> scope &C2:
    return &self.arr[i]
fn gw(x &str, w &W):
    w.arr.reverse()
    print(x.*)

fn main():
    var arr [2]C2 = {C2.s("abc" + "def"), C2.n(4096)}
    var i int = 0
    w := W{arr: arr}
    p := w.first()
    w.arr.reverse()
    print(p.*)
