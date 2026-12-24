var b byte = 5
print(100 * 3 + b)

--cytest: error
--CompileError: The integer literal does not fit the target type.
--
--@MainPath():2:7:
--print(100 * 3 + b)
--      ^~~~~~~
--
