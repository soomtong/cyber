-- As `plain_elem_scope_vector_copy_error`, for a borrow of the value (`rb := &b`, N-372). It read freed memory.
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
    b := B{v: {&o.*[0], &o.*[1]}}
    rb := &b
    usr(hq(rb), p)
fn main():
    xs := [][]int{{1, 5}, {2, 6}}
    ys := xs
    show(&ys, &&xs[1])

--cytest: error
--CompileError: `hq(rb)` can point into a list behind a borrow that a vector, an option or a case holds in what it is lent, which the call cannot mark, and another argument of the call can free it. Pass the list itself and an index instead.
--
--@MainPath():15:9:
--    usr(hq(rb), p)
--        ^~~~~~
--
