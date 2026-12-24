var u r64 = 7
print(u < -1)

--cytest: error
--CompileError: The integer literal does not fit the target type.
--
--@MainPath():2:11:
--print(u < -1)
--          ^~
--
