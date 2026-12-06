var a [3]int = {}

--cytest: error
--CompileError: `[3]int` takes 3 elements, found 0. Write `[N]T(v)` for `N` copies of `v`, or `[_]T{...}` to count the elements.
--
--@MainPath():1:16:
--var a [3]int = {}
--               ^~
--
