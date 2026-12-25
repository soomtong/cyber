type S:
    a int

a := S{a: 123} + 123

--cytest: error
--CompileError: Cannot find the symbol `+` for `S`.
--
--@MainPath():4:6:
--a := S{a: 123} + 123
--     ^~~~~~~~~~~~~~~
--