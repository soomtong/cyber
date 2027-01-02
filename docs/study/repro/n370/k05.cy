type Q:
    q &[]int
    n int
type QQ:
    a Q
type V:
    v [2]&[]int
type O:
    q ?&[]int
fn idi(scope e &int) -> scope &int:
    return e
fn sp(scope r &[]int) -> scope [&]int:
    return r.span()
fn qq(scope b &Q) -> scope &[]int:
    return b.q

fn show(o &[][]int, p &&[]int, k int):
    v := [2]&[]int{&o.*[0], &o.*[1]}
    for v[1].* |x|:
        p.* = {}
        junk := []int{99}
        print(x)
fn main():
    xs := [][]int{{1, 5}, {2, 6}}
    ys := xs
    show(&ys, &&xs[1], 0)

