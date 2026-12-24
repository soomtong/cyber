-- docs/agent-guide.md: no truthiness.
n := 1
if n:
    print(n)

--cytest: error
--CompileError: Expected type `bool`, found `int`.
--
--@MainPath():3:4:
--if n:
--   ^
--
