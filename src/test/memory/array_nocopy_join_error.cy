type R struct:
    with NoCopy
    id int

a := Array[R]{R{id=1}}
a.join(',')

--cytest: error
--CompileError: Can not find the symbol `join` in `Array[R]`.
--
--@MainPath():6:3:
--a.join(',')
--  ^~~~
--
