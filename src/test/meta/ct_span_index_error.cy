fn at(xs [&]int, i int) -> int:
    return xs[i]

const A = at({1, 2}, 2)

--cytest: error
--CompileError: Index out of bounds. Index `2` is not in range `0..2`.
--
--@MainPath():2:15:
--    return xs[i]
--              ^
--@MainPath():4:11:
--const A = at({1, 2}, 2)
--          ^~~~~~~~~~~~~
--
