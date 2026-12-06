-- A `scope` parameter after the eighth argument: the result borrows the temporary slice, so it can not be kept.
fn pick(a int, b int, c int, d int, e int, f int, g int, h int, i int, scope xs [&]int) -> scope [&]int:
    return xs[a+b+c+d+e+f+g+h+i-45..]

xs := []int{10, 20, 30}
s := pick(1, 2, 3, 4, 5, 6, 7, 8, 9, xs[1..])
print(s.len())

--cytest: error
--CompileError: Cannot assign to local `s` with a value that has a shorter lifetime.
--
--@MainPath():6:6:
--s := pick(1, 2, 3, 4, 5, 6, 7, 8, 9, xs[1..])
--     ^~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~
--