global a float = 'abc'

--cytest: error
--CompileError: Expected type `float`, found `str`.
--
--@MainPath():1:18:
--global a float = 'abc'
--                 ^~~~~
--