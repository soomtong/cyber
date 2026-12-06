-- An element of a vector is checked like the vector: `{3}` here used to become a `[1]int` and read past it.
var m [2][2]int = {{1, 2}, {3}}

--cytest: error
--CompileError: `[2]int` takes 2 elements, found 1. Write `[N]T(v)` for `N` copies of `v`, or `[_]T{...}` to count the elements.
--
--@MainPath():2:28:
--var m [2][2]int = {{1, 2}, {3}}
--                           ^~~
--
