-- As `plain_elem_scope_vector_copy_error`, for a vector of a borrow that a local holds (`B{v: {q, q}}` of
-- `q := &o.*[1]`, N-372). It read freed memory.
type B:
    v [2]&[]int
fn hq(scope b &B) -> scope &int:
    return &b.v[1].*[0]
fn usr(r &int, p &&[]int):
    p.* = {}
    keep := [][]int{}
    for 0..50 |i|:
        keep << []int{99, 98}
    print(r.*)
fn show(o &[][]int, p &&[]int):
    q := &o.*[1]
    b := B{v: {q, q}}
    usr(hq(&b), p)
fn main():
    xs := [][]int{{1, 5}, {2, 6}}
    ys := xs
    show(&ys, &&xs[1])

--cytest: error
--CompileError: `hq(&b)` can point into a list behind a borrow that a vector, an option or a case holds in what it is lent, which the call cannot mark, and another argument of the call can free it. Pass the list itself and an index instead.
--
--@MainPath():16:9:
--    usr(hq(&b), p)
--        ^~~~~~
--
