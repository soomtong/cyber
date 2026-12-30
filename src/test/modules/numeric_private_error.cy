use numeric
m := numeric.zeros(2, 3)
m.offset = 100

--cytest: error
--CompileError: Cannot access the private field `offset` in `NdArray[float, 2]`. A symbol declared with `-` is only visible to the module that declares it.
--
--@MainPath():3:3:
--m.offset = 100
--  ^~~~~~
--