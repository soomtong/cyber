-- docs/agent-guide.md: Python builtins do not exist.
print(abs(-1))

--cytest: error
--CompileError: Undeclared variable `abs`.
--
--@MainPath():2:7:
--print(abs(-1))
--      ^~~
--
