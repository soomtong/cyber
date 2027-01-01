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
fn pickc(scope r &int) -> scope &int:
    ga[0] = mk(100)
    junk := []int{7777, 7777, 7777, 7777, 7777, 7777, 7777, 7777}
    return r
fn idx(i int) -> int:
    return i
type H:
    xs []It
    ns []int
fn (scope &H) e0() -> scope &int:
    return &self.xs[0].ns[0]
fn (scope &H) e1() -> scope &int:
    return &self.xs[1].ns[0]
fn (scope &H) items() -> scope [&]int:
    return self.xs[0].ns.span()
fn (scope &H) its() -> scope [&]It:
    return self.xs.span()
fn sfirst(scope s [&]int) -> scope &int:
    ga[0] = mk(100)
    junk := []int{7777, 7777, 7777, 7777, 7777, 7777, 7777, 7777}
    return &s[0]
fn ifirst(scope s [&]It) -> scope &int:
    ga[0] = mk(100)
    junk := []int{7777, 7777, 7777, 7777, 7777, 7777, 7777, 7777}
    return &s[0].ns[0]
fn gits(s [&]It):
    ga[0] = mk(100)
    junk := []int{7777, 7777, 7777, 7777, 7777, 7777, 7777, 7777}
    print(s[0].ns[0])
fn gl(r &[]It):
    ga[0] = mk(100)
    junk := []int{7777, 7777, 7777, 7777, 7777, 7777, 7777, 7777}
    print(r[0].ns[0])
fn git(r &It):
    ga[0] = mk(100)
    junk := []int{7777, 7777, 7777, 7777, 7777, 7777, 7777, 7777}
    print(r.ns[0])
fn gl1(r &[]It):
    ga[1] = mk(100)
    print(r[0].ns[0])
fn gnn(r &[]int):
    ga[1] = mk(100)
    print(r[0])
fn fo(scope xs &[]It, i int) -> scope ?&int:
    if i > 5: return none
    return &xs[i].ns[0]
fn main():
    a := []It{mk(1), mk(2)}
    ga = a
    gx = a
    b := []It{mk(3)}
    h := H{xs: a, ns: {1, 2}}
    hs := []H{h}
    d := 5
    ds := []int{1}
    k := 0
    g(if (k == 0) &first(if (k == 0) &a else &b).ns[0] else &d)

