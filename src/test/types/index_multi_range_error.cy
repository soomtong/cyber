type Grid:
    cells []int

fn (&Grid) @index(r int, c int) -> int:
    return r + c

g := Grid{cells={}}
print(g[0..1, 2])

--cytest: error
--CompileError: A range is the only index of a slice: `a[1..3]`, not `a[1..3, 0]`.
--
--@MainPath():8:9:
--print(g[0..1, 2])
--        ^~~~
--