use nd
m := nd.zeros(2, 3)
print(m[1])

--cytest: error
--CompileError: `Nd[float, 2]` takes 2 indexes in `[]`, found 1.
--
--@MainPath():3:7:
--print(m[1])
--      ^~~~
--