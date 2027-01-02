-- A value whose borrows cannot be marked (`w := W{p: first(o)}`) cannot keep what a `scope` function returns from
-- the outer list it is lent, which can point into an inner list (N-239 review).
fn first(scope o &[][]int) -> scope &int:
    return &o.*[1][0]
type W:
    p &int
fn show(o &[][]int, p &&[]int, k int):
    w := W{p: first(o)}
    p.* = {}
    junk := []int{99}
    print(w.p.*)

fn main():
    xs := [][]int{{1, 5}, {2, 6}}
    ys := xs
    show(&ys, &&xs[1], 0)

--cytest: error
--CompileError: `w` keeps what `first` returns, which can point into a list inside an element of a list that it is lent, in a value whose borrows cannot be marked. Keep the result in a local of its own first.
--
--@MainPath():8:11:
--    w := W{p: first(o)}
--          ^~~~~~~~~~~~~
--
