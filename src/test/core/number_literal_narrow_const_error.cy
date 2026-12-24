const B byte = 5
const X = B + 100 * 3
print(X)

--cytest: error
--CompileError: The integer literal does not fit the target type.
--
--@MainPath():2:15:
--const X = B + 100 * 3
--              ^~~~~~~
--
