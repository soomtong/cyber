type R struct:
    with NoCopy
    id int

a := Array[R]{R{id: 1}}
a.last()

--cytest: error
--CompileError: Cannot find the symbol `last` in `Array[R]`.
--
--@MainPath():6:3:
--a.last()
--  ^~~~
--
