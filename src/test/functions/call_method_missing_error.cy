type S:
    a int

o := S{a: 1}
o.foo()

--cytest: error
--CompileError: Cannot find the symbol `foo` in `S`.
--
--@MainPath():5:3:
--o.foo()
--  ^~~
--