-- docs/agent-guide.md: `True` is `true`.
x := True

--cytest: error
--CompileError: Undeclared variable `True`.
--
--@MainPath():2:6:
--x := True
--     ^~~~
--
