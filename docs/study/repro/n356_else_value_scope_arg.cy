type It:
    ns []int
fn mk(n int) -> It:
    return It{ns: {n, n + 1, n + 2, n + 3, n + 4, n + 5, n + 6, n + 7}}
global gx []It = {}
fn g(r &int):
    gx[0] = mk(100)
    junk := []int{7777, 7777, 7777, 7777, 7777, 7777, 7777, 7777}
    print(r.*)
fn g2(r &int, q &int):
    gx[0] = mk(100)
    junk := []int{7777, 7777, 7777, 7777, 7777, 7777, 7777, 7777}
    print(r.* + q.*)
fn gs(s [&]int):
    gx[0] = mk(100)
    junk := []int{7777, 7777, 7777, 7777, 7777, 7777, 7777, 7777}
    print(s[1])
fn clob() -> int:
    gx[0] = mk(100)
    junk := []int{7777, 7777, 7777, 7777, 7777, 7777, 7777, 7777}
    return 1
fn gi(r &int, n int):
    print(r.* + n)
fn fo(scope xs &[]It, i int) -> scope ?&int:
    if i > 5: return none
    return &xs[i].ns[0]
fn main():
    xs := []It{mk(1), mk(2)}
    gx = xs
    d := 5
    g(fo(&xs, 0) ?else &d)

