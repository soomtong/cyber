i := 'abc'.find('b')

--cytest: error
--CompileError: Cannot find the symbol `find` in `str`. Did you mean `index`?
--
--@MainPath():1:12:
--i := 'abc'.find('b')
--           ^~~~
--