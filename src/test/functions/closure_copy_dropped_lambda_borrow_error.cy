-- The borrow that `h` holds still counts after a lambda that copies `xs` is checked twice (the `!` in its body).
type H:
    r &str
    pad []int

fn chk(n int) -> !int:
    return n

fn first() -> !str:
    xs := []str{'a'}
    h := H{r=&xs[0], pad={}}
    f := fn(x int) => chk(x + xs.len())!
    xs = {}
    return h.r.*

print(first()!)

--cytest: error
--CompileError: Expected exclusive access. There is another active borrow to `xs`.
--
--@MainPath():13:5:
--    xs = {}
--    ^~~~~~~
--