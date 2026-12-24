type A struct:
    x int
    y int

a := A{x = 2, 3}

--cytest: error
--CompileError: Expected a key and a value.
--
--@MainPath():5:15:
--a := A{x = 2, 3}
--              ^
--
