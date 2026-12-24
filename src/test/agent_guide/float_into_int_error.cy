-- docs/agent-guide.md: a float does not convert back to an int.
i := 0
i += 0.5

--cytest: error
--CompileError: Expected type `int`, found `float`.
--
--@MainPath():3:1:
--i += 0.5
--^~~~~~~~
--
