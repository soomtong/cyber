for (10..>0).step_by(-2) |i|:
    print(i)

--cytest: error
--CompileError: Expected a step of 1 or more, found -2.
--
--@MainPath():1:22:
--for (10..>0).step_by(-2) |i|:
--                     ^~
--
