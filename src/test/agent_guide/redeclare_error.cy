-- docs/agent-guide.md: `:=` only the first time.
x := 1
x := 2

--cytest: error
--CompileError: The variable `x` is already declared in the block.
--
--@MainPath():3:1:
--x := 2
--^
--
