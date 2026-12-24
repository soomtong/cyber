var b byte = '\u{1F600}'

--cytest: error
--CompileError: Expected type `byte`, found `str`.
--
--@MainPath():1:14:
--var b byte = '\u{1F600}'
--             ^~~~~~~~~~~
--