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
fn gr(r &int) -> int:
    gx[0] = mk(100)
    junk := []int{7777, 7777, 7777, 7777, 7777, 7777, 7777, 7777}
    return r.*
fn gb(r &int) -> bool:
    gx[0] = mk(100)
    junk := []int{7777, 7777, 7777, 7777, 7777, 7777, 7777, 7777}
    return r.* < 50
fn first(scope xs &[]It) -> scope &It:
    return &xs[0]
fn pick(scope r &int) -> scope &int:
    return r
global ga []It = {}
fn pick2(scope r &int, n int) -> scope &int:
    return r
fn main():
    a := []It{mk(1), mk(2)}
    ga = a
    b := []It{mk(3)}
    d := 5
    k := 0
    var o ?&[]It = none
    v := &first(o ?else &a).ns[0]
    ga[0] = mk(100)
    junk := []int{7777, 7777, 7777, 7777, 7777, 7777, 7777, 7777}
    print(v.*)

