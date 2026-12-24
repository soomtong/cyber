1[0] = 2

--cytest: error
--CompileError: Cannot assign to an element of `int` by index.
--
--@MainPath():1:1:
--1[0] = 2
--^~~~
--