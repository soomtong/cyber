fn pick(scope o &[][]int, i int) -> scope [&]int:
    return o.*[i].span()
fn first(scope o &[][]int) -> scope &int:
    return &o.*[1][0]
fn firstm(scope o &&[][]int) -> scope &&int:
    return &&o.*[1][0]
fn row(scope o &[][]int, i int) -> scope &[]int:
    return &o.*[i]
fn find(scope o &[][]int, k int) -> scope ?&int:
    if k > 5:
        return none
    return &o.*[1][0]
fn idi(scope e &int) -> scope &int:
    return e
fn usr(r &int, p &&[]int):
    p.* = {}
    junk := []int{99}
    print(r.*)
type W:
    p &int
type It:
    p &int
    i int
fn iter(scope o &[][]int) -> scope It:
    return It{p: &o.*[1][0], i: 0}

fn show(o &[][]int, p &&[]int, k int):
    usr(first(o), p)
fn main():
    xs := [][]int{{1, 5}, {2, 6}}
    ys := xs
    show(&ys, &&xs[1], 0)

