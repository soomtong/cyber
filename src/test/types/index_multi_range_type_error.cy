type Grid:
    cells []int

fn (&Grid) @index(r int, c int) -> int:
    return r + c

g := Grid{cells: {}}
print(g[0..1, 2])

--cytest: error
--CompileError: An index must be `int`, found `Range`.
--
--@MainPath():8:9:
--print(g[0..1, 2])
--        ^~~~
--
