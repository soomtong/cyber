-- A count that does not match `[N]T` used to change the type silently (`[4]int{1}` was a `[1]int`).
a := [4]int{1}

--cytest: error
--CompileError: `[4]int` takes 4 elements, found 1. Write `[N]T(v)` for `N` copies of `v`, or `[_]T{...}` to count the elements.
--
--@MainPath():2:12:
--a := [4]int{1}
--           ^~~
--
