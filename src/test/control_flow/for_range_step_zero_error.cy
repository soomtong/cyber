for (0..10).step_by(0) |i|:
    print(i)

--cytest: error
--CompileError: Expected a step of 1 or more, found 0.
--
--@MainPath():1:21:
--for (0..10).step_by(0) |i|:
--                    ^
--
