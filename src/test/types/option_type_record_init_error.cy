type P:
    x int

a := ?P{x: 1}

--cytest: error
--CompileError: Cannot make a value of type `?P` from this initializer.
--
--@MainPath():4:8:
--a := ?P{x: 1}
--       ^~~~~~
--
