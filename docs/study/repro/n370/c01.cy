fn pick(scope o &[][]int, i int) -> scope [&]int:
    return o.*[i].span()
fn first(scope o &[][]int) -> scope &int:
    return &o.*[1][0]
fn firstm(scope o &&[][]int) -> scope &&int:
    return &&o.*[1][0]
fn row(scope o &[][]int, i int) -> scope &[]int:
    return &o.*[i]
fn idi(scope e &int) -> scope &int:
    return e
fn ids(scope s [&]int) -> scope [&]int:
    return s
fn sp(scope r &[]int) -> scope [&]int:
    return r.span()
fn at(scope s [&]int, i int) -> scope &int:
    return &s[i]
fn usr(r &int, p &&[]int):
    p.* = {}
    junk := []int{99}
    print(r.*)
fn usp(s [&]int, p &&[]int):
    p.* = {}
    junk := []int{99}
    print(s[0])
type W:
    p &int
fn show(o &[][]int, p &&[]int, k int):
    var r &int = &o.*[1][0]
    r = idi(r)
    p.* = {}
    junk := []int{99}
    print(r.*)
fn main():
    xs := [][]int{{1, 5}, {2, 6}}
    ys := xs
    show(&ys, &&xs[1], 0)

