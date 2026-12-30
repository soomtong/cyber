use numeric
m := numeric.zeros(2, 3)
print(m[1])

--cytest: error
--CompileError: An index must be `NdArray[bool, 2]`, found `int`.
--
--@MainPath():3:9:
--print(m[1])
--        ^
--