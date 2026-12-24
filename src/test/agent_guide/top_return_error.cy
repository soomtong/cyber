-- docs/agent-guide.md: no `return` at the top level.
return

--cytest: error
--CompileError: The main block cannot return.
--
--@MainPath():2:1:
--return
--^~~~~~
--
