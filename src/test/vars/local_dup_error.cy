a := 1
a := 2

--cytest: error
--CompileError: The variable `a` is already declared in the block.
--
--@MainPath():2:1:
--a := 2
--^
--