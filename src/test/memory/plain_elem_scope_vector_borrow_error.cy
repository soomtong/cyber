-- A `scope` call lent a value with a vector of borrows (`B{v [2]&[]int}`) can return into a list behind one of them, which
-- cannot be named as a place to mark. With an exclusive argument that can free the list, the call is refused (N-372).
-- It read freed memory.
type B:
    v [2]&[]int
fn hq(scope b &B) -> scope &int:
    return &b.v[1].*[0]
fn usr(r &int, p &&[]int):
    p.* = {}
    junk := []int{99}
    print(r.*)
fn show(o &[][]int, p &&[]int):
    b := B{v: {&o.*[0], &o.*[1]}}
    usr(hq(&b), p)
fn main():
    xs := [][]int{{1, 5}, {2, 6}}
    ys := xs
    show(&ys, &&xs[1])

--cytest: error
--CompileError: `hq(&b)` can point into a list behind a borrow that a vector, an option or a case holds in what it is lent, which the call cannot mark, and another argument of the call can free it. Pass the list itself and an index instead.
--
--@MainPath():14:9:
--    usr(hq(&b), p)
--        ^~~~~~
--
