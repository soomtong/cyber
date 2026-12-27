var n int = symbol.a
print(n)

--cytest: error
--CompileError: Expected type `int`, found `symbol`.
--
--@MainPath():1:13:
--var n int = symbol.a
--            ^~~~~~~~
--