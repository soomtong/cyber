use numeric
v := numeric.zeros(3)
if v == v:
    print('same')

--cytest: error
--CompileError: Expected type `bool`, found `NdArray[bool, 1]`.
--
--@MainPath():3:4:
--if v == v:
--   ^~~~~~
--