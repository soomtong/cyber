-- docs/agent-guide.md: no `return` at the top level.
return

--cytest: error
--CompileError: Return statement is not allowed in the main block.
--
--@MainPath():2:1:
--return
--^~~~~~
--
