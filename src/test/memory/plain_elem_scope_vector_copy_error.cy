-- A copy of a value with a vector of borrows into the elements of a list (`c := b` of `b := B{v: {&o.*[0], &o.*[1]}}`)
-- lent to a `scope` call is refused beside an exclusive argument that can free the list. Only a literal of borrows of
-- plain locals is known to lend no list (N-372, security review). It read freed memory.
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
    c := b
    usr(hq(&c), p)
fn main():
    xs := [][]int{{1, 5}, {2, 6}}
    ys := xs
    show(&ys, &&xs[1])

--cytest: error
--CompileError: `hq(&c)` can point into a list behind a borrow that a vector, an option or a case holds in what it is lent, which the call cannot mark, and another argument of the call can free it. Pass the list itself and an index instead.
--
--@MainPath():17:9:
--    usr(hq(&c), p)
--        ^~~~~~
--
