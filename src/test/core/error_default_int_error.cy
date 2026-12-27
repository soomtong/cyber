var n ?int = none
print(n ?else error.Missing)

--cytest: error
--CompileError: Expected type `int`, found `error`.
--
--@MainPath():2:15:
--print(n ?else error.Missing)
--              ^~~~~~~~~~~~~
--