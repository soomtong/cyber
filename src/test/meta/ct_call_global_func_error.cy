fn inc(x int) -> int:
    return x + 1

global gf fn(int) -> int = inc

-- A call through a variable runs at run time.
const X = gf(1)

--cytest: error
--CompileError: Expected a compile-time value.
--
--@MainPath():7:11:
--const X = gf(1)
--          ^~~~~
--
