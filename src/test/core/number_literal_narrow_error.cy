var b byte = 5
print(b + 100 * 3)

--cytest: error
--CompileError: The integer literal does not fit the target type.
--
--@MainPath():2:11:
--print(b + 100 * 3)
--          ^~~~~~~
--
