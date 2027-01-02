-- A `scope` result that can point into an inner list (`first(o)`) with a later argument that runs code (`g()`) and
-- must stay after it cannot be marked, so the call is refused (N-372). It read freed memory.
fn first(scope o &[][]int) -> scope &int:
    return &o.*[1][0]
fn g() -> int:
    return 1
fn usr5(r &int, p &&[]int, n int):
    p.* = {}
    junk := []int{99}
    print(r.* + n)
fn show(o &[][]int, p &&[]int):
    usr5(first(o), p, g())
fn main():
    xs := [][]int{{1, 5}, {2, 6}}
    ys := xs
    show(&ys, &&xs[1])

--cytest: error
--CompileError: `first(o)` can point into a list that another argument of the call can free. The mark that the call needs is a statement before it, which would run an argument before an earlier one that runs code. Evaluate the arguments that run code into locals before the call.
--
--@MainPath():12:10:
--    usr5(first(o), p, g())
--         ^~~~~~~~
--
